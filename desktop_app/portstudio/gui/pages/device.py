"""Startseite: Live-Display mit Fernsteuerung und Gerätestatus."""

from __future__ import annotations

import time

from PySide6.QtCore import Qt, QTimer, Signal
from PySide6.QtGui import QKeySequence, QShortcut
from PySide6.QtWidgets import (QFileDialog, QGridLayout, QHBoxLayout, QLabel, QProgressBar, QPushButton,
                               QVBoxLayout, QWidget)

from ...device.device import frame_to_rows
from .. import theme
from ..widgets import LcdView, Pill, card, hrow, muted, page_header


class DevicePage(QWidget):
    frame = Signal(bytes)

    def __init__(self, state):
        super().__init__()
        self.state = state
        self.streaming = False
        self._last_frame = 0.0
        self.frame.connect(self._show_frame)

        root = QVBoxLayout(self)
        root.setContentsMargins(24, 20, 24, 20)
        root.setSpacing(14)
        root.addWidget(page_header("Gerät", "Live-Bildschirm, Fernsteuerung und Status deines Geräts."))

        body = QHBoxLayout()
        body.setSpacing(16)
        root.addLayout(body, 1)

        # ── links: Display + Steuerkreuz ──
        left = QVBoxLayout()
        left.setSpacing(12)
        self.lcd = LcdView()
        left.addWidget(self.lcd, 1)

        pad = QGridLayout()
        pad.setSpacing(6)
        self.keys = {}
        for key, sym, r, c in [("up", "▲", 0, 1), ("left", "◀", 1, 0), ("ok", "●", 1, 1),
                               ("right", "▶", 1, 2), ("down", "▼", 2, 1)]:
            b = QPushButton(sym)
            b.setObjectName("pad")
            b.clicked.connect(lambda _=False, k=key: self.press(k))
            pad.addWidget(b, r, c)
            self.keys[key] = b
        back = QPushButton("↩ Zurück")
        back.setObjectName("pad")
        back.clicked.connect(lambda: self.press("back"))
        back_long = QPushButton("Lang ↩")
        back_long.setObjectName("pad")
        back_long.setToolTip("Zurück lang drücken (App beenden)")
        back_long.clicked.connect(lambda: self.press("back", "long"))
        pad.addWidget(back, 0, 3)
        pad.addWidget(back_long, 2, 3)
        self.keys["back"] = back
        self.keys["back_long"] = back_long

        self.stream_btn = QPushButton("Live-Bild starten")
        self.stream_btn.setObjectName("primary")
        self.stream_btn.clicked.connect(self.toggle_stream)
        shot = QPushButton("Screenshot …")
        shot.clicked.connect(self.screenshot)
        controls = QHBoxLayout()
        controls.addLayout(pad)
        controls.addStretch(1)
        side = QVBoxLayout()
        side.addWidget(self.stream_btn)
        side.addWidget(shot)
        side.addWidget(muted("Tastatur: Pfeile, Enter, Rücktaste"))
        side.addStretch(1)
        controls.addLayout(side)
        left.addLayout(controls)
        body.addLayout(left, 3)

        # ── rechts: Status ──
        right = QVBoxLayout()
        right.setSpacing(12)
        c, lay = card("Status")
        self.conn = Pill("getrennt", theme.MUTED)
        self.connect_btn = QPushButton("Verbinden")
        self.connect_btn.clicked.connect(self._toggle_connect)
        lay.addWidget(hrow(self.conn, None, self.connect_btn))
        self.fw = QLabel("–")
        self.fw.setObjectName("big")
        lay.addWidget(self.fw)
        self.details = muted("")
        self.details.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        lay.addWidget(self.details)
        right.addWidget(c)

        c, lay = card("SD-Karte")
        self.sd_bar = QProgressBar()
        self.sd_bar.setTextVisible(True)
        self.sd_label = muted("–")
        lay.addWidget(self.sd_bar)
        lay.addWidget(self.sd_label)
        right.addWidget(c)

        c, lay = card("Akku")
        self.batt = muted("–")
        lay.addWidget(self.batt)
        right.addWidget(c)

        c, lay = card("Aktionen")
        self.btn_reboot = QPushButton("Neustart")
        self.btn_reboot.clicked.connect(self.reboot)
        self.btn_time = QPushButton("Uhrzeit vom PC übernehmen")
        self.btn_time.clicked.connect(self.sync_time)
        self.btn_refresh = QPushButton("Aktualisieren")
        self.btn_refresh.clicked.connect(self.refresh)
        lay.addWidget(self.btn_reboot)
        lay.addWidget(self.btn_time)
        lay.addWidget(self.btn_refresh)
        right.addWidget(c)
        right.addStretch(1)
        body.addLayout(right, 2)

        for seq, key in [(Qt.Key.Key_Up, "up"), (Qt.Key.Key_Down, "down"), (Qt.Key.Key_Left, "left"),
                         (Qt.Key.Key_Right, "right"), (Qt.Key.Key_Return, "ok"), (Qt.Key.Key_Backspace, "back")]:
            sc = QShortcut(QKeySequence(seq), self)
            sc.setContext(Qt.ShortcutContext.WidgetWithChildrenShortcut)
            sc.activated.connect(lambda k=key: self.press(k))

        state.connected.connect(self.on_connected)
        state.disconnected.connect(self.on_disconnected)
        state.connecting.connect(lambda s: (self.conn.set_state("suche …", theme.WARN),
                                            self.lcd.set_placeholder(s)))
        self._set_enabled(False)

    # ── Verbindung ──
    def _set_enabled(self, on: bool) -> None:
        for b in list(self.keys.values()) + [self.stream_btn, self.btn_reboot, self.btn_time, self.btn_refresh]:
            b.setEnabled(on)

    def _toggle_connect(self):
        if self.state.device:
            self.state.disconnect_device()
        else:
            self.state.connect_device()

    def on_connected(self, dev):
        self.conn.set_state("verbunden", theme.OK)
        self.connect_btn.setText("Trennen")
        self._set_enabled(True)
        info = dev.device_info()
        self.fw.setText(f"Firmware {info.get('firmware_esp32_version', '?')}")
        rows = [
            ("Board", info.get("firmware_esp32_board", "?")),
            ("Name", info.get("firmware_esp32_name", "")),
            ("Partition", info.get("firmware_esp32_partition", "")),
            ("OTA-fähig", "ja" if dev.has_ota else "nein → einmal komplett flashen"),
            ("Flipper-API", f"{info.get('firmware_api.major', info.get('firmware_api_major', '?'))}."
                            f"{info.get('firmware_api.minor', info.get('firmware_api_minor', '?'))}"),
            ("Protobuf", f"{info.get('protobuf_version_major', '?')}.{info.get('protobuf_version_minor', '?')}"),
        ]
        self.details.setText("\n".join(f"{k}: {v}" for k, v in rows if v))
        self.lcd.set_placeholder("Klicken für Live-Bild")
        self.refresh()
        if self.state.get("autostream", True):
            QTimer.singleShot(300, self.start_stream)

    def on_disconnected(self, reason: str):
        self.streaming = False
        self.stream_btn.setText("Live-Bild starten")
        self.conn.set_state("getrennt", theme.MUTED)
        self.connect_btn.setText("Verbinden")
        self.fw.setText("–")
        self.details.setText(reason)
        self.sd_label.setText("–")
        self.sd_bar.setValue(0)
        self.batt.setText("–")
        self.lcd.set_placeholder("Nicht verbunden")
        self._set_enabled(False)

    def refresh(self):
        def work(dev, ctx):
            total, free = dev.storage_info("/ext")
            try:
                power = dev.power_info()
            except Exception:  # noqa: BLE001
                power = {}
            return total, free, power

        def done(res):
            total, free, power = res
            if total:
                used = total - free
                self.sd_bar.setMaximum(1000)
                self.sd_bar.setValue(int(used * 1000 / total))
                self.sd_bar.setFormat(f"{used * 100 // total} % belegt")
                self.sd_label.setText(f"{free / 1073741824:.2f} GB frei von {total / 1073741824:.2f} GB")
            else:
                self.sd_label.setText("Keine SD-Karte erkannt")
            level = power.get("charge_level") or power.get("charge.level")
            volt = power.get("battery_voltage") or power.get("battery.voltage")
            self.batt.setText(" · ".join(x for x in [f"{level} %" if level else "", f"{volt} V" if volt else ""] if x)
                              or "keine Angaben")

        self.state.device_job("Status", work, done)

    # ── Bildschirm ──
    def toggle_stream(self):
        if self.streaming:
            self.stop_stream()
        else:
            self.start_stream()

    def start_stream(self):
        if self.streaming or not self.state.device:
            return
        self.streaming = True
        self.stream_btn.setText("Live-Bild stoppen")
        self.state.device_job("Live-Bild", lambda dev, ctx: dev.screen_start(lambda d, o: self.frame.emit(bytes(d))),
                              on_error=lambda e: self._stream_failed(e))

    def _stream_failed(self, exc):
        self.streaming = False
        self.stream_btn.setText("Live-Bild starten")
        self.state.message.emit(f"Live-Bild: {exc}")

    def stop_stream(self):
        self.streaming = False
        self.stream_btn.setText("Live-Bild starten")
        if self.state.device:
            self.state.device_job("Live-Bild", lambda dev, ctx: dev.screen_stop())

    def _show_frame(self, data: bytes):
        now = time.monotonic()
        if now - self._last_frame < 1 / 30:
            return
        self._last_frame = now
        self.lcd.set_frame(frame_to_rows(data))

    def screenshot(self):
        img = self.lcd.image()
        if img is None:
            self.state.message.emit("Noch kein Bild vom Gerät.")
            return
        path, _ = QFileDialog.getSaveFileName(self, "Screenshot speichern",
                                              time.strftime("screenshot_%Y%m%d_%H%M%S.png"), "PNG (*.png)")
        if path:
            img.scaled(img.width() * 4, img.height() * 4).save(path)

    def press(self, key: str, kind: str = "short"):
        if not self.state.device:
            return
        self.state.device_job("Taste", lambda dev, ctx: dev.send_input(key, kind))

    def reboot(self):
        self.state.device_job("Neustart", lambda dev, ctx: dev.reboot("os"),
                              lambda _: self.state.disconnect_device("Gerät startet neu …"))

    def sync_time(self):
        self.state.device_job("Uhrzeit", lambda dev, ctx: dev.set_datetime_now(),
                              lambda _: self.state.message.emit("Uhrzeit übernommen."))
