"""Komfort-API über dem RPC-Client: Speicher, System, Apps, Bildschirm."""

from __future__ import annotations

import hashlib
import posixpath
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterator, Optional

from ..proto import flipper_pb2, gui_pb2, storage_pb2, system_pb2
from .rpc import RpcClient, RpcError

CHUNK = 512  # PB_Storage.File.data max_size (storage.options)
UPDATE_DIR = "/ext/update"
UPDATE_IMAGE = UPDATE_DIR + "/furi_esp32.bin"

Progress = Optional[Callable[[int, int], None]]  # (fertig, gesamt) in Bytes


@dataclass
class Entry:
    name: str
    is_dir: bool
    size: int = 0
    md5: str = ""

    @staticmethod
    def from_pb(f: "storage_pb2.File") -> "Entry":
        return Entry(f.name, f.type == storage_pb2.File.DIR, f.size, f.md5sum)


def join(*parts: str) -> str:
    return posixpath.join(*parts)


class Device:
    def __init__(self, rpc: RpcClient):
        self.rpc = rpc
        self._info: dict[str, str] = {}

    def close(self) -> None:
        self.rpc.close()

    # ── System ──────────────────────────────────────────────────────
    def ping(self, payload: bytes = b"esp32") -> bool:
        def fill(m):
            m.system_ping_request.data = payload
        resp = self.rpc.call(fill, timeout=3, what="Ping")
        return resp[-1].system_ping_response.data == payload

    def device_info(self, refresh: bool = False) -> dict[str, str]:
        if self._info and not refresh:
            return self._info
        info = {}
        for m in self.rpc.stream(lambda m: m.system_device_info_request.SetInParent(), what="Geräteinfo"):
            r = m.system_device_info_response
            if r.key:
                info[r.key] = r.value
        self._info = info
        return info

    def power_info(self) -> dict[str, str]:
        info = {}
        for m in self.rpc.stream(lambda m: m.system_power_info_request.SetInParent(), what="Akku"):
            r = m.system_power_info_response
            if r.key:
                info[r.key] = r.value
        return info

    @property
    def firmware_version(self) -> str:
        return self.device_info().get("firmware_esp32_version", "")

    @property
    def board(self) -> str:
        return self.device_info().get("firmware_esp32_board", "")

    @property
    def has_ota(self) -> bool:
        return self.device_info().get("firmware_esp32_ota", "") in ("1", "yes", "true")

    def reboot(self, mode: str = "os") -> None:
        modes = {
            "os": system_pb2.RebootRequest.OS,
            "dfu": system_pb2.RebootRequest.DFU,  # ROM-Download-Modus → esptool
            "update": system_pb2.RebootRequest.UPDATE,
        }

        def fill(m):
            m.system_reboot_request.mode = modes[mode]
        self.rpc.send_no_reply(fill)

    def set_datetime_now(self) -> None:
        import datetime as _dt
        now = _dt.datetime.now()

        def fill(m):
            d = m.system_set_datetime_request.datetime
            d.year, d.month, d.day = now.year, now.month, now.day
            d.hour, d.minute, d.second = now.hour, now.minute, now.second
            d.weekday = now.isoweekday()
        self.rpc.call(fill, what="Uhrzeit setzen")

    # ── Speicher ────────────────────────────────────────────────────
    def storage_info(self, path: str = "/ext") -> tuple[int, int]:
        def fill(m):
            m.storage_info_request.path = path
        r = self.rpc.call(fill, what="Speicherinfo")[-1].storage_info_response
        return r.total_space, r.free_space

    def list(self, path: str, md5: bool = False) -> list[Entry]:
        def fill(m):
            m.storage_list_request.path = path
            m.storage_list_request.include_md5 = md5
        out: list[Entry] = []
        for m in self.rpc.stream(fill, what=f"Liste {path}"):
            out.extend(Entry.from_pb(f) for f in m.storage_list_response.file)
        out.sort(key=lambda e: (not e.is_dir, e.name.lower()))
        return out

    def stat(self, path: str) -> Optional[Entry]:
        def fill(m):
            m.storage_stat_request.path = path
        try:
            r = self.rpc.call(fill, what=f"Stat {path}")[-1]
        except RpcError as exc:
            if exc.status_name in ("ERROR_STORAGE_NOT_EXIST", "ERROR_STORAGE_INVALID_NAME"):
                return None
            raise
        f = r.storage_stat_response.file
        return Entry(posixpath.basename(path), f.type == storage_pb2.File.DIR, f.size)

    def exists(self, path: str) -> bool:
        return self.stat(path) is not None

    def md5(self, path: str) -> str:
        def fill(m):
            m.storage_md5sum_request.path = path
        return self.rpc.call(fill, timeout=60, what=f"MD5 {path}")[-1].storage_md5sum_response.md5sum

    def mkdir(self, path: str) -> None:
        def fill(m):
            m.storage_mkdir_request.path = path
        try:
            self.rpc.call(fill, what=f"Ordner {path}")
        except RpcError as exc:
            if exc.status_name != "ERROR_STORAGE_EXIST":
                raise

    def makedirs(self, path: str) -> None:
        """Wie ``mkdir -p`` ab /ext bzw. /int."""
        parts = [p for p in path.split("/") if p]
        cur = ""
        for i, p in enumerate(parts):
            cur += "/" + p
            if i == 0:
                continue  # /ext, /int existieren immer
            self.mkdir(cur)

    def delete(self, path: str, recursive: bool = False) -> None:
        def fill(m):
            m.storage_delete_request.path = path
            m.storage_delete_request.recursive = recursive
        self.rpc.call(fill, timeout=120, what=f"Löschen {path}")

    def rename(self, old: str, new: str) -> None:
        def fill(m):
            m.storage_rename_request.old_path = old
            m.storage_rename_request.new_path = new
        self.rpc.call(fill, what=f"Umbenennen {old}")

    def read(self, path: str, progress: Progress = None, total: int = 0) -> bytes:
        def fill(m):
            m.storage_read_request.path = path
        data = bytearray()
        if progress and not total:
            st = self.stat(path)
            total = st.size if st else 0
        for m in self.rpc.stream(fill, timeout=30, what=f"Lesen {path}"):
            data += m.storage_read_response.file.data
            if progress:
                progress(len(data), total)
        return bytes(data)

    def write(self, path: str, data: bytes, progress: Progress = None) -> None:
        total = len(data)

        def parts() -> Iterator[Callable]:
            if total == 0:
                def empty(m):
                    m.storage_write_request.path = path
                yield empty
                return
            for off in range(0, total, CHUNK):
                chunk = data[off:off + CHUNK]

                def fill(m, chunk=chunk, done=off + len(chunk)):
                    m.storage_write_request.path = path
                    m.storage_write_request.file.data = chunk
                    if progress:
                        progress(done, total)
                yield fill

        self.rpc.call(parts(), timeout=60, what=f"Schreiben {path}")

    def upload(self, local: Path, remote: str, progress: Progress = None) -> None:
        self.write(remote, Path(local).read_bytes(), progress)

    def upload_if_changed(self, data: bytes, remote: str, progress: Progress = None) -> bool:
        """Lädt nur hoch, wenn Größe oder MD5 abweichen. True = übertragen."""
        st = self.stat(remote)
        if st and not st.is_dir and st.size == len(data):
            if self.md5(remote) == hashlib.md5(data).hexdigest():
                return False
        self.makedirs(posixpath.dirname(remote))
        self.write(remote, data, progress)
        return True

    def walk(self, path: str) -> Iterator[tuple[str, list[Entry], list[Entry]]]:
        entries = self.list(path)
        dirs = [e for e in entries if e.is_dir]
        files = [e for e in entries if not e.is_dir]
        yield path, dirs, files
        for d in dirs:
            yield from self.walk(join(path, d.name))

    def download_tree(self, remote: str, local: Path, progress: Optional[Callable[[str], None]] = None) -> int:
        count = 0
        for cur, _dirs, files in self.walk(remote):
            rel = posixpath.relpath(cur, remote)
            target = Path(local) / ("" if rel == "." else rel)
            target.mkdir(parents=True, exist_ok=True)
            for f in files:
                if progress:
                    progress(join(cur, f.name))
                (target / f.name).write_bytes(self.read(join(cur, f.name)))
                count += 1
        return count

    # ── OTA-Update ──────────────────────────────────────────────────
    def start_ota_update(self, image: bytes, progress: Progress = None) -> None:
        """Lädt furi_esp32.bin nach /ext/update und startet den Updater auf dem Gerät."""
        self.makedirs(UPDATE_DIR)
        self.upload_if_changed(image, UPDATE_IMAGE, progress)

        def fill(m):
            m.system_update_request.update_manifest = UPDATE_IMAGE
        resp = self.rpc.call(fill, what="Update vorbereiten")[-1]
        code = resp.system_update_response.code
        if code != system_pb2.UpdateResponse.OK:
            name = system_pb2.UpdateResponse.UpdateResultCode.Name(code)
            raise RpcError(resp.command_status or 1, f"Update abgelehnt ({name})")
        self.reboot("update")

    # ── Apps ────────────────────────────────────────────────────────
    def app_start(self, name_or_path: str, args: str = "") -> None:
        def fill(m):
            m.app_start_request.name = name_or_path
            m.app_start_request.args = args
        self.rpc.call(fill, what=f"App starten {name_or_path}")

    def app_lock_status(self) -> bool:
        r = self.rpc.call(lambda m: m.app_lock_status_request.SetInParent(), what="App-Status")[-1]
        return r.app_lock_status_response.locked

    # ── Bildschirm ──────────────────────────────────────────────────
    def screen_start(self, on_frame: Callable[[bytes, int], None]) -> None:
        def handler(msg):
            if msg.WhichOneof("content") == "gui_screen_frame":
                on_frame(msg.gui_screen_frame.data, msg.gui_screen_frame.orientation)
        self.rpc.on_unsolicited = handler
        self.rpc.call(lambda m: m.gui_start_screen_stream_request.SetInParent(), what="Bildschirm")

    def screen_stop(self) -> None:
        try:
            self.rpc.call(lambda m: m.gui_stop_screen_stream_request.SetInParent(), what="Bildschirm")
        finally:
            self.rpc.on_unsolicited = None

    def send_input(self, key: str, kind: str = "short") -> None:
        """key: up/down/left/right/ok/back; kind: short/long. Sendet die volle Sequenz."""
        k = getattr(gui_pb2, key.upper())
        seq = ["PRESS", "SHORT", "RELEASE"] if kind == "short" else ["PRESS", "LONG", "RELEASE"]
        for t in seq:
            def fill(m, t=t):
                m.gui_send_input_event_request.key = k
                m.gui_send_input_event_request.type = getattr(gui_pb2, t)
            self.rpc.call(fill, what="Taste")


def frame_to_rows(data: bytes, width: int = 128, height: int = 64) -> list[list[bool]]:
    """Dekodiert einen Flipper-Framebuffer (u8g2-Seitenformat: je Byte 8 Pixel senkrecht)."""
    rows = [[False] * width for _ in range(height)]
    for page in range(height // 8):
        for x in range(width):
            idx = page * width + x
            if idx >= len(data):
                return rows
            b = data[idx]
            for bit in range(8):
                rows[page * 8 + bit][x] = bool(b >> bit & 1)
    return rows


__all__ = ["Device", "Entry", "frame_to_rows", "RpcError", "UPDATE_IMAGE", "flipper_pb2"]
