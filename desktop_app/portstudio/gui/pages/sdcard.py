"""SD-Karte einrichten/abgleichen (sdcard.zip) und sichern."""

from __future__ import annotations

from pathlib import Path

from PySide6.QtWidgets import QCheckBox, QFileDialog, QListWidget, QPushButton, QVBoxLayout, QWidget

from ...content import apply_sync, plan_sync
from ..widgets import card, hrow, muted, page_header
from .files import human


class SdPage(QWidget):
    def __init__(self, state):
        super().__init__()
        self.state = state
        self.plan = []

        root = QVBoxLayout(self)
        root.setContentsMargins(24, 20, 24, 20)
        root.setSpacing(12)
        root.addWidget(page_header(
            "SD-Karte", "Spielt den Inhalt von sdcard.zip auf die Karte – nur neue und geänderte Dateien. "
                        "Ersetzt das manuelle Entpacken mit Kartenleser. Eigene Dateien bleiben erhalten."))

        c, lay = card("Quelle")
        self.src = muted("Noch nicht geladen")
        b_rel = QPushButton("Aus Release laden")
        b_rel.clicked.connect(lambda: self.state.load_bundle())
        b_zip = QPushButton("sdcard.zip wählen …")
        b_zip.clicked.connect(self._pick_zip)
        b_dir = QPushButton("Ordner wählen …")
        b_dir.clicked.connect(self._pick_dir)
        lay.addWidget(self.src)
        lay.addWidget(hrow(b_rel, b_zip, b_dir, None))
        root.addWidget(c)

        c, lay = card("Abgleich")
        self.md5 = QCheckBox("Gleich große Dateien zusätzlich per MD5 vergleichen (gründlicher, langsamer)")
        self.b_check = QPushButton("Prüfen")
        self.b_check.clicked.connect(self.check)
        self.b_apply = QPushButton("Übertragen")
        self.b_apply.setObjectName("primary")
        self.b_apply.setEnabled(False)
        self.b_apply.clicked.connect(self.apply)
        lay.addWidget(self.md5)
        lay.addWidget(hrow(self.b_check, self.b_apply, None))
        self.summary = muted("")
        lay.addWidget(self.summary)
        self.list = QListWidget()
        lay.addWidget(self.list, 1)
        root.addWidget(c, 1)

        c, lay = card("Sicherung")
        lay.addWidget(muted("Lädt die komplette SD-Karte (oder einen Ordner davon) in einen Ordner auf dem PC."))
        b_backup = QPushButton("SD-Karte sichern …")
        b_backup.clicked.connect(self.backup)
        lay.addWidget(hrow(b_backup, None))
        root.addWidget(c)

        state.bundle_changed.connect(self._bundle)

    def _pick_zip(self):
        p, _ = QFileDialog.getOpenFileName(self, "sdcard.zip wählen", "", "ZIP (*.zip)")
        if p:
            self.state.load_bundle(p)

    def _pick_dir(self):
        p = QFileDialog.getExistingDirectory(self, "sdcard-Ordner wählen")
        if p:
            self.state.load_bundle(p)

    def _bundle(self, b):
        self.src.setText(f"{b.label}: {len(b.files)} Dateien, {human(b.total_size)}")
        self.plan = []
        self.list.clear()
        self.b_apply.setEnabled(False)
        self.summary.setText("")

    def check(self):
        bundle = self.state.bundle
        if not bundle:
            self.state.message.emit("Zuerst eine Quelle laden.")
            return
        verify = self.md5.isChecked()

        def done(plan):
            self.plan = plan
            self.list.clear()
            for i in plan[:2000]:
                self.list.addItem(f"[{i.reason}]  {i.path}  ({human(i.size)})")
            size = sum(i.size for i in plan)
            self.summary.setText(f"{len(plan)} Dateien ({human(size)}) zu übertragen." if plan
                                 else "Alles aktuell – nichts zu tun.")
            self.b_apply.setEnabled(bool(plan))
        self.state.device_job("SD prüfen", lambda dev, ctx: plan_sync(dev, bundle, verify, ctx.status), done)

    def apply(self):
        bundle, plan = self.state.bundle, self.plan
        self.b_apply.setEnabled(False)

        def work(dev, ctx):
            return apply_sync(dev, bundle, plan, lambda c, t, p: ctx.progress(c, t, p), lambda: ctx.cancelled)

        def done(n):
            self.summary.setText(f"{n} Dateien übertragen. Gerät einmal neu starten, damit alles geladen wird.")
            self.plan = []
            self.list.clear()
        self.state.device_job("SD übertragen", work, done)

    def backup(self):
        folder = QFileDialog.getExistingDirectory(self, "Zielordner für die Sicherung")
        if not folder:
            return
        target = Path(folder) / "sd-backup"
        self.state.device_job("SD sichern", lambda dev, ctx: dev.download_tree("/ext", target, ctx.status),
                              lambda n: self.state.message.emit(f"{n} Dateien nach {target} gesichert."))
