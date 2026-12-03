"""SD-Karten-Inhalt (sdcard.zip / sdcard-Ordner), Abgleich und FAP-Apps."""

from __future__ import annotations

import hashlib
import io
import posixpath
import struct
import zipfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Iterable, Optional

from .device.device import Device, Entry

SD_ROOT = "/ext"
APPS_DIR = "apps"
SKIP = {".DS_Store", "Thumbs.db"}


# ── SD-Bundle ──────────────────────────────────────────────────────────────
@dataclass
class BundleFile:
    path: str  # relativ, mit "/"
    size: int
    _load: Callable[[], bytes] = field(repr=False)
    _md5: str = ""

    def data(self) -> bytes:
        return self._load()

    @property
    def md5(self) -> str:
        if not self._md5:
            self._md5 = hashlib.md5(self.data()).hexdigest()
        return self._md5


class SdBundle:
    """Dateien, die auf die SD-Karte gehören (Pfade relativ zu /ext)."""

    def __init__(self, files: Iterable[BundleFile], label: str = ""):
        self.files = {f.path: f for f in files}
        self.label = label

    @classmethod
    def from_zip(cls, data: bytes, label: str = "sdcard.zip") -> "SdBundle":
        zf = zipfile.ZipFile(io.BytesIO(data))
        names = [i for i in zf.infolist() if not i.is_dir() and posixpath.basename(i.filename) not in SKIP
                 and not i.filename.startswith("__MACOSX/")]
        # Häufiger Fehler: alles steckt in einem Ordner "sdcard/" → Präfix abschneiden.
        prefix = ""
        tops = {i.filename.split("/", 1)[0] for i in names}
        if len(tops) == 1 and all("/" in i.filename for i in names):
            prefix = tops.pop() + "/"
        return cls((BundleFile(i.filename[len(prefix):], i.file_size,
                               lambda i=i: zf.read(i)) for i in names), label)

    @classmethod
    def from_dir(cls, root: Path, label: str = "") -> "SdBundle":
        root = Path(root)
        files = []
        for p in sorted(root.rglob("*")):
            if p.is_file() and p.name not in SKIP:
                files.append(BundleFile(p.relative_to(root).as_posix(), p.stat().st_size,
                                        lambda p=p: p.read_bytes()))
        return cls(files, label or str(root))

    @property
    def total_size(self) -> int:
        return sum(f.size for f in self.files.values())

    def apps(self) -> list["AppInfo"]:
        out = []
        for f in self.files.values():
            if f.path.startswith(APPS_DIR + "/") and f.path.endswith(".fap"):
                out.append(AppInfo.from_bytes(f.data(), f.path, f.size))
        return sorted(out, key=lambda a: (a.category.lower(), a.name.lower()))

    def assets_for(self, appid: str) -> list[BundleFile]:
        """Zugehörige Daten einer App (apps_assets/<appid>/…)."""
        prefix = f"apps_assets/{appid}/"
        return [f for f in self.files.values() if f.path.startswith(prefix)]


@dataclass
class SyncItem:
    path: str
    reason: str  # "neu" | "geändert"
    size: int


def plan_sync(dev: Device, bundle: SdBundle, verify_md5: bool = False,
              status: Optional[Callable[[str], None]] = None,
              only_prefix: str = "") -> list[SyncItem]:
    """Vergleicht das Bundle mit der Karte (ein Listing pro Ordner)."""
    by_dir: dict[str, list[BundleFile]] = {}
    for f in bundle.files.values():
        if only_prefix and not f.path.startswith(only_prefix):
            continue
        by_dir.setdefault(posixpath.dirname(f.path), []).append(f)
    plan: list[SyncItem] = []
    for rel_dir in sorted(by_dir):
        remote_dir = posixpath.join(SD_ROOT, rel_dir) if rel_dir else SD_ROOT
        if status:
            status(f"Prüfe {remote_dir}")
        try:
            listing = {e.name: e for e in dev.list(remote_dir, md5=verify_md5) if not e.is_dir}
        except Exception:  # Ordner fehlt → alles neu  # noqa: BLE001
            listing = {}
        for f in sorted(by_dir[rel_dir], key=lambda x: x.path):
            remote: Optional[Entry] = listing.get(posixpath.basename(f.path))
            if remote is None:
                plan.append(SyncItem(f.path, "neu", f.size))
            elif remote.size != f.size or (verify_md5 and remote.md5 and remote.md5 != f.md5):
                plan.append(SyncItem(f.path, "geändert", f.size))
    return plan


def apply_sync(dev: Device, bundle: SdBundle, plan: list[SyncItem],
               progress: Optional[Callable[[int, int, str], None]] = None,
               cancelled: Callable[[], bool] = lambda: False) -> int:
    """Überträgt die Dateien aus ``plan``. progress(bytes_fertig, bytes_gesamt, pfad)."""
    total = sum(i.size for i in plan) or 1
    done = 0
    made_dirs: set[str] = set()
    count = 0
    for item in plan:
        if cancelled():
            break
        remote = posixpath.join(SD_ROOT, item.path)
        d = posixpath.dirname(remote)
        if d not in made_dirs:
            dev.makedirs(d)
            made_dirs.add(d)
        base = done

        def cb(cur, _tot, base=base, path=item.path):
            if progress:
                progress(base + cur, total, path)
        dev.write(remote, bundle.files[item.path].data(), cb)
        done += item.size
        count += 1
        if progress:
            progress(done, total, item.path)
    return count


# ── FAP-Metadaten ──────────────────────────────────────────────────────────
FAP_MAGIC = 0x52474448


@dataclass
class AppInfo:
    path: str  # relativ zu /ext, z. B. apps/Games/snake.fap
    name: str
    size: int = 0
    app_version: int = 0
    api: str = ""
    icon: Optional[list[list[bool]]] = None  # 10×10
    md5: str = ""

    @property
    def appid(self) -> str:
        return posixpath.splitext(posixpath.basename(self.path))[0]

    @property
    def category(self) -> str:
        parts = self.path.split("/")
        return "/".join(parts[1:-1]) if len(parts) > 2 else "Sonstige"

    @property
    def remote_path(self) -> str:
        return posixpath.join(SD_ROOT, self.path)

    @classmethod
    def from_bytes(cls, data: bytes, path: str, size: int = 0) -> "AppInfo":
        meta = read_fap_manifest(data)
        name = meta.get("name") or posixpath.splitext(posixpath.basename(path))[0]
        return cls(path=path, name=name, size=size or len(data), app_version=meta.get("app_version", 0),
                   api=meta.get("api", ""), icon=meta.get("icon"),
                   md5=hashlib.md5(data).hexdigest())


def _elf_section(data: bytes, wanted: str) -> Optional[bytes]:
    if data[:4] != b"\x7fELF" or data[4] != 1:  # nur ELF32
        return None
    endian = "<" if data[5] == 1 else ">"
    shoff, = struct.unpack_from(endian + "I", data, 0x20)
    shentsize, shnum, shstrndx = struct.unpack_from(endian + "HHH", data, 0x2E)
    if not shoff or shstrndx >= shnum:
        return None

    def sh(i):
        return struct.unpack_from(endian + "IIIIIIIIII", data, shoff + i * shentsize)
    str_off = sh(shstrndx)[4]
    for i in range(shnum):
        name_off, _t, _f, _a, off, size, *_ = sh(i)
        end = data.index(b"\0", str_off + name_off)
        if data[str_off + name_off:end].decode(errors="replace") == wanted:
            return data[off:off + size]
    return None


def read_fap_manifest(data: bytes) -> dict:
    try:
        sec = _elf_section(data, ".fapmeta")
    except (struct.error, ValueError, IndexError):
        sec = None
    if not sec or len(sec) < 52:
        return {}
    magic, ver, api_minor, api_major, _hw, _stack, app_ver = struct.unpack_from("<IIHHHHI", sec, 0)
    if magic != FAP_MAGIC:
        return {}
    name = sec[20:52].split(b"\0", 1)[0].decode("utf-8", "replace")
    out = {"name": name, "app_version": app_ver, "api": f"{api_major}.{api_minor}", "manifest_version": ver}
    if len(sec) > 53 and sec[52]:
        out["icon"] = decode_icon(sec[53:53 + 32])
    return out


def decode_icon(raw: bytes, w: int = 10, h: int = 10) -> Optional[list[list[bool]]]:
    """Flipper-Icon: 1 Byte Header (0 = unkomprimiert), dann XBM (LSB zuerst, Zeilen auf Byte gerundet)."""
    if not raw or raw[0] != 0:
        return None
    bits = raw[1:]
    stride = (w + 7) // 8
    if len(bits) < stride * h:
        return None
    return [[bool(bits[y * stride + x // 8] >> (x % 8) & 1) for x in range(w)] for y in range(h)]


def installed_apps(dev: Device, with_md5: bool = False) -> list[AppInfo]:
    """Alle .fap unter /ext/apps (ohne die Dateien herunterzuladen)."""
    out = []
    root = posixpath.join(SD_ROOT, APPS_DIR)
    try:
        for cur, _dirs, files in dev.walk(root):
            md5s = {e.name: e.md5 for e in dev.list(cur, md5=True)} if with_md5 else {}
            for f in files:
                if f.name.endswith(".fap"):
                    rel = posixpath.relpath(posixpath.join(cur, f.name), SD_ROOT)
                    out.append(AppInfo(path=rel, name=posixpath.splitext(f.name)[0], size=f.size,
                                       md5=md5s.get(f.name, "")))
    except Exception:  # /ext/apps fehlt  # noqa: BLE001
        return []
    return sorted(out, key=lambda a: (a.category.lower(), a.name.lower()))


def install_app(dev: Device, data: bytes, rel_path: str, extra: Iterable[BundleFile] = (),
                progress: Optional[Callable[[int, int], None]] = None) -> None:
    remote = posixpath.join(SD_ROOT, rel_path)
    dev.makedirs(posixpath.dirname(remote))
    dev.write(remote, data, progress)
    for f in extra:
        dev.upload_if_changed(f.data(), posixpath.join(SD_ROOT, f.path))


def uninstall_app(dev: Device, rel_path: str) -> None:
    dev.delete(posixpath.join(SD_ROOT, rel_path))
