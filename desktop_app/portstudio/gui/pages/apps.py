"""App-Verwaltung: FAP-Katalog aus dem Release, installierte Apps, eigene FAPs."""

from __future__ import annotations

import posixpath
from pathlib import Path
from typing import Optional

from PySide6.QtCore import QSize, Qt
from PySide6.QtGui import QColor, QIcon
from PySide6.QtWidgets import (QAbstractItemView, QComboBox, QFileDialog, QHeaderView, QInputDialog, QLineEdit,
                               QMessageBox, QPushButton, QTableWidget, QTableWidgetItem, QVBoxLayout, QWidget)

from ...content import AppInfo, install_app, installed_apps, uninstall_app
from .. import theme
from ..widgets import hrow, icon_pixmap, muted, page_header
from .files import human

ST_NEW, ST_OK, ST_UPDATE, ST_LOCAL = "nicht installiert", "installiert", "Update verfügbar", "nur auf Gerät"
COLORS = {ST_NEW: theme.MUTED, ST_OK: theme.OK, ST_UPDATE: theme.WARN, ST_LOCAL: theme.AMBER_DIM}


class AppsPage(QWidget):
    def __init__(self, state):
        super().__init__()
        self.state = state
        self.catalog: dict[str, AppInfo] = {}
        self.installed: dict[str, AppInfo] = {}
        self.rows: list[tuple[str, Optional[AppInfo], Optional[AppInfo], str]] = []

        root = QVBoxLayout(self)
        root.setContentsMargins(24, 20, 24, 20)
        root.setSpacing(12)
        root.addWidget(page_header("Apps", "FAP-Apps aus dem Release installieren, aktualisieren oder entfernen – "
                                           "oder eigene .fap-Dateien aufspielen."))

        self.search = QLineEdit()
        self.search.setPlaceholderText("Suchen …")
        self.search.textChanged.connect(self._render)
        self.cat = QComboBox()
        self.cat.currentIndexChanged.connect(self._render)
        self.only = QComboBox()
        self.only.addItems(["Alle", "Installiert", "Updates", "Nicht installiert"])
        self.only.currentIndexChanged.connect(self._render)
        b_cat = QPushButton("Katalog laden")
        b_cat.setToolTip("sdcard.zip des eingestellten Releases laden")
        b_cat.clicked.connect(lambda: self.state.load_bundle())
        b_cat_file = QPushButton("Katalog aus Datei …")
        b_cat_file.setToolTip("Lokale sdcard.zip oder sdcard-Ordner (z. B. aus deinem Build)")
        b_cat_file.clicked.connect(self._catalog_from_file)
        root.addWidget(hrow(self.search, self.cat, self.only, b_cat, b_cat_file))

        self.table = QTableWidget(0, 4)
        self.table.setHorizontalHeaderLabels(["App", "Kategorie", "Größe", "Status"])
        self.table.verticalHeader().setVisible(False)
        self.table.verticalHeader().setDefaultSectionSize(40)
        self.table.setIconSize(QSize(28, 28))
        self.table.setShowGrid(False)
        self.table.setAlternatingRowColors(True)
        self.table.setEditTriggers(QAbstractItemView.EditTrigger.NoEditTriggers)
        self.table.setSelectionBehavior(QAbstractItemView.SelectionBehavior.SelectRows)
        h = self.table.horizontalHeader()
        h.setSectionResizeMode(0, QHeaderView.ResizeMode.Stretch)
        for i in (1, 2, 3):
            h.setSectionResizeMode(i, QHeaderView.ResizeMode.ResizeToContents)
        self.table.itemDoubleClicked.connect(lambda _it: self.start())
        root.addWidget(self.table, 1)

        self.b_install = QPushButton("Installieren / Aktualisieren")
        self.b_install.setObjectName("primary")
        self.b_install.clicked.connect(self.install_selected)
        self.b_all = QPushButton("Alle Updates")
        self.b_all.clicked.connect(self.update_all)
        self.b_start = QPushButton("Auf Gerät starten")
        self.b_start.clicked.connect(self.start)
        self.b_fap = QPushButton("FAP-Datei installieren …")
        self.b_fap.clicked.connect(self.install_file)
        self.b_remove = QPushButton("Entfernen")
        self.b_remove.setObjectName("danger")
        self.b_remove.clicked.connect(self.remove)
        root.addWidget(hrow(self.b_install, self.b_all, self.b_start, self.b_fap, None, self.b_remove))
        self.info = muted("Katalog: noch nicht geladen")
        root.addWidget(self.info)

        state.bundle_changed.connect(self._bundle)
        state.connected.connect(lambda _d: self.refresh_installed())
        state.disconnected.connect(lambda _r: (self.installed.clear(), self._merge()))
        state.release_changed.connect(self._release)

    # ── Daten ──
    def _release(self, rel):
        if rel and not self.catalog and rel.has("sdcard.zip") and self.state.get("autoload_catalog", True):
            self.state.load_bundle()

    def _catalog_from_file(self):
        path, _ = QFileDialog.getOpenFileName(self, "sdcard.zip wählen", "", "ZIP (*.zip);;Alle Dateien (*)")
        if not path:
            path = QFileDialog.getExistingDirectory(self, "… oder sdcard-Ordner wählen")
        if path:
            self.state.load_bundle(path)

    def _bundle(self, bundle):
        def work(ctx):
            ctx.status("Lese App-Infos …")
            return bundle.apps()

        def done(apps):
            self.catalog = {a.path: a for a in apps}
            self.info.setText(f"Katalog: {len(apps)} Apps aus {bundle.label}")
            self._merge()
        self.state.jobs.run("App-Katalog", work, done, network=True)

    def refresh_installed(self):
        def done(apps):
            self.installed = {a.path: a for a in apps}
            self._merge()
        self.state.device_job("Installierte Apps", lambda dev, ctx: installed_apps(dev, with_md5=True), done)

    def _merge(self):
        rows = []
        for path in sorted(set(self.catalog) | set(self.installed), key=str.lower):
            cat, inst = self.catalog.get(path), self.installed.get(path)
            if cat and not inst:
                st = ST_NEW
            elif inst and not cat:
                st = ST_LOCAL
            elif inst.md5 and cat.md5:
                st = ST_OK if inst.md5 == cat.md5 else ST_UPDATE
            else:
                st = ST_OK if inst.size == cat.size else ST_UPDATE
            rows.append((path, cat, inst, st))
        self.rows = rows
        cats = sorted({(c or i).category for _, c, i, _ in rows})
        cur = self.cat.currentText()
        self.cat.blockSignals(True)
        self.cat.clear()
        self.cat.addItems(["Alle Kategorien"] + cats)
        if cur in cats:
            self.cat.setCurrentText(cur)
        self.cat.blockSignals(False)
        self._render()

    def _render(self):
        q = self.search.text().lower().strip()
        cat = self.cat.currentText()
        only = self.only.currentIndex()
        self.table.setRowCount(0)
        updates = 0
        for path, c, i, st in self.rows:
            a = c or i
            updates += st == ST_UPDATE
            if q and q not in a.name.lower() and q not in path.lower():
                continue
            if cat and cat != "Alle Kategorien" and a.category != cat:
                continue
            if (only == 1 and st not in (ST_OK, ST_UPDATE, ST_LOCAL)) or (only == 2 and st != ST_UPDATE) or \
                    (only == 3 and st != ST_NEW):
                continue
            r = self.table.rowCount()
            self.table.insertRow(r)
            name = QTableWidgetItem(QIcon(icon_pixmap(a.icon, 28)), f"  {a.name}")
            name.setData(Qt.ItemDataRole.UserRole, path)
            name.setToolTip(f"/ext/{path}" + (f"\nVersion {a.app_version}, API {a.api}" if a.api else ""))
            self.table.setItem(r, 0, name)
            self.table.setItem(r, 1, QTableWidgetItem(a.category))
            size = QTableWidgetItem(human(a.size))
            size.setTextAlignment(Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)
            self.table.setItem(r, 2, size)
            s = QTableWidgetItem(st)
            s.setForeground(QColor(COLORS[st]))
            self.table.setItem(r, 3, s)
        self.b_all.setText(f"Alle Updates ({updates})" if updates else "Alle Updates")
        self.b_all.setEnabled(bool(updates))

    def _selected_rows(self):
        paths = {self.table.item(i.row(), 0).data(Qt.ItemDataRole.UserRole) for i in self.table.selectedIndexes()}
        return [r for r in self.rows if r[0] in paths]

    # ── Aktionen ──
    def _install(self, rows, title):
        bundle = self.state.bundle
        todo = [(path, c) for path, c, _i, _st in rows if c is not None]
        if not todo:
            self.state.message.emit("Nichts zu installieren (nur Apps aus dem Katalog).")
            return

        def work(dev, ctx):
            for n, (path, c) in enumerate(todo, 1):
                ctx.status(f"[{n}/{len(todo)}] {c.name}")
                data = bundle.files[path].data()
                install_app(dev, data, path, bundle.assets_for(c.appid),
                            lambda cur, tot, nm=c.name: ctx.progress(cur, tot, f"Installiere {nm}"))
            return len(todo)
        self.state.device_job(title, work, lambda n: (self.state.message.emit(f"{n} App(s) installiert."),
                                                      self.refresh_installed()))

    def install_selected(self):
        self._install(self._selected_rows(), "Apps installieren")

    def update_all(self):
        self._install([r for r in self.rows if r[3] == ST_UPDATE], "Apps aktualisieren")

    def install_file(self):
        files, _ = QFileDialog.getOpenFileNames(self, "FAP-Dateien wählen", "", "Flipper-Apps (*.fap)")
        if not files:
            return
        cats = sorted({(c or i).category for _, c, i, _ in self.rows} | {"Games", "GPIO", "Infrared", "Misc",
                                                                        "NFC", "SubGhz", "Tools", "USB"})
        cat, ok = QInputDialog.getItem(self, "Kategorie", "In welchen Ordner unter /ext/apps?", cats,
                                       cats.index("Misc"), True)
        if not ok:
            return
        items = []
        for f in files:
            data = Path(f).read_bytes()
            info = AppInfo.from_bytes(data, f"apps/{cat}/{Path(f).name}")
            items.append((info, data))

        def work(dev, ctx):
            for info, data in items:
                install_app(dev, data, info.path, progress=lambda c, t, n=info.name: ctx.progress(c, t, n))
        self.state.device_job("FAP installieren", work, lambda _: self.refresh_installed())

    def remove(self):
        rows = [r for r in self._selected_rows() if r[2] is not None]
        if not rows:
            return
        names = ", ".join((c or i).name for _, c, i, _ in rows)
        if QMessageBox.question(self, "Entfernen", f"Vom Gerät löschen?\n{names}") != QMessageBox.StandardButton.Yes:
            return

        def work(dev, ctx):
            for path, *_ in rows:
                uninstall_app(dev, path)
        self.state.device_job("Apps entfernen", work, lambda _: self.refresh_installed())

    def start(self):
        rows = [r for r in self._selected_rows() if r[2] is not None]
        if not rows:
            self.state.message.emit("App ist nicht installiert.")
            return
        remote = posixpath.join("/ext", rows[0][0])
        self.state.device_job("App starten", lambda dev, ctx: dev.app_start(remote))
