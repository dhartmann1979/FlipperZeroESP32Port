"""Tests ohne Hardware: RPC, Speicher, SD-Abgleich, Apps und OTA gegen den Emulator."""

import hashlib
import io
import os
import struct
import time
import zipfile
from pathlib import Path

import pytest

from portstudio.content import AppInfo, SdBundle, apply_sync, install_app, installed_apps, plan_sync, \
    read_fap_manifest, uninstall_app
from portstudio.device.device import Device, frame_to_rows
from portstudio.device.ports import open_rpc
from portstudio.device.rpc import FrameDecoder, RpcError, decode_varint, encode_varint, frame
from portstudio.emulator import Emulator
from portstudio.firmware import flasher, image, releases
from portstudio.proto import flipper_pb2, system_pb2

REPO = Path(__file__).resolve().parents[3]


@pytest.fixture
def emu(tmp_path):
    e = Emulator(tmp_path / "dev").start()
    yield e
    e.stop()


@pytest.fixture
def dev(emu):
    d = Device(open_rpc(emu.url))
    yield d
    d.close()


# ── Protokoll ──────────────────────────────────────────────────────────────
@pytest.mark.parametrize("n", [0, 1, 127, 128, 300, 2 ** 21, 2 ** 32 - 1])
def test_varint_roundtrip(n):
    enc = encode_varint(n)
    assert decode_varint(enc) == (n, len(enc))


def test_decoder_handles_split_frames():
    msgs = []
    for i in range(3):
        m = flipper_pb2.Main(command_id=i + 1)
        m.system_ping_request.data = bytes([i]) * 300
        msgs.append(frame(m))
    blob = b"".join(msgs)
    dec = FrameDecoder()
    out = []
    for i in range(0, len(blob), 7):
        out += dec.feed(blob[i:i + 7])
    assert [m.command_id for m in out] == [1, 2, 3]
    assert out[2].system_ping_request.data == bytes([2]) * 300


# ── Gerät ──────────────────────────────────────────────────────────────────
def test_info_and_ping(dev):
    assert dev.ping()
    assert dev.firmware_version == "2.0.0"
    assert dev.board == "lilygo_t_embed_cc1101"
    assert dev.has_ota


def test_write_read_list_delete(dev):
    data = os.urandom(512 * 7 + 13)
    seen = []
    dev.makedirs("/ext/test/deep")
    dev.write("/ext/test/deep/blob.bin", data, lambda c, t: seen.append((c, t)))
    assert seen[-1] == (len(data), len(data))
    assert dev.read("/ext/test/deep/blob.bin") == data
    assert dev.md5("/ext/test/deep/blob.bin") == hashlib.md5(data).hexdigest()
    entries = dev.list("/ext/test/deep", md5=True)
    assert [(e.name, e.size, e.md5) for e in entries] == [("blob.bin", len(data), hashlib.md5(data).hexdigest())]
    dev.rename("/ext/test/deep/blob.bin", "/ext/test/deep/b2.bin")
    assert dev.stat("/ext/test/deep/blob.bin") is None
    assert dev.stat("/ext/test/deep/b2.bin").size == len(data)
    with pytest.raises(RpcError) as ei:
        dev.delete("/ext/test")
    assert ei.value.status_name == "ERROR_STORAGE_DIR_NOT_EMPTY"
    dev.delete("/ext/test", recursive=True)
    assert not dev.exists("/ext/test")


def test_empty_file_and_many_entries(dev):
    dev.write("/ext/empty.txt", b"")
    assert dev.read("/ext/empty.txt") == b""
    dev.mkdir("/ext/many")
    for i in range(20):
        dev.write(f"/ext/many/f{i:02}.txt", str(i).encode())
    assert len(dev.list("/ext/many")) == 20  # über mehrere has_next-Antworten verteilt


def test_upload_if_changed(dev):
    assert dev.upload_if_changed(b"abc", "/ext/x/y.txt")
    assert not dev.upload_if_changed(b"abc", "/ext/x/y.txt")
    assert dev.upload_if_changed(b"abd", "/ext/x/y.txt")


def test_write_error_reported(emu, dev):
    emu.fail_writes_over = 100
    with pytest.raises(RpcError):
        dev.write("/ext/big.bin", b"x" * 5000)
    dev.write("/ext/small.bin", b"x" * 50)  # Sitzung läuft weiter


def test_download_tree(dev, tmp_path):
    dev.makedirs("/ext/tree/sub")
    dev.write("/ext/tree/a.txt", b"A")
    dev.write("/ext/tree/sub/b.txt", b"B")
    n = dev.download_tree("/ext/tree", tmp_path / "out")
    assert n == 2
    assert (tmp_path / "out/sub/b.txt").read_bytes() == b"B"


def test_screen_stream_and_input(emu, dev):
    import threading
    got = threading.Event()
    frames = []

    def on_frame(data, orient):
        frames.append(data)
        got.set()
    dev.screen_start(on_frame)
    assert got.wait(3)
    dev.screen_stop()
    rows = frame_to_rows(frames[0])
    assert len(rows) == 64 and len(rows[0]) == 128
    assert rows[0][5] and rows[63][5]  # Rahmen oben/unten
    dev.send_input("ok")
    assert len(emu.inputs) == 3


def test_ota_update(emu, dev):
    img = _fake_app_image("2.1.0")
    dev.start_ota_update(img)
    assert (emu.storage.root / "ext/update/furi_esp32.bin").read_bytes() == img
    # Der Neustart hat keine Antwort – warten, bis der Emulator ihn verarbeitet hat
    end = time.monotonic() + 3
    while not emu.reboots and time.monotonic() < end:
        time.sleep(0.02)
    assert emu.reboots == [system_pb2.RebootRequest.UPDATE]


def test_app_start(emu, dev):
    dev.app_start("/ext/apps/Games/snake.fap")
    assert emu.started_apps == ["/ext/apps/Games/snake.fap"]


# ── SD-Abgleich und Apps ───────────────────────────────────────────────────
def _zip(files: dict) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        for k, v in files.items():
            z.writestr(k, v)
    return buf.getvalue()


def test_sync(dev):
    bundle = SdBundle.from_zip(_zip({"sdcard/a.txt": b"1", "sdcard/d/b.txt": b"22", "sdcard/d/c.txt": b"333"}))
    assert set(bundle.files) == {"a.txt", "d/b.txt", "d/c.txt"}  # sdcard/-Präfix entfernt
    plan = plan_sync(dev, bundle)
    assert {i.path for i in plan} == {"a.txt", "d/b.txt", "d/c.txt"}
    assert apply_sync(dev, bundle, plan) == 3
    assert plan_sync(dev, bundle) == []
    dev.write("/ext/d/c.txt", b"xyz")  # gleiche Größe, anderer Inhalt
    assert plan_sync(dev, bundle) == []
    assert [i.path for i in plan_sync(dev, bundle, verify_md5=True)] == ["d/c.txt"]
    dev.write("/ext/own.txt", b"mine")
    apply_sync(dev, bundle, plan_sync(dev, bundle, verify_md5=True))
    assert dev.read("/ext/own.txt") == b"mine"  # eigene Dateien bleiben


def test_fap_manifest_from_repo():
    faps = sorted((REPO / "sdcard/apps").rglob("*.fap"))
    if not faps:
        pytest.skip("keine FAPs im Repo")
    meta = read_fap_manifest(faps[0].read_bytes())
    assert meta.get("name")
    assert meta.get("api")


def test_app_install_cycle(dev):
    fap = _fake_fap("Mein Test")
    info = AppInfo.from_bytes(fap, "apps/Misc/my_test.fap")
    assert info.name == "Mein Test"
    assert info.icon and len(info.icon) == 10 and info.icon[0][0]
    install_app(dev, fap, info.path)
    inst = installed_apps(dev, with_md5=True)
    assert [(a.path, a.md5) for a in inst] == [("apps/Misc/my_test.fap", info.md5)]
    uninstall_app(dev, info.path)
    assert installed_apps(dev) == []


# ── Firmware-Dateien ───────────────────────────────────────────────────────
def _fake_app_image(version: str, chip_id: int = 9, project: str = "furi_esp32") -> bytes:
    data = bytearray(4096)
    data[0] = 0xE9
    struct.pack_into("<H", data, 12, chip_id)
    struct.pack_into("<I", data, 32, 0xABCD5432)
    data[48:48 + len(version)] = version.encode()
    data[80:80 + len(project)] = project.encode()
    data[112:120] = b"12:00:00"
    data[128:139] = b"Dec  3 2026"
    return bytes(data)


def _fake_fap(name: str) -> bytes:
    """Minimales ELF32 mit .fapmeta-Sektion."""
    icon = bytes([0]) + bytes([0x01, 0x00] + [0] * 18)
    meta = struct.pack("<IIHHHHI", 0x52474448, 1, 1, 87, 0, 16384, 3) + name.encode().ljust(32, b"\0") \
        + b"\x01" + icon.ljust(32, b"\0")
    shstr = b"\0.fapmeta\0.shstrtab\0"
    body_off = 52
    meta_off = body_off
    str_off = meta_off + len(meta)
    sh_off = (str_off + len(shstr) + 3) & ~3
    hdr = bytearray(52)
    hdr[0:4] = b"\x7fELF"
    hdr[4], hdr[5] = 1, 1
    struct.pack_into("<I", hdr, 0x20, sh_off)
    struct.pack_into("<HHH", hdr, 0x2E, 40, 3, 2)
    out = bytearray(hdr) + meta + shstr
    out += b"\0" * (sh_off - len(out))
    out += b"\0" * 40
    out += struct.pack("<IIIIIIIIII", 1, 1, 0, 0, meta_off, len(meta), 0, 0, 1, 0)
    out += struct.pack("<IIIIIIIIII", 10, 3, 0, 0, str_off, len(shstr), 0, 0, 1, 0)
    return bytes(out)


def _partition_table() -> bytes:
    rows = [("nvs", 1, 2, 0x9000, 0x6000), ("ota_0", 0, 0x10, 0x10000, 0x5F0000),
            ("ota_1", 0, 0x11, 0x600000, 0x5F0000), ("otadata", 1, 0, 0xBF0000, 0x2000)]
    out = b""
    for label, t, s, off, size in rows:
        out += struct.pack("<HBBII", 0x50AA, t, s, off, size) + label.encode().ljust(16, b"\0") + b"\0" * 4
    return out + b"\xeb\xeb" + b"\xff" * 30


def test_image_checks():
    img = image.check_firmware(_fake_app_image("2.1.0"))
    assert img.version == "2.1.0" and img.chip == "esp32s3"
    with pytest.raises(image.ImageError):
        image.check_firmware(_fake_app_image("2.1.0", chip_id=13))
    with pytest.raises(image.ImageError):
        image.check_firmware(_fake_app_image("2.1.0", project="other"))
    with pytest.raises(image.ImageError):
        image.check_firmware(b"\0" * 1000)


def test_flash_plan():
    boot = bytearray(_fake_app_image("x"))
    boot[32:36] = b"\0\0\0\0"
    fs = flasher.FlashSet(bytes(boot), _partition_table(), _fake_app_image("2.1.0"))
    plan = fs.plan()
    assert [(o, n) for o, _d, n in plan] == [(0, "bootloader.bin"), (0x8000, "partition-table.bin"),
                                            (0x10000, "furi_esp32.bin"), (0xBF0000, "otadata (leer)")]
    assert plan[3][1] == b"\xff" * 0x2000


def test_flash_args_parse():
    txt = "--flash_mode dio --flash_size 16MB\n0x0 bootloader/bootloader.bin\n0x8000 partition_table/partition-table.bin\n0x10000 furi_esp32.bin\n"
    assert flasher.parse_flash_args(txt) == {"bootloader.bin": 0, "partition-table.bin": 0x8000,
                                             "furi_esp32.bin": 0x10000}


def test_directory_source(tmp_path):
    (tmp_path / "furi_esp32.bin").write_bytes(_fake_app_image("3.0.0"))
    (tmp_path / "bootloader").mkdir()
    (tmp_path / "bootloader/bootloader.bin").write_bytes(b"\xe9" * 64)
    (tmp_path / "partition_table").mkdir()
    (tmp_path / "partition_table/partition-table.bin").write_bytes(_partition_table())
    src = releases.make_source(str(tmp_path))
    rel = src.latest()
    assert rel.version == "3.0.0"
    assert rel.can_full_flash
    assert src.fetch(rel, "bootloader.bin") == b"\xe9" * 64


def test_versions():
    assert releases.is_newer("2.0.1", "2.0.0")
    assert releases.is_newer("2.1.0-dh1", "2.0.9")
    assert not releases.is_newer("2.0.0", "2.0.0")
    assert releases.is_newer("2.0.0", "")
