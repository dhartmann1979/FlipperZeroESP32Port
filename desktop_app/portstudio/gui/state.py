"""Gemeinsamer Zustand aller Seiten: Verbindung, Einstellungen, Release-Cache."""

from __future__ import annotations

import logging
from pathlib import Path
from typing import Callable, Optional

from PySide6.QtCore import QObject, QSettings, QTimer, Signal

from ..content import SdBundle
from ..device import ports
from ..device.device import Device
from ..firmware import releases
from .jobs import JobContext, JobRunner

log = logging.getLogger(__name__)

SOURCE_PRESETS = [
    ("Mein Fork (GitHub-Releases)", releases.DEFAULT_REPO),
    ("Upstream Sor3nt (GitHub-Releases)", releases.UPSTREAM_REPO),
    ("Upstream-Updateserver", releases.UPSTREAM_SERVER),
]


class AppState(QObject):
    connected = Signal(object)  # Device
    disconnected = Signal(str)
    connecting = Signal(str)
    release_changed = Signal(object)  # Release | None
    releases_loaded = Signal(list)
    bundle_changed = Signal(object)  # SdBundle | None
    message = Signal(str)
    _lost = Signal(str)

    def __init__(self, jobs: JobRunner):
        super().__init__()
        self.jobs = jobs
        self.settings = QSettings("PortStudio", "PortStudio")
        self.device: Optional[Device] = None
        self.release: Optional[releases.Release] = None
        self.bundle: Optional[SdBundle] = None
        self.hold_connection = False  # z. B. während esptool flasht
        self._connecting = False
        self._lost.connect(self._on_lost)
        self.timer = QTimer(self)
        self.timer.setInterval(2000)
        self.timer.timeout.connect(self._tick)

    # ── Einstellungen ───────────────────────────────────────────────
    def get(self, key: str, default):
        val = self.settings.value(key, default)
        if isinstance(default, bool):
            return val in (True, "true", "1", 1)
        return type(default)(val) if val is not None else default

    def set(self, key: str, value) -> None:
        self.settings.setValue(key, value)

    @property
    def source_spec(self) -> str:
        return self.get("source", releases.DEFAULT_REPO)

    def source(self) -> releases.Source:
        return releases.make_source(self.source_spec)

    @property
    def include_prerelease(self) -> bool:
        return self.get("prerelease", True)

    # ── Verbindung ──────────────────────────────────────────────────
    def start(self) -> None:
        self.timer.start()
        QTimer.singleShot(200, self._tick)

    def _tick(self) -> None:
        if self.device or self._connecting or self.hold_connection or not self.get("autoconnect", True):
            return
        if self.get("manual_port", "") or ports.find_ports():
            self.connect_device(quiet=True)

    def connect_device(self, quiet: bool = False, url: str = "") -> None:
        if self.device or self._connecting:
            return
        self._connecting = True
        self.connecting.emit("Suche Gerät …")
        url = url or self.get("manual_port", "")

        def work(ctx: JobContext):
            if url:
                return Device(ports.open_rpc(url))
            return Device(ports.connect(wait=12, wake=self.get("wake", True), progress=ctx.status))

        def done(dev: Device):
            self._connecting = False
            self.device = dev
            dev.rpc.on_closed = lambda exc: self._lost.emit(str(exc or "Verbindung beendet"))
            try:
                info = dev.device_info()
            except Exception as exc:  # noqa: BLE001
                log.warning("Geräteinfo: %s", exc)
                info = {}
            log.info("Verbunden: %s", info.get("firmware_esp32_version", "?"))
            self.connected.emit(dev)

        def fail(exc: Exception):
            self._connecting = False
            self.disconnected.emit(str(exc))
            if not quiet:
                self.message.emit(str(exc))

        self.jobs.run("Verbinden", lambda ctx: _prefetch(work(ctx)), done, fail, quiet=quiet)

    def disconnect_device(self, reason: str = "Getrennt") -> None:
        dev, self.device = self.device, None
        if dev:
            dev.rpc.on_closed = None
            try:
                dev.close()
            except Exception:  # noqa: BLE001
                pass
        self.disconnected.emit(reason)

    def _on_lost(self, reason: str) -> None:
        if self.device:
            self.device = None
            self.disconnected.emit(reason)

    def require_device(self) -> Optional[Device]:
        if not self.device:
            self.message.emit("Kein Gerät verbunden.")
        return self.device

    def device_job(self, title: str, fn: Callable[[Device, JobContext], object],
                   on_done: Optional[Callable] = None, on_error: Optional[Callable] = None) -> None:
        dev = self.require_device()
        if not dev:
            return
        self.jobs.run(title, lambda ctx: fn(dev, ctx), on_done,
                      on_error or (lambda exc: self.message.emit(f"{title}: {exc}")))

    # ── Releases / SD-Inhalt ────────────────────────────────────────
    def load_release(self, on_done: Optional[Callable] = None) -> None:
        def work(ctx: JobContext):
            ctx.status(f"Lade Releases von {self.source_spec} …")
            src = self.source()
            return src, src.releases()

        def done(res):
            src, rels = res
            rel = next((r for r in rels if self.include_prerelease or not r.prerelease), None)
            self.release = rel
            self._source_obj = src
            self.release_changed.emit(rel)
            self.releases_loaded.emit(rels)
            if on_done:
                on_done(rels)

        def fail(exc):
            self.release = None
            self.release_changed.emit(None)
            self.message.emit(f"Releases: {exc}")

        self.jobs.run("Releases laden", work, done, fail, network=True)

    def fetch_asset(self, name: str, ctx: JobContext, release: Optional[releases.Release] = None) -> bytes:
        rel = release or self.release
        if not rel:
            raise RuntimeError("Kein Release geladen")
        src = getattr(self, "_source_obj", None) or self.source()
        return src.fetch(rel, name, lambda c, t: ctx.progress(c, t, f"Download {name}"))

    def load_bundle(self, spec: str = "", on_done: Optional[Callable] = None) -> None:
        """SD-Inhalt laden: aus dem Release (spec leer), einer .zip oder einem Ordner."""
        def work(ctx: JobContext):
            if spec:
                p = Path(spec)
                return SdBundle.from_dir(p) if p.is_dir() else SdBundle.from_zip(p.read_bytes(), p.name)
            if not self.release:
                raise RuntimeError("Kein Release geladen – Quelle unter Einstellungen prüfen")
            if not self.release.has(releases.SDCARD):
                raise RuntimeError(f"Release {self.release.version} enthält keine sdcard.zip")
            data = self.fetch_asset(releases.SDCARD, ctx)
            return SdBundle.from_zip(data, f"sdcard.zip ({self.release.version})")

        def done(bundle: SdBundle):
            self.bundle = bundle
            self.bundle_changed.emit(bundle)
            if on_done:
                on_done(bundle)

        self.jobs.run("SD-Inhalt laden", work, done, lambda e: self.message.emit(f"SD-Inhalt: {e}"),
                      network=True)


def _prefetch(dev: Device) -> Device:
    dev.device_info()
    return dev
