"""Flipper-Protobuf-RPC über einen Byte-Stream (USB-CDC oder Test-Socket).

Rahmen: jede Nachricht ist ein ``PB.Main``, vorangestellt ihre Länge als
Varint (protobuf "length-delimited"). Antworten tragen die ``command_id``
der Anfrage; lange Antworten kommen in mehreren Teilen mit ``has_next``.
Unaufgeforderte Nachrichten (z. B. Bildschirm-Frames) haben ``command_id`` 0.
"""

from __future__ import annotations

import logging
import queue
import threading
from typing import Callable, Iterable, Iterator, Optional, Protocol

from ..proto import flipper_pb2

log = logging.getLogger(__name__)

PB = flipper_pb2
DEFAULT_TIMEOUT = 10.0


class Stream(Protocol):
    def read(self, size: int = 1) -> bytes: ...
    def write(self, data: bytes) -> Optional[int]: ...
    def close(self) -> None: ...


class RpcError(Exception):
    """Gerät hat mit einem Fehlerstatus geantwortet."""

    def __init__(self, status: int, what: str = ""):
        self.status = status
        self.status_name = PB.CommandStatus.Name(status) if status in PB.CommandStatus.values() else str(status)
        super().__init__(f"{what}: {self.status_name}" if what else self.status_name)


class RpcTimeout(Exception):
    pass


class RpcClosed(Exception):
    pass


def encode_varint(value: int) -> bytes:
    out = bytearray()
    while True:
        b = value & 0x7F
        value >>= 7
        if value:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def decode_varint(buf: bytes | bytearray, pos: int = 0) -> tuple[Optional[int], int]:
    """Liefert (wert, neue_pos) oder (None, pos) falls unvollständig."""
    result = 0
    shift = 0
    while pos < len(buf):
        b = buf[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if not b & 0x80:
            return result, pos
        shift += 7
        if shift > 63:
            raise ValueError("Varint zu lang")
    return None, pos


def frame(msg: "PB.Main") -> bytes:
    data = msg.SerializeToString()
    return encode_varint(len(data)) + data


class FrameDecoder:
    """Sammelt Bytes und liefert vollständige PB.Main-Nachrichten."""

    def __init__(self) -> None:
        self._buf = bytearray()

    def feed(self, data: bytes) -> list["PB.Main"]:
        self._buf += data
        out = []
        while True:
            length, pos = decode_varint(self._buf)
            if length is None or len(self._buf) - pos < length:
                break
            msg = PB.Main()
            msg.ParseFromString(bytes(self._buf[pos:pos + length]))
            del self._buf[:pos + length]
            out.append(msg)
        return out


class RpcClient:
    """Thread-sicherer RPC-Client. Ein Lese-Thread verteilt Antworten."""

    def __init__(self, stream: Stream):
        self._stream = stream
        self._write_lock = threading.Lock()
        self._id_lock = threading.Lock()
        self._next_id = 1
        self._pending: dict[int, "queue.Queue[PB.Main | Exception]"] = {}
        self._pending_lock = threading.Lock()
        self._decoder = FrameDecoder()
        self._closed = threading.Event()
        self._thread: Optional[threading.Thread] = None
        self.on_unsolicited: Optional[Callable[["PB.Main"], None]] = None
        self.on_closed: Optional[Callable[[Optional[Exception]], None]] = None

    # ── Lebenszyklus ────────────────────────────────────────────────
    def start(self) -> "RpcClient":
        self._thread = threading.Thread(target=self._reader, name="rpc-reader", daemon=True)
        self._thread.start()
        return self

    def close(self, send_stop: bool = True) -> None:
        if self._closed.is_set():
            return
        if send_stop:
            try:
                msg = PB.Main(command_id=self._new_id())
                msg.stop_session.SetInParent()
                self._write(msg)
            except Exception:  # noqa: BLE001 – beim Schließen egal
                pass
        self._closed.set()
        try:
            self._stream.close()
        except Exception:  # noqa: BLE001
            pass
        self._fail_all(RpcClosed("Verbindung geschlossen"))

    @property
    def is_open(self) -> bool:
        return not self._closed.is_set()

    # ── Senden / Empfangen ──────────────────────────────────────────
    def _new_id(self) -> int:
        with self._id_lock:
            cid = self._next_id
            self._next_id = self._next_id + 1 if self._next_id < 0xFFFFFFF0 else 1
            return cid

    def _write(self, msg: "PB.Main") -> None:
        if self._closed.is_set():
            raise RpcClosed("Verbindung geschlossen")
        data = frame(msg)
        with self._write_lock:
            self._stream.write(data)

    def _fail_all(self, exc: Exception) -> None:
        with self._pending_lock:
            for q in self._pending.values():
                q.put(exc)
            self._pending.clear()

    def _reader(self) -> None:
        error: Optional[Exception] = None
        try:
            while not self._closed.is_set():
                data = self._stream.read(4096)
                if not data:
                    continue
                for msg in self._decoder.feed(data):
                    self._dispatch(msg)
        except Exception as exc:  # noqa: BLE001 – Port weg, Gerät abgesteckt …
            if not self._closed.is_set():
                log.warning("RPC-Lesefehler: %s", exc)
                error = exc
        finally:
            was_open = not self._closed.is_set()
            self._closed.set()
            self._fail_all(RpcClosed(f"Verbindung verloren: {error}" if error else "Verbindung geschlossen"))
            if was_open and self.on_closed:
                self.on_closed(error)

    def _dispatch(self, msg: "PB.Main") -> None:
        with self._pending_lock:
            q = self._pending.get(msg.command_id)
        if q is not None:
            q.put(msg)
        elif self.on_unsolicited:
            try:
                self.on_unsolicited(msg)
            except Exception:  # noqa: BLE001
                log.exception("Fehler im Frame-Callback")
        else:
            log.debug("Unerwartete Nachricht: %s", msg.WhichOneof("content"))

    # ── Öffentliche API ─────────────────────────────────────────────
    def stream(
        self,
        build: Callable[["PB.Main"], None] | Iterable[Callable[["PB.Main"], None]],
        timeout: float = DEFAULT_TIMEOUT,
        what: str = "",
    ) -> Iterator["PB.Main"]:
        """Sendet eine Anfrage (ein oder mehrere Teile) und liefert alle Antwortteile.

        ``build`` füllt eine leere PB.Main-Nachricht. Bei mehreren Teilen
        (z. B. Datei schreiben) wird ``has_next`` automatisch gesetzt.
        """
        parts = iter([build] if callable(build) else build)
        cid = self._new_id()
        q: "queue.Queue[PB.Main | Exception]" = queue.Queue()
        with self._pending_lock:
            self._pending[cid] = q
        try:
            # Teile lazy senden (große Uploads), mit einem Element Vorschau für has_next.
            current = next(parts)
            while current is not None:
                following = next(parts, None)
                msg = PB.Main(command_id=cid, has_next=following is not None)
                current(msg)
                self._write(msg)
                current = following
                if not q.empty():
                    break  # Gerät hat vorzeitig geantwortet (meist ein Fehler)
            while True:
                try:
                    item = q.get(timeout=timeout)
                except queue.Empty:
                    raise RpcTimeout(f"Keine Antwort vom Gerät ({what or 'RPC'})") from None
                if isinstance(item, Exception):
                    raise item
                if item.command_status != PB.OK:
                    raise RpcError(item.command_status, what)
                yield item
                if not item.has_next:
                    return
        finally:
            with self._pending_lock:
                self._pending.pop(cid, None)

    def call(self, build, timeout: float = DEFAULT_TIMEOUT, what: str = "") -> list["PB.Main"]:
        return list(self.stream(build, timeout=timeout, what=what))

    def send_no_reply(self, build: Callable[["PB.Main"], None]) -> None:
        """Für Befehle, auf die das Gerät nicht mehr antwortet (Reboot)."""
        msg = PB.Main(command_id=self._new_id())
        build(msg)
        self._write(msg)
