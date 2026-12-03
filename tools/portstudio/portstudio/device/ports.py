"""USB-Erkennung des Geräts und Aufbau der RPC-Sitzung.

Das Gerät meldet sich in zwei Rollen:

* **Konsole** – ESP32-S3 USB-Serial/JTAG (VID 303a, PID 1001). Hier laufen
  Logs und esptool. Die Firmware lauscht dort auf die Zeile ``qflipper``.
* **Bridge** – nach ``qflipper`` schaltet die Firmware den USB-Port auf ein
  TinyUSB-CDC mit Flipper-IDs (VID 0483, PID 5740) um. Dort läuft ein
  Mini-CLI mit ``start_rpc_session`` → Protobuf-RPC.

Bridge und Konsole schließen sich aus: solange die Bridge aktiv ist, gibt es
keinen esptool-Port. Schließt das Programm die Verbindung (DTR low), verlässt
die Firmware den Bridge-Modus nach kurzer Zeit von selbst.
"""

from __future__ import annotations

import logging
import sys
import time
from dataclasses import dataclass
from typing import Optional

import serial
from serial.tools import list_ports

from .rpc import RpcClient

log = logging.getLogger(__name__)

ESPRESSIF_VID = 0x303A
USJ_PID = 0x1001
BRIDGE_VID = 0x0483
BRIDGE_PID = 0x5740

WAKEUP = b"\r\nqflipper\r\n"
RPC_START = b"start_rpc_session\r"
PROMPT = b">: "


@dataclass
class FoundPort:
    device: str
    role: str  # "bridge" | "console"
    description: str = ""
    serial_number: str = ""

    @property
    def label(self) -> str:
        role = "RPC-Bridge" if self.role == "bridge" else "Konsole / esptool"
        return f"{self.device} ({role})"


def _skip_mac_duplicate(device: str) -> bool:
    # macOS listet jeden Port zweimal; nur /dev/cu.* verwenden.
    return sys.platform == "darwin" and device.startswith("/dev/tty.")


def find_ports() -> list[FoundPort]:
    found = []
    for p in list_ports.comports():
        if p.vid is None or _skip_mac_duplicate(p.device):
            continue
        if p.vid == BRIDGE_VID and p.pid == BRIDGE_PID:
            found.append(FoundPort(p.device, "bridge", p.description or "", p.serial_number or ""))
        elif p.vid == ESPRESSIF_VID and p.pid == USJ_PID:
            found.append(FoundPort(p.device, "console", p.description or "", p.serial_number or ""))
    return found


def find_bridge() -> Optional[FoundPort]:
    return next((p for p in find_ports() if p.role == "bridge"), None)


def find_console() -> Optional[FoundPort]:
    return next((p for p in find_ports() if p.role == "console"), None)


def send_wakeup(device: str) -> str:
    """Schickt ``qflipper`` an die USJ-Konsole. Liefert die Antwortzeile (falls da)."""
    with serial.Serial() as port:
        port.port = device
        port.baudrate = 115200
        port.timeout = 0.3
        # USJ: DTR→GPIO0, RTS→EN. RTS nie setzen, sonst Reset.
        port.rts = False
        port.dtr = True  # wie qT-Embed: DTR an, RTS aus
        port.open()
        port.write(WAKEUP)
        port.flush()
        reply = port.read(128)
    return reply.decode("latin-1", "replace").strip()


def _read_until(port: serial.SerialBase, marker: bytes, timeout: float) -> bytes:
    buf = bytearray()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        chunk = port.read(port.in_waiting or 1)
        if chunk:
            buf += chunk
            if marker in buf:
                return bytes(buf)
    raise TimeoutError(f"Gerät antwortet nicht (erwartet {marker!r}, bekam {bytes(buf[-60:])!r})")


def open_rpc(url_or_device: str, timeout: float = 5.0) -> RpcClient:
    """Öffnet die Bridge (Gerätepfad oder pyserial-URL wie ``socket://host:port``)
    und startet die RPC-Sitzung."""
    port = serial.serial_for_url(url_or_device, do_not_open=True, baudrate=230400, timeout=0.05)
    port.open()
    try:
        port.dtr = True  # DTR high → Firmware schickt den CLI-Prompt
    except (OSError, serial.SerialException, AttributeError):
        pass
    try:
        try:
            _read_until(port, PROMPT, 1.5)
        except TimeoutError:
            port.write(b"\r")  # Prompt verpasst? Neu anfordern.
            _read_until(port, PROMPT, timeout)
        port.reset_input_buffer()
        port.write(RPC_START)
        _read_until(port, RPC_START + b"\n", timeout)
    except Exception:
        port.close()
        raise
    client = RpcClient(port).start()
    return client


def connect(wait: float = 15.0, wake: bool = True, progress=None) -> RpcClient:
    """Sucht das Gerät, weckt es bei Bedarf in den Bridge-Modus und verbindet."""
    deadline = time.monotonic() + wait
    woke: set[str] = set()
    while True:
        bridge = find_bridge()
        if bridge:
            if progress:
                progress(f"Verbinde mit {bridge.device} …")
            # Nach dem Umschalten braucht das CDC einen Moment.
            for attempt in range(3):
                try:
                    return open_rpc(bridge.device)
                except (serial.SerialException, OSError, TimeoutError) as exc:
                    log.info("Bridge noch nicht bereit (%s), Versuch %d", exc, attempt + 1)
                    time.sleep(1.0)
            return open_rpc(bridge.device)
        console = find_console()
        if console and wake and console.device not in woke:
            if progress:
                progress(f"Gerät auf {console.device} gefunden, schalte in den RPC-Modus …")
            try:
                reply = send_wakeup(console.device)
                log.info("Wake-up an %s: %s", console.device, reply or "(keine Antwort)")
                woke.add(console.device)
            except (serial.SerialException, OSError) as exc:
                raise ConnectionError(
                    f"{console.device} ist belegt (Serieller Monitor offen?): {exc}") from exc
        if time.monotonic() > deadline:
            if console:
                raise ConnectionError(
                    "Gerät gefunden, aber es wechselt nicht in den RPC-Modus. "
                    "Firmware zu alt? Dann einmal per „Firmware → Komplett flashen“ aktualisieren "
                    "oder im Sperrmenü „Enable qFlipper“ wählen.")
            raise ConnectionError("Kein Gerät gefunden. USB-Kabel (Daten!) prüfen.")
        time.sleep(0.5)
