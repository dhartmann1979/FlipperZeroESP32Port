"""Dateimanager für SD-Karte (/ext) und internen Speicher (/int)."""

from __future__ import annotations

import posixpath
from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtWidgets import (QAbstractItemView, QComboBox, QFileDialog, QHeaderView, QInputDialog, QLineEdit,
                               QMenu, QMessageBox, QPushButton, QTreeWidget, QTreeWidgetItem, QVBoxLayout, QWidget)

from ..widgets import hrow, muted, page_header


def human(n: int) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024
    return str(n)


class FileTree(QTreeWidget):
    def __init__(self, page):
        super().__init__()
        self.page = page
        self.setAcceptDrops(True)
        self.setDragDropMode(QAbstractItemView.DragDropMode.DropOnly)

    def dragEnterEvent(self, e):  # noqa: N802
        if e.mimeData().hasUrls():
            e.acceptProposedAction()

    def dragMoveEvent(self, e):  # noqa: N802
        if e.mimeData().hasUrls():
            e.acceptProposedAction()

    def dropEvent(self, e):  # noqa: N802
        paths = [Path(u.toLocalFile()) for u in e.mimeData().urls() if u.isLocalFile()]
        if paths:
            self.page.upload(paths)
            e.acceptProposedAction()


class FilesPage(QWidget):
    def __init__(self, state):
        super().__init__()
        self.state = state
        self.cwd = "/ext"

        root = QVBoxLayout(self)
        root.setContentsMargins(24, 20, 24, 20)
        root.setSpacing(12)
        root.addWidget(page_header("Dateien", "SD-Karte durchsuchen, Dateien hoch- und herunterladen. "
                                              "Dateien aus dem Explorer einfach hineinziehen."))

        self.volume = QComboBox()
        self.volume.addItems(["/ext  (SD-Karte)", "/int  (intern)"])
        self.volume.currentIndexChanged.connect(lambda i: self.open(["/ext", "/int"][i]))
        self.path = QLineEdit(self.cwd)
        self.path.returnPressed.connect(lambda: self.open(self.path.text().strip() or "/ext"))
        up = QPushButton("↑ Hoch")
        up.clicked.connect(self.go_up)
        reload_ = QPushButton("⟳")
        reload_.setToolTip("Neu laden")
        reload_.clicked.connect(lambda: self.open(self.cwd))
        root.addWidget(hrow(self.volume, up, self.path, reload_))

        self.tree = FileTree(self)
        self.tree.setHeaderLabels(["Name", "Größe", "Typ"])
        self.tree.setRootIsDecorated(False)
        self.tree.setAlternatingRowColors(True)
        self.tree.setSelectionMode(QAbstractItemView.SelectionMode.ExtendedSelection)
        self.tree.header().setSectionResizeMode(0, QHeaderView.ResizeMode.Stretch)
        self.tree.itemDoubleClicked.connect(self._activated)
        self.tree.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.tree.customContextMenuRequested.connect(self._menu)
        root.addWidget(self.tree, 1)

        self.b_upload = QPushButton("Dateien hochladen …")
        self.b_upload.setObjectName("primary")
        self.b_upload.clicked.connect(self._pick_upload)
        self.b_upload_dir = QPushButton("Ordner hochladen …")
        self.b_upload_dir.clicked.connect(self._pick_upload_dir)
        self.b_download = QPushButton("Herunterladen …")
        self.b_download.clicked.connect(self.download)
        self.b_mkdir = QPushButton("Neuer Ordner")
        self.b_mkdir.clicked.connect(self.mkdir)
        self.b_rename = QPushButton("Umbenennen")
        self.b_rename.clicked.connect(self.rename)
        self.b_delete = QPushButton("Löschen")
        self.b_delete.setObjectName("danger")
        self.b_delete.clicked.connect(self.delete)
        root.addWidget(hrow(self.b_upload, self.b_upload_dir, self.b_download, self.b_mkdir, self.b_rename,
                            None, self.b_delete))
        self.info = muted("")
        root.addWidget(self.info)

        state.connected.connect(lambda _d: self.open(self.cwd))
        state.disconnected.connect(lambda _r: (self.tree.clear(), self.info.setText("Nicht verbunden")))

    # ── Navigation ──
    def open(self, path: str):
        path = posixpath.normpath(path) if path != "/" else path
        self.state.device_job("Ordner laden", lambda dev, ctx: dev.list(path), lambda entries: self._fill(path, entries))

    def _fill(self, path, entries):
        self.cwd = path
        self.path.setText(path)
        self.tree.clear()
        size = 0
        for e in entries:
            it = QTreeWidgetItem([("📁 " if e.is_dir else "   ") + e.name,
                                  "" if e.is_dir else human(e.size),
                                  "Ordner" if e.is_dir else (posixpath.splitext(e.name)[1][1:].upper() or "Datei")])
            it.setData(0, Qt.ItemDataRole.UserRole, (e.name, e.is_dir, e.size))
            it.setTextAlignment(1, Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)
            self.tree.addTopLevelItem(it)
            size += e.size
        dirs = sum(1 for e in entries if e.is_dir)
        self.info.setText(f"{dirs} Ordner, {len(entries) - dirs} Dateien, {human(size)}")

    def go_up(self):
        if self.cwd.count("/") > 1:
            self.open(posixpath.dirname(self.cwd))

    def _activated(self, item, _col):
        name, is_dir, _ = item.data(0, Qt.ItemDataRole.UserRole)
        if is_dir:
            self.open(posixpath.join(self.cwd, name))
        elif name.endswith(".fap"):
            self._start_app(name)

    def _selected(self):
        return [it.data(0, Qt.ItemDataRole.UserRole) for it in self.tree.selectedItems()]

    def _menu(self, pos):
        sel = self._selected()
        m = QMenu(self)
        if len(sel) == 1 and sel[0][0].endswith(".fap"):
            m.addAction("App auf dem Gerät starten", lambda: self._start_app(sel[0][0]))
        if sel:
            m.addAction("Herunterladen …", self.download)
            if len(sel) == 1:
                m.addAction("Umbenennen …", self.rename)
            m.addAction("Löschen", self.delete)
            m.addSeparator()
        m.addAction("Neuer Ordner …", self.mkdir)
        m.addAction("Dateien hochladen …", self._pick_upload)
        m.exec(self.tree.viewport().mapToGlobal(pos))

    def _start_app(self, name):
        path = posixpath.join(self.cwd, name)
        self.state.device_job("App starten", lambda dev, ctx: dev.app_start(path),
                              lambda _: self.state.message.emit(f"{name} gestartet."))

    # ── Aktionen ──
    def _pick_upload(self):
        files, _ = QFileDialog.getOpenFileNames(self, "Dateien hochladen")
        if files:
            self.upload([Path(f) for f in files])

    def _pick_upload_dir(self):
        d = QFileDialog.getExistingDirectory(self, "Ordner hochladen")
        if d:
            self.upload([Path(d)])

    def upload(self, paths: list[Path]):
        target = self.cwd
        jobs = []
        for p in paths:
            if p.is_dir():
                for f in sorted(p.rglob("*")):
                    if f.is_file():
                        jobs.append((f, posixpath.join(target, p.name, f.relative_to(p).as_posix())))
            elif p.is_file():
                jobs.append((p, posixpath.join(target, p.name)))
        total = sum(f.stat().st_size for f, _ in jobs) or 1

        def work(dev, ctx):
            done = 0
            dirs = set()
            for local, remote in jobs:
                if ctx.cancelled:
                    break
                d = posixpath.dirname(remote)
                if d not in dirs:
                    dev.makedirs(d)
                    dirs.add(d)
                base = done
                dev.write(remote, local.read_bytes(),
                          lambda c, t, base=base, n=local.name: ctx.progress(base + c, total, f"Hochladen {n}"))
                done += local.stat().st_size
            return len(jobs)

        self.state.device_job("Hochladen", work, lambda n: (self.state.message.emit(f"{n} Dateien hochgeladen."),
                                                            self.open(self.cwd)))

    def download(self):
        sel = self._selected()
        if not sel:
            return
        if len(sel) == 1 and not sel[0][1]:
            name, _, size = sel[0]
            target, _ = QFileDialog.getSaveFileName(self, "Speichern unter", name)
            if not target:
                return
            remote = posixpath.join(self.cwd, name)

            def work(dev, ctx):
                Path(target).write_bytes(dev.read(remote, lambda c, t: ctx.progress(c, t, f"Lade {name}"), size))
        else:
            folder = QFileDialog.getExistingDirectory(self, "Zielordner wählen")
            if not folder:
                return

            def work(dev, ctx):
                for name, is_dir, size in sel:
                    remote = posixpath.join(self.cwd, name)
                    if is_dir:
                        dev.download_tree(remote, Path(folder) / name, lambda p: ctx.status(f"Lade {p}"))
                    else:
                        (Path(folder) / name).write_bytes(
                            dev.read(remote, lambda c, t, n=name: ctx.progress(c, t, f"Lade {n}"), size))
        self.state.device_job("Herunterladen", work, lambda _: self.state.message.emit("Download fertig."))

    def mkdir(self):
        name, ok = QInputDialog.getText(self, "Neuer Ordner", "Name:")
        if ok and name.strip():
            path = posixpath.join(self.cwd, name.strip())
            self.state.device_job("Ordner anlegen", lambda dev, ctx: dev.mkdir(path), lambda _: self.open(self.cwd))

    def rename(self):
        sel = self._selected()
        if len(sel) != 1:
            return
        old = sel[0][0]
        new, ok = QInputDialog.getText(self, "Umbenennen", "Neuer Name:", text=old)
        if ok and new.strip() and new != old:
            a, b = posixpath.join(self.cwd, old), posixpath.join(self.cwd, new.strip())
            self.state.device_job("Umbenennen", lambda dev, ctx: dev.rename(a, b), lambda _: self.open(self.cwd))

    def delete(self):
        sel = self._selected()
        if not sel:
            return
        names = ", ".join(n for n, _, _ in sel[:5]) + (" …" if len(sel) > 5 else "")
        if QMessageBox.question(self, "Löschen", f"Wirklich löschen?\n{names}") != QMessageBox.StandardButton.Yes:
            return
        paths = [(posixpath.join(self.cwd, n), d) for n, d, _ in sel]

        def work(dev, ctx):
            for p, is_dir in paths:
                ctx.status(f"Lösche {p}")
                dev.delete(p, recursive=is_dir)
        self.state.device_job("Löschen", work, lambda _: self.open(self.cwd))
