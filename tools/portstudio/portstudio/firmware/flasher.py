"""Komplett-Flash (Bootloader + Partitionstabelle + Firmware) mit esptool.

Wird gebraucht für die Erstinstallation, für ein Gerät ohne laufende
Firmware oder für einen Wechsel des Partitionslayouts. Normale Updates
laufen schneller und sicherer per OTA über RPC (Device.start_ota_update).
"""

from __future__ import annotations

import logging
import os
import re
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Optional

from . import image
from ..device import ports

log = logging.getLogger(__name__)

BOOTLOADER_OFFSET = 0x0
PARTITION_OFFSET = 0x8000

StatusFn = Optional[Callable[[str], None]]
ProgressFn = Optional[Callable[[int, int], None]]


@dataclass
class FlashSet:
    bootloader: bytes
    partition_table: bytes
    firmware: bytes
    chip: str = "esp32s3"
    extra: dict[int, bytes] = field(default_factory=dict)

    def plan(self) -> list[tuple[int, bytes, str]]:
        """Prüft alles und liefert [(offset, daten, name)] in Schreibreihenfolge."""
        image.check_bootloader(self.bootloader, self.chip)
        image.check_firmware(self.firmware, self.chip)
        parts = image.parse_partition_table(self.partition_table)
        app = image.find_first_app(parts)
        if app is None:
            raise image.ImageError("Partitionstabelle ohne App-Partition")
        if len(self.firmware) > app.size:
            raise image.ImageError("Firmware ist größer als die App-Partition")
        plan = [
            (BOOTLOADER_OFFSET, self.bootloader, "bootloader.bin"),
            (PARTITION_OFFSET, self.partition_table, "partition-table.bin"),
            (app.offset, self.firmware, "furi_esp32.bin"),
        ]
        ota = image.find_otadata(parts)
        if ota:
            # otadata leeren → Bootloader startet sicher von der ersten App-Partition.
            plan.append((ota.offset, b"\xff" * ota.size, "otadata (leer)"))
        for off, data in sorted(self.extra.items()):
            plan.append((off, data, f"0x{off:x}"))
        return plan


def parse_flash_args(text: str) -> dict[str, int]:
    """Liest ESP-IDFs flash_project_args/flash_args.txt → {dateiname: offset}."""
    out = {}
    for line in text.splitlines():
        m = re.match(r"\s*(0x[0-9a-fA-F]+)\s+(\S+)", line)
        if m:
            out[Path(m.group(2)).name] = int(m.group(1), 16)
    return out


def esptool_command() -> list[str]:
    """Startbefehl für esptool – auch aus einem PyInstaller-Bundle heraus."""
    if getattr(sys, "frozen", False):
        return [sys.executable, "--run-esptool"]
    return [sys.executable, "-m", "esptool"]


_PERCENT = re.compile(r"(\d{1,3}(?:\.\d+)?)\s*%")


def run_esptool(args: list[str], status: StatusFn = None, progress: ProgressFn = None) -> None:
    """Führt esptool als Unterprozess aus und meldet Zeilen + Prozent zurück.

    Als Unterprozess, weil esptool globalen Zustand (Logger, Konsole) hat und
    ein Abbruch so das GUI nicht mitreißt.
    """
    env = dict(os.environ, PYTHONUNBUFFERED="1", NO_COLOR="1", TERM="dumb", COLUMNS="120")
    proc = subprocess.Popen(esptool_command() + args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            env=env, **_no_window())
    assert proc.stdout is not None
    buf = b""
    tail: list[str] = []
    while True:
        ch = proc.stdout.read(1)
        if not ch:
            break
        if ch not in (b"\r", b"\n"):
            buf += ch
            continue
        line = buf.decode("utf-8", "replace").strip()
        buf = b""
        if not line:
            continue
        tail = (tail + [line])[-8:]
        m = _PERCENT.search(line)
        if m and progress:
            progress(int(float(m.group(1)) * 10), 1000)
        elif status:
            status(line)
        log.info("esptool: %s", line)
    if proc.wait() != 0:
        raise RuntimeError("esptool ist fehlgeschlagen:\n" + "\n".join(tail))


def _no_window() -> dict:
    if sys.platform == "win32":
        return {"creationflags": 0x08000000}  # CREATE_NO_WINDOW
    return {}


def wait_for_console(timeout: float = 30.0) -> str:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        p = ports.find_console()
        if p:
            time.sleep(0.5)
            return p.device
        time.sleep(0.3)
    raise TimeoutError(
        "Kein Download-Port (303a:1001) erschienen. BOOT-Taste halten, Gerät einstecken und erneut versuchen.")


def flash(port: str, flash_set: FlashSet, status: StatusFn = None, progress: ProgressFn = None,
          erase_all: bool = False) -> None:
    """Schreibt alle Images per esptool auf ``port`` (USB-Serial/JTAG des Geräts)."""
    plan = flash_set.plan()
    with tempfile.TemporaryDirectory(prefix="portstudio-flash-") as tmp:
        args = ["--chip", flash_set.chip, "--port", port, "--baud", "921600",
                "--before", "default-reset", "--after", "hard-reset", "write-flash"]
        if erase_all:
            args.append("--erase-all")
        for i, (offset, data, name) in enumerate(plan):
            f = Path(tmp) / f"{i}.bin"
            f.write_bytes(data)
            args += [f"0x{offset:x}", str(f)]
            if status:
                status(f"0x{offset:06x}  {name}  ({len(data) // 1024} KiB)")
        run_esptool(args, status, progress)
