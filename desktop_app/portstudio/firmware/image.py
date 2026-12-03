"""Prüfung von ESP-IDF-Images und Partitionstabellen vor dem Flashen."""

from __future__ import annotations

import struct
from dataclasses import dataclass
from typing import Optional

IMAGE_MAGIC = 0xE9
APP_DESC_MAGIC = 0xABCD5432
PROJECT_NAME = "furi_esp32"

# esp_chip_id_t (esp_app_format.h)
CHIP_IDS = {0: "esp32", 2: "esp32s2", 5: "esp32c3", 9: "esp32s3", 12: "esp32c2", 13: "esp32c6",
            16: "esp32h2", 18: "esp32p4"}


class ImageError(ValueError):
    pass


def _cstr(raw: bytes) -> str:
    return raw.split(b"\0", 1)[0].decode("utf-8", "replace")


@dataclass
class AppImage:
    chip: str
    version: str
    project: str
    build_date: str
    idf_version: str
    size: int


def parse_app_image(data: bytes) -> AppImage:
    """Liest Header + esp_app_desc_t einer App (furi_esp32.bin)."""
    if len(data) < 256:
        raise ImageError("Datei zu klein für ein ESP32-Image")
    if data[0] != IMAGE_MAGIC:
        raise ImageError("Kein ESP32-Image (falsches Magic-Byte)")
    chip_id = struct.unpack_from("<H", data, 12)[0]
    chip = CHIP_IDS.get(chip_id, f"unbekannt ({chip_id})")
    magic = struct.unpack_from("<I", data, 32)[0]
    if magic != APP_DESC_MAGIC:
        raise ImageError("Image ohne App-Beschreibung – ist das ein Bootloader statt furi_esp32.bin?")
    return AppImage(
        chip=chip,
        version=_cstr(data[48:80]),
        project=_cstr(data[80:112]),
        build_date=f"{_cstr(data[128:144])} {_cstr(data[112:128])}".strip(),
        idf_version=_cstr(data[144:176]),
        size=len(data),
    )


def check_firmware(data: bytes, expect_chip: str = "esp32s3") -> AppImage:
    img = parse_app_image(data)
    if img.chip != expect_chip:
        raise ImageError(f"Image ist für {img.chip}, das Gerät ist ein {expect_chip}")
    if img.project != PROJECT_NAME:
        raise ImageError(f"Image ist „{img.project}“, keine Port-Firmware ({PROJECT_NAME})")
    return img


def check_bootloader(data: bytes, expect_chip: str = "esp32s3") -> None:
    if len(data) < 24 or data[0] != IMAGE_MAGIC:
        raise ImageError("bootloader.bin ist kein ESP32-Image")
    chip = CHIP_IDS.get(struct.unpack_from("<H", data, 12)[0])
    if chip != expect_chip:
        raise ImageError(f"Bootloader ist für {chip}, erwartet {expect_chip}")


# ── Partitionstabelle (esp_partition_info_t, je 32 Byte) ───────────────────
PART_MAGIC = 0x50AA
PART_MD5_MAGIC = 0xEBEB


@dataclass
class Partition:
    label: str
    type: int
    subtype: int
    offset: int
    size: int


def parse_partition_table(data: bytes) -> list[Partition]:
    parts = []
    for off in range(0, min(len(data), 0xC00), 32):
        magic = struct.unpack_from("<H", data, off)[0]
        if magic == PART_MD5_MAGIC or magic == 0xFFFF:
            break
        if magic != PART_MAGIC:
            raise ImageError("Ungültige Partitionstabelle")
        ptype, sub, offset, size = struct.unpack_from("<BBII", data, off + 2)
        label = _cstr(data[off + 12:off + 28])
        parts.append(Partition(label, ptype, sub, offset, size))
    if not parts:
        raise ImageError("Partitionstabelle ist leer")
    return parts


def find_otadata(parts: list[Partition]) -> Optional[Partition]:
    return next((p for p in parts if p.type == 1 and p.subtype == 0), None)


def find_first_app(parts: list[Partition]) -> Optional[Partition]:
    return next((p for p in parts if p.type == 0), None)
