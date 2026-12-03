"""Hauptfenster: Seitenleiste, Seiten, Fortschritt und Protokoll."""

from __future__ import annotations

import logging

from PySide6.QtCore import Qt, QTimer, Signal, QObject
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import (QButtonGroup, QFrame, QHBoxLayout, QLabel, QMainWindow, QPlainTextEdit,
                               QProgressBar, QPushButton, QSplitter, QStackedWidget, QStatusBar, QVBoxLayout,
                               QWidget)

from .. import APP_NAME, __version__
from . import theme
from .jobs import JobRunner
from .pages.apps import AppsPage
from .pages.device import DevicePage
from .pages.files import FilesPage
from .pages.firmware import FirmwarePage
from .pages.sdcard import SdPage
from .pages.settings import SettingsPage
from .state import AppState
from .widgets import Pill, app_icon


class _LogBridge(QObject, logging.Handler):
    line = Signal(str)

    def __init__(self):
        QObject.__init__(self)
        logging.Handler.__init__(self, logging.INFO)
        self.setFormatter(logging.Formatter("%(asctime)s  %(message)s", "%H:%M:%S"))

    def emit(self, record):  # noqa: A003 – logging-API
        try:
            self.line.emit(self.format(record))
        except RuntimeError:
            pass


class MainWindow(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle(APP_NAME)
        self.setWindowIcon(QIcon(app_icon()))
        self.resize(1180, 780)
        self.setMinimumSize(980, 640)

        self.jobs = JobRunner(self)
        self.state = AppState(self.jobs)

        central = QWidget()
        central.setObjectName("root")
        self.setCentralWidget(central)
        outer = QHBoxLayout(central)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        # ── Seitenleiste ──
        side = QFrame()
        side.setObjectName("sidebar")
        side.setFixedWidth(210)
        sl = QVBoxLayout(side)
        sl.setContentsMargins(14, 18, 14, 14)
        sl.setSpacing(4)
        logo = QLabel()
        logo.setPixmap(app_icon().scaled(56, 56, Qt.AspectRatioMode.KeepAspectRatio,
                                         Qt.TransformationMode.SmoothTransformation))
        sl.addWidget(logo)
        brand = QLabel("ESP32 PORT\nSTUDIO")
        brand.setObjectName("brand")
        sl.addWidget(brand)
        sub = QLabel(f"v{__version__} · Flipper-Zero-ESP32-Port")
        sub.setObjectName("brandSub")
        sl.addWidget(sub)
        sl.addSpacing(18)

        nav = QWidget()
        nav.setObjectName("nav")
        nl = QVBoxLayout(nav)
        nl.setContentsMargins(0, 0, 0, 0)
        nl.setSpacing(2)
        sl.addWidget(nav)
        sl.addStretch(1)
        self.conn_pill = Pill("getrennt", theme.MUTED)
        sl.addWidget(self.conn_pill)
        self.log_btn = QPushButton("Protokoll")
        self.log_btn.setCheckable(True)
        sl.addWidget(self.log_btn)
        outer.addWidget(side)

        # ── Seiten + Protokoll ──
        self.stack = QStackedWidget()
        self.log = QPlainTextEdit()
        self.log.setReadOnly(True)
        self.log.setMaximumBlockCount(3000)
        self.log.hide()
        split = QSplitter(Qt.Orientation.Vertical)
        split.addWidget(self.stack)
        split.addWidget(self.log)
        split.setStretchFactor(0, 4)
        split.setStretchFactor(1, 1)
        outer.addWidget(split, 1)
        self.log_btn.toggled.connect(self.log.setVisible)

        self.pages = [
            ("▣  Gerät", DevicePage(self.state)),
            ("▤  Dateien", FilesPage(self.state)),
            ("◆  Apps", AppsPage(self.state)),
            ("▥  SD-Karte", SdPage(self.state)),
            ("⇪  Firmware", FirmwarePage(self.state)),
            ("⚙  Einstellungen", SettingsPage(self.state)),
        ]
        group = QButtonGroup(self)
        group.setExclusive(True)
        for i, (label, page) in enumerate(self.pages):
            self.stack.addWidget(page)
            b = QPushButton(label)
            b.setCheckable(True)
            b.clicked.connect(lambda _=False, i=i: self.stack.setCurrentIndex(i))
            group.addButton(b)
            nl.addWidget(b)
            if i == 0:
                b.setChecked(True)

        # ── Statusleiste ──
        sb = QStatusBar()
        self.setStatusBar(sb)
        self.status_text = QLabel("Bereit")
        self.progress = QProgressBar()
        self.progress.setFixedWidth(260)
        self.progress.hide()
        self.cancel_btn = QPushButton("Abbrechen")
        self.cancel_btn.hide()
        self.cancel_btn.clicked.connect(self._cancel)
        sb.addWidget(self.status_text, 1)
        sb.addPermanentWidget(self.progress)
        sb.addPermanentWidget(self.cancel_btn)

        self.jobs.started.connect(self._job_started)
        self.jobs.progress.connect(self._job_progress)
        self.jobs.status.connect(self.status_text.setText)
        self.jobs.finished.connect(self._job_finished)
        self.state.message.connect(self._message)
        self.state.connected.connect(lambda d: self.conn_pill.set_state(f"● {d.firmware_version or 'verbunden'}",
                                                                        theme.OK))
        self.state.disconnected.connect(lambda r: self.conn_pill.set_state("○ getrennt", theme.MUTED))
        self.state.connecting.connect(lambda s: self.conn_pill.set_state("◌ suche …", theme.WARN))

        bridge = _LogBridge()
        bridge.line.connect(self.log.appendPlainText)
        logging.getLogger().addHandler(bridge)
        self._log_bridge = bridge

        self.state.start()
        QTimer.singleShot(400, self.state.load_release)

    def _message(self, text: str):
        self.status_text.setText(text)
        logging.getLogger("portstudio").info(text)

    def _job_started(self, title: str):
        self.status_text.setText(f"{title} …")
        self.progress.setRange(0, 0)
        self.progress.show()
        self.cancel_btn.show()

    def _job_progress(self, cur: int, total: int, text: str):
        if total > 0:
            self.progress.setRange(0, 1000)
            self.progress.setValue(min(1000, int(cur * 1000 / total)))
        if text:
            self.status_text.setText(text)

    def _job_finished(self, title: str, ok: bool):
        if self.jobs.busy <= 0:
            self.progress.hide()
            self.cancel_btn.hide()
            if ok:
                self.status_text.setText(f"{title}: fertig")

    def _cancel(self):
        if self.jobs.current:
            self.jobs.current.cancel()
            self.status_text.setText("Wird nach der aktuellen Datei abgebrochen …")

    def closeEvent(self, e):  # noqa: N802
        self.state.timer.stop()
        try:
            self.state.disconnect_device("Beendet")
        finally:
            self.jobs.shutdown()
        super().closeEvent(e)
