"""Firmware: Release-Auswahl, OTA-Update über USB, Komplett-Flash mit esptool."""

from __future__ import annotations

from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtWidgets import (QComboBox, QFileDialog, QLabel, QMessageBox, QPushButton, QTextBrowser, QVBoxLayout,
                               QWidget)

from ...device import ports
from ...device.device import Device
from ...firmware import flasher, image, releases
from .. import theme
from ..widgets import Pill, card, hrow, muted, page_header


class FirmwarePage(QWidget):
    def __init__(self, state):
        super().__init__()
        self.state = state
        self.releases: list[releases.Release] = []

        root = QVBoxLayout(self)
        root.setContentsMargins(24, 20, 24, 20)
        root.setSpacing(12)
        root.addWidget(page_header(
            "Firmware", "Update über USB (OTA, Einstellungen bleiben) oder Komplett-Flash mit esptool "
                        "für Erstinstallation und Rettung."))

        c, lay = card("Installiert")
        self.installed = QLabel("–")
        self.installed.setObjectName("big")
        self.ota = Pill("", theme.MUTED)
        lay.addWidget(hrow(self.installed, self.ota, None))
        root.addWidget(c)

        c, lay = card("Verfügbar")
        self.source = muted("")
        self.rel_combo = QComboBox()
        self.rel_combo.currentIndexChanged.connect(self._select)
        b_reload = QPushButton("⟳ Neu laden")
        b_reload.clicked.connect(self.reload)
        self.latest = Pill("", theme.MUTED)
        lay.addWidget(self.source)
        lay.addWidget(hrow(self.rel_combo, b_reload, self.latest, None))
        self.notes = QTextBrowser()
        self.notes.setOpenExternalLinks(True)
        self.notes.setMinimumHeight(140)
        lay.addWidget(self.notes, 1)
        root.addWidget(c, 1)

        c, lay = card("Installieren")
        self.b_update = QPushButton("Update über USB")
        self.b_update.setObjectName("primary")
        self.b_update.setToolTip("Lädt furi_esp32.bin auf die SD-Karte; das Gerät flasht sich selbst und startet neu.")
        self.b_update.clicked.connect(self.ota_update)
        self.b_file = QPushButton("furi_esp32.bin installieren …")
        self.b_file.clicked.connect(self.ota_from_file)
        self.b_full = QPushButton("Komplett flashen (esptool)")
        self.b_full.setToolTip("Bootloader + Partitionstabelle + Firmware. Für Erstinstallation, "
                               "Layout-Wechsel oder ein Gerät, das nicht mehr startet.")
        self.b_full.clicked.connect(self.full_flash)
        self.b_full_dir = QPushButton("Komplett flashen aus Ordner …")
        self.b_full_dir.setToolTip("z. B. dein lokaler build_t_embed-Ordner")
        self.b_full_dir.clicked.connect(self.full_flash_dir)
        lay.addWidget(hrow(self.b_update, self.b_file, None, self.b_full, self.b_full_dir))
        lay.addWidget(muted("Gerät startet nicht mehr? BOOT-Taste (Drehrad drücken) halten, einstecken, "
                            "dann „Komplett flashen“."))
        root.addWidget(c)

        state.connected.connect(self._connected)
        state.disconnected.connect(lambda _r: self._show_installed(None))
        state.releases_loaded.connect(self._fill)
        self._show_installed(None)

    # ── Anzeige ──
    def _show_installed(self, dev):
        if dev is None:
            self.installed.setText("nicht verbunden")
            self.ota.set_state("", theme.MUTED)
            self.ota.hide()
        else:
            self.installed.setText(dev.firmware_version or "unbekannt")
            self.ota.show()
            if dev.has_ota:
                self.ota.set_state("OTA-Layout", theme.OK)
            else:
                self.ota.set_state("altes Layout → Komplett flashen", theme.WARN)
        self._update_latest()

    def _connected(self, dev):
        self._show_installed(dev)
        if not self.releases:
            self.reload()

    def reload(self):
        self.source.setText(f"Quelle: {self.state.source_spec}")
        self.state.load_release()

    def _fill(self, rels):
        self.source.setText(f"Quelle: {self.state.source_spec}")
        self.releases = [r for r in rels if self.state.include_prerelease or not r.prerelease]
        self.rel_combo.blockSignals(True)
        self.rel_combo.clear()
        for r in self.releases:
            self.rel_combo.addItem(f"{r.version}{'  (Vorab)' if r.prerelease else ''}  {r.date}")
        self.rel_combo.blockSignals(False)
        self._select(0)

    def _current(self):
        i = self.rel_combo.currentIndex()
        return self.releases[i] if 0 <= i < len(self.releases) else None

    def _select(self, _i):
        r = self._current()
        if not r:
            self.notes.setPlainText("Keine Releases gefunden.")
            return
        files = ", ".join(sorted(r.assets)) or "–"
        notes = r.notes.strip() or "(keine Release-Notizen)"
        self.notes.setMarkdown(f"### {r.name or r.version}\n\n{notes}\n\n---\nDateien: {files}")
        self.b_update.setEnabled(r.has(releases.FIRMWARE))
        self.b_full.setEnabled(r.can_full_flash)
        self._update_latest()

    def _update_latest(self):
        r = self._current()
        dev = self.state.device
        if not r or not dev:
            self.latest.hide()
            return
        self.latest.show()
        if releases.is_newer(r.version, dev.firmware_version):
            self.latest.set_state("neuer als installiert", theme.AMBER)
        elif r.version == dev.firmware_version:
            self.latest.set_state("installiert", theme.OK)
        else:
            self.latest.set_state("älter als installiert", theme.MUTED)

    # ── OTA ──
    def ota_update(self):
        r = self._current()
        if not r:
            return

        def work(dev, ctx):
            data = self.state.fetch_asset(releases.FIRMWARE, ctx, r)
            return self._ota(dev, ctx, data)
        self._run_ota(work)

    def ota_from_file(self):
        p, _ = QFileDialog.getOpenFileName(self, "furi_esp32.bin wählen", "", "Firmware (*.bin)")
        if p:
            data = Path(p).read_bytes()
            self._run_ota(lambda dev, ctx: self._ota(dev, ctx, data))

    def _ota(self, dev: Device, ctx, data: bytes):
        img = image.check_firmware(data)
        if not dev.has_ota:
            raise RuntimeError("Das Gerät hat noch das alte Partitionslayout – bitte einmal „Komplett flashen“.")
        ctx.status(f"Lade Firmware {img.version} auf die SD-Karte …")
        dev.start_ota_update(data, lambda c, t: ctx.progress(c, t, "Upload furi_esp32.bin"))
        return img

    def _run_ota(self, work):
        if not self.state.require_device():
            return

        def done(img):
            self.state.disconnect_device("Update läuft auf dem Gerät …")
            QMessageBox.information(
                self, "Update gestartet",
                f"Firmware {img.version} wird jetzt auf dem Gerät geflasht (Fortschritt auf dem Display).\n"
                "Danach startet es neu und verbindet sich wieder.")
        self.state.device_job("Firmware-Update", work, done)

    # ── Komplett-Flash ──
    def full_flash(self):
        r = self._current()
        if not r or not r.can_full_flash:
            self.state.message.emit("Dieses Release enthält nicht alle Dateien für einen Komplett-Flash.")
            return

        def load(ctx):
            return {n: self.state.fetch_asset(n, ctx, r)
                    for n in (releases.FIRMWARE, releases.BOOTLOADER, releases.PARTITIONS)}
        self._flash(load, f"Release {r.version}")

    def full_flash_dir(self):
        d = QFileDialog.getExistingDirectory(self, "Ordner mit bootloader.bin, partition-table.bin, furi_esp32.bin")
        if not d:
            return
        src = releases.DirectorySource(d)

        def load(ctx):
            rel = src.latest(True)
            return {n: src.fetch(rel, n) for n in (releases.FIRMWARE, releases.BOOTLOADER, releases.PARTITIONS)}
        self._flash(load, d)

    def _flash(self, load, label):
        if QMessageBox.question(
                self, "Komplett flashen",
                f"Bootloader, Partitionstabelle und Firmware aus {label} schreiben?\n\n"
                "Einstellungen (NVS) und SD-Karte bleiben erhalten. Nicht abstecken!") != QMessageBox.StandardButton.Yes:
            return
        st = self.state
        st.hold_connection = True
        dev = st.device

        def work(ctx):
            files = load(ctx)
            fs = flasher.FlashSet(files[releases.BOOTLOADER], files[releases.PARTITIONS], files[releases.FIRMWARE])
            fs.plan()  # früh prüfen, bevor das Gerät neu startet
            console = ports.find_console()
            if console and dev is not None:
                dev.rpc.close(send_stop=False)
            if console:
                port = console.device
            else:
                if dev is None:
                    raise RuntimeError("Kein Gerät gefunden. BOOT halten und einstecken.")
                ctx.status("Gerät startet in den Download-Modus …")
                dev.reboot("dfu")
                dev.rpc.close(send_stop=False)
                port = flasher.wait_for_console()
            ctx.status(f"Flashe über {port} …")
            flasher.flash(port, fs, status=ctx.status, progress=lambda c, t: ctx.progress(c, t, "Flashen"))
            return port

        def finish(ok_msg):
            st.hold_connection = False
            if ok_msg:
                QMessageBox.information(self, "Fertig", ok_msg)

        if dev:
            # Verbindung abkoppeln, aber offen lassen: der Job braucht sie noch für den DFU-Neustart.
            dev.rpc.on_closed = None
            st.device = None
            st.disconnected.emit("Flashen …")
        st.jobs.run("Komplett flashen", work,
                    lambda port: finish("Flashen abgeschlossen. Das Gerät startet neu."),
                    lambda exc: (finish(""), QMessageBox.critical(self, "Flashen fehlgeschlagen", str(exc))))
