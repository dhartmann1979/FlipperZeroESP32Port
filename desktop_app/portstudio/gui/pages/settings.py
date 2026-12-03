"""Einstellungen: Release-Quelle, Verbindung, Verhalten."""

from __future__ import annotations

from PySide6.QtWidgets import QCheckBox, QComboBox, QFileDialog, QLineEdit, QPushButton, QVBoxLayout, QWidget

from ... import APP_NAME, __version__
from ...device import ports
from ..state import SOURCE_PRESETS
from ..widgets import card, hrow, muted, page_header


class SettingsPage(QWidget):
    def __init__(self, state):
        super().__init__()
        self.state = state
        root = QVBoxLayout(self)
        root.setContentsMargins(24, 20, 24, 20)
        root.setSpacing(12)
        root.addWidget(page_header("Einstellungen"))

        c, lay = card("Release-Quelle")
        lay.addWidget(muted("Woher Firmware, sdcard.zip und der App-Katalog kommen: GitHub-Repo (owner/repo), "
                            "eine URL mit version.txt + Images, oder ein lokaler Ordner."))
        self.preset = QComboBox()
        for label, spec in SOURCE_PRESETS:
            self.preset.addItem(label, spec)
        self.preset.addItem("Eigene …", "")
        self.spec = QLineEdit(state.source_spec)
        self.preset.currentIndexChanged.connect(self._preset)
        browse = QPushButton("Ordner …")
        browse.clicked.connect(self._browse)
        apply_ = QPushButton("Übernehmen")
        apply_.setObjectName("primary")
        apply_.clicked.connect(self._apply)
        idx = next((i for i, (_, s) in enumerate(SOURCE_PRESETS) if s == state.source_spec), len(SOURCE_PRESETS))
        self.preset.setCurrentIndex(idx)
        self.pre = QCheckBox("Vorab-Releases (Nightly) anbieten")
        self.pre.setChecked(state.include_prerelease)
        lay.addWidget(self.preset)
        lay.addWidget(hrow(self.spec, browse, apply_))
        lay.addWidget(self.pre)
        lay.addWidget(muted("Privates Repo? Umgebungsvariable PORTSTUDIO_GITHUB_TOKEN mit einem Lese-Token setzen."))
        root.addWidget(c)

        c, lay = card("Verbindung")
        self.auto = QCheckBox("Automatisch verbinden, sobald das Gerät eingesteckt ist")
        self.auto.setChecked(state.get("autoconnect", True))
        self.auto.toggled.connect(lambda v: state.set("autoconnect", v))
        self.wake = QCheckBox("Gerät automatisch in den RPC-Modus schalten (sendet „qflipper“ an die Konsole)")
        self.wake.setChecked(state.get("wake", True))
        self.wake.toggled.connect(lambda v: state.set("wake", v))
        self.stream = QCheckBox("Live-Bild nach dem Verbinden starten")
        self.stream.setChecked(state.get("autostream", True))
        self.stream.toggled.connect(lambda v: state.set("autostream", v))
        self.manual = QLineEdit(state.get("manual_port", ""))
        self.manual.setPlaceholderText("Fester Port oder socket://127.0.0.1:7777 (Emulator) – leer = automatisch")
        self.manual.editingFinished.connect(lambda: state.set("manual_port", self.manual.text().strip()))
        scan = QPushButton("Ports anzeigen")
        scan.clicked.connect(self._scan)
        self.ports = muted("")
        for w in (self.auto, self.wake, self.stream):
            lay.addWidget(w)
        lay.addWidget(hrow(self.manual, scan))
        lay.addWidget(self.ports)
        root.addWidget(c)

        c, lay = card("Katalog")
        self.autocat = QCheckBox("App-Katalog (sdcard.zip) beim Start automatisch laden")
        self.autocat.setChecked(state.get("autoload_catalog", True))
        self.autocat.toggled.connect(lambda v: state.set("autoload_catalog", v))
        lay.addWidget(self.autocat)
        root.addWidget(c)

        root.addWidget(muted(f"{APP_NAME} {__version__} · GPLv3 · nutzt das Flipper-Protobuf-RPC der Firmware"))
        root.addStretch(1)

    def _preset(self, i):
        spec = self.preset.itemData(i)
        if spec:
            self.spec.setText(spec)

    def _browse(self):
        d = QFileDialog.getExistingDirectory(self, "Ordner mit Firmware-Dateien")
        if d:
            self.spec.setText(d)
            self.preset.setCurrentIndex(self.preset.count() - 1)

    def _apply(self):
        self.state.set("source", self.spec.text().strip())
        self.state.set("prerelease", self.pre.isChecked())
        self.state.message.emit(f"Quelle: {self.spec.text().strip()}")
        self.state.load_release()

    def _scan(self):
        found = ports.find_ports()
        self.ports.setText("\n".join(f"{p.label} – {p.description}" for p in found) or "Kein Gerät gefunden.")
