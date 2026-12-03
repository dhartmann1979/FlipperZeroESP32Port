"""Bezugsquellen für Firmware und SD-Karten-Inhalt.

* ``GitHubSource``  – GitHub-Releases eines Repos (Standard: dein Fork).
  Erwartete Assets (erzeugt von .github/workflows/release.yml):
  ``furi_esp32.bin``, ``bootloader.bin``, ``partition-table.bin``,
  ``sdcard.zip``, optional ``release.json`` / ``version.txt``.
* ``DirectorySource`` – ein Ordner oder eine URL mit denselben Dateinamen,
  z. B. der Upstream-Server ``https://sor3nt.github.io/release/t-embed/latest``
  oder ein lokaler Build-Ordner (``build_t_embed/`` bzw. ein entpacktes Release).
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Optional

from .. import __version__

log = logging.getLogger(__name__)

DEFAULT_REPO = "dhartmann1979/FlipperZeroESP32Port"
UPSTREAM_REPO = "Sor3nt/Flipper-Zero-ESP32-Port"
UPSTREAM_SERVER = "https://sor3nt.github.io/release/t-embed/latest"

FIRMWARE = "furi_esp32.bin"
BOOTLOADER = "bootloader.bin"
PARTITIONS = "partition-table.bin"
SDCARD = "sdcard.zip"

Progress = Optional[Callable[[int, int], None]]


class SourceError(RuntimeError):
    pass


def cache_dir() -> Path:
    base = os.environ.get("XDG_CACHE_HOME") or (
        os.environ.get("LOCALAPPDATA") if os.name == "nt" else str(Path.home() / ".cache"))
    d = Path(base or Path.home()) / "portstudio"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _request(url: str, accept: str = "*/*") -> urllib.request.Request:
    headers = {"User-Agent": f"portstudio/{__version__}", "Accept": accept}
    token = os.environ.get("PORTSTUDIO_GITHUB_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token and ("api.github.com" in url or "github.com" in url):
        headers["Authorization"] = f"Bearer {token}"
    return urllib.request.Request(url, headers=headers)


def http_get(url: str, progress: Progress = None, accept: str = "*/*") -> bytes:
    try:
        with urllib.request.urlopen(_request(url, accept), timeout=30) as resp:
            total = int(resp.headers.get("Content-Length") or 0)
            data = bytearray()
            while True:
                chunk = resp.read(65536)
                if not chunk:
                    break
                data += chunk
                if progress:
                    progress(len(data), total)
            return bytes(data)
    except urllib.error.HTTPError as exc:
        raise SourceError(f"{url}: HTTP {exc.code}") from exc
    except urllib.error.URLError as exc:
        raise SourceError(f"{url}: {exc.reason}") from exc


@dataclass
class Release:
    version: str
    name: str = ""
    notes: str = ""
    date: str = ""
    prerelease: bool = False
    assets: dict[str, str] = field(default_factory=dict)  # Dateiname → URL/Pfad
    sha256: dict[str, str] = field(default_factory=dict)

    def has(self, name: str) -> bool:
        return name in self.assets

    @property
    def can_full_flash(self) -> bool:
        return all(self.has(n) for n in (FIRMWARE, BOOTLOADER, PARTITIONS))


class Source:
    label = ""

    def releases(self) -> list[Release]:
        raise NotImplementedError

    def latest(self, include_prerelease: bool = False) -> Release:
        for r in self.releases():
            if include_prerelease or not r.prerelease:
                return r
        raise SourceError(f"{self.label}: kein Release gefunden")

    def fetch(self, release: Release, name: str, progress: Progress = None) -> bytes:
        if name not in release.assets:
            raise SourceError(f"Release {release.version} enthält keine Datei {name}")
        loc = release.assets[name]
        expected = release.sha256.get(name)
        cached = cache_dir() / f"{expected}-{name}" if expected else None
        if cached and cached.exists():
            return cached.read_bytes()
        data = Path(loc).read_bytes() if not loc.startswith(("http://", "https://")) else http_get(loc, progress)
        if expected and hashlib.sha256(data).hexdigest() != expected:
            raise SourceError(f"{name}: Prüfsumme stimmt nicht – Download beschädigt?")
        if cached:
            cached.write_bytes(data)
        return data


class GitHubSource(Source):
    def __init__(self, repo: str = DEFAULT_REPO):
        self.repo = repo.strip().strip("/")
        self.label = f"GitHub {self.repo}"

    def releases(self) -> list[Release]:
        raw = http_get(f"https://api.github.com/repos/{self.repo}/releases?per_page=20",
                       accept="application/vnd.github+json")
        out = []
        for r in json.loads(raw):
            if r.get("draft"):
                continue
            assets = {a["name"]: a["browser_download_url"] for a in r.get("assets", [])}
            shas = {a["name"]: a["digest"].split(":", 1)[1]
                    for a in r.get("assets", []) if str(a.get("digest") or "").startswith("sha256:")}
            out.append(Release(
                version=(r.get("tag_name") or "").lstrip("v"),
                name=r.get("name") or r.get("tag_name") or "",
                notes=r.get("body") or "",
                date=(r.get("published_at") or "")[:10],
                prerelease=bool(r.get("prerelease")),
                assets=assets,
                sha256=shas,
            ))
        if not out:
            raise SourceError(f"{self.label}: noch keine Releases veröffentlicht")
        return out


class DirectorySource(Source):
    """Ordner oder HTTP-Verzeichnis mit version.txt + Images."""

    NAMES = (FIRMWARE, BOOTLOADER, PARTITIONS, SDCARD, "version.txt", "files.txt", "flash_args.txt")

    def __init__(self, location: str):
        self.location = location.rstrip("/")
        self.remote = self.location.startswith(("http://", "https://"))
        self.label = self.location

    def _path(self, name: str) -> str:
        if self.remote:
            return f"{self.location}/{name}"
        base = Path(self.location)
        # ESP-IDF-Build-Ordner: bootloader/ und partition_table/ sind Unterordner
        for cand in (base / name, base / "bootloader" / name, base / "partition_table" / name):
            if cand.exists():
                return str(cand)
        return str(base / name)

    def releases(self) -> list[Release]:
        assets = {}
        if self.remote:
            # Ein HTTP-Verzeichnis lässt sich nicht auflisten → bekannte Namen annehmen.
            version = http_get(self._path("version.txt")).decode().strip()
            assets = {n: self._path(n) for n in self.NAMES}
        else:
            for n in self.NAMES:
                if Path(self._path(n)).exists():
                    assets[n] = self._path(n)
            if not assets:
                raise SourceError(f"{self.location}: keine Firmware-Dateien gefunden")
            vfile = assets.get("version.txt")
            version = Path(vfile).read_text().strip() if vfile else ""
            if not version and FIRMWARE in assets:
                from .image import parse_app_image
                try:
                    version = parse_app_image(Path(assets[FIRMWARE]).read_bytes()).version
                except ValueError:
                    version = "?"
        return [Release(version=version, name=self.location, assets=assets)]


def make_source(spec: str) -> Source:
    """``owner/repo`` → GitHub, URL oder Pfad → Verzeichnis."""
    spec = spec.strip()
    if spec.startswith(("http://", "https://", "/", ".", "~")) or os.path.isdir(spec) or "\\" in spec \
            or (len(spec) > 1 and spec[1] == ":"):
        spec = os.path.expanduser(spec)
        return DirectorySource(spec)
    if spec.count("/") == 1:
        return GitHubSource(spec)
    raise SourceError(f"Unbekannte Quelle: {spec}")


def version_tuple(v: str) -> tuple:
    parts = []
    for p in v.lstrip("v").replace("-", ".").split("."):
        parts.append((0, int(p)) if p.isdigit() else (1, p))
    return tuple(parts)


def is_newer(candidate: str, installed: str) -> bool:
    if not installed:
        return True
    try:
        return version_tuple(candidate) > version_tuple(installed)
    except Exception:  # noqa: BLE001
        return candidate != installed
