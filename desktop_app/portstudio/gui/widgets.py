"""Gemeinsame Widgets: LCD-Anzeige, Karten, Seitenkopf, Pixel-Icons."""

from __future__ import annotations

from typing import Optional

from PySide6.QtCore import QRectF, QSize, Qt, Signal
from PySide6.QtGui import QColor, QImage, QPainter, QPainterPath, QPen, QPixmap
from PySide6.QtWidgets import QFrame, QHBoxLayout, QLabel, QSizePolicy, QVBoxLayout, QWidget

from . import theme


def card(title: str = "") -> tuple[QFrame, QVBoxLayout]:
    frame = QFrame()
    frame.setObjectName("card")
    lay = QVBoxLayout(frame)
    lay.setContentsMargins(16, 14, 16, 16)
    lay.setSpacing(10)
    if title:
        t = QLabel(title.upper())
        t.setObjectName("cardTitle")
        lay.addWidget(t)
    return frame, lay


def page_header(title: str, hint: str = "") -> QWidget:
    w = QWidget()
    lay = QVBoxLayout(w)
    lay.setContentsMargins(0, 0, 0, 6)
    lay.setSpacing(2)
    t = QLabel(title)
    t.setObjectName("pageTitle")
    lay.addWidget(t)
    if hint:
        h = QLabel(hint)
        h.setObjectName("pageHint")
        h.setWordWrap(True)
        lay.addWidget(h)
    return w


def muted(text: str) -> QLabel:
    lbl = QLabel(text)
    lbl.setObjectName("muted")
    lbl.setWordWrap(True)
    return lbl


def hrow(*widgets, stretch_last: bool = False, spacing: int = 8) -> QWidget:
    w = QWidget()
    lay = QHBoxLayout(w)
    lay.setContentsMargins(0, 0, 0, 0)
    lay.setSpacing(spacing)
    for x in widgets:
        if x is None:
            lay.addStretch(1)
        else:
            lay.addWidget(x)
    if stretch_last:
        lay.addStretch(1)
    return w


class Pill(QLabel):
    def set_state(self, text: str, color: str) -> None:
        self.setText(text)
        c = QColor(color)
        rgb = f"{c.red()},{c.green()},{c.blue()}"
        self.setStyleSheet(f"background: rgba({rgb},0.13); color: {color}; border: 1px solid rgba({rgb},0.35);")

    def __init__(self, text: str = "", color: str = theme.MUTED):
        super().__init__()
        self.setObjectName("pill")
        self.set_state(text, color)


def bitmap_image(rows: list[list[bool]], fg: str = theme.LCD_FG, bg: Optional[str] = theme.LCD_BG) -> QImage:
    h = len(rows)
    w = len(rows[0]) if rows else 0
    img = QImage(w, h, QImage.Format.Format_ARGB32)
    img.fill(QColor(bg) if bg else Qt.GlobalColor.transparent)
    fgc = QColor(fg).rgba()
    for y, row in enumerate(rows):
        for x, on in enumerate(row):
            if on:
                img.setPixel(x, y, fgc)
    return img


def icon_pixmap(rows: Optional[list[list[bool]]], size: int = 30) -> QPixmap:
    """FAP-Icon (10×10, 1 Bit) als bernsteinfarbenes Pixel-Bild."""
    pm = QPixmap(size, size)
    pm.fill(Qt.GlobalColor.transparent)
    p = QPainter(pm)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    path = QPainterPath()
    path.addRoundedRect(QRectF(0, 0, size, size), 6, 6)
    p.fillPath(path, QColor(theme.AMBER_SOFT))
    if rows:
        img = bitmap_image(rows, theme.AMBER, None)
        inner = size - 8
        p.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform, False)
        p.drawImage(QRectF(4, 4, inner, inner), img)
    else:
        p.setPen(QPen(QColor(theme.AMBER), 2))
        p.drawRect(QRectF(size * 0.3, size * 0.3, size * 0.4, size * 0.4))
    p.end()
    return pm


class LcdView(QWidget):
    """Zeigt den 128×64-Framebuffer des Geräts im Look des T-Embed-Displays."""

    clicked = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._img: Optional[QImage] = None
        self._placeholder = "Nicht verbunden"
        self.setMinimumSize(256 + 24, 128 + 24)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Expanding)

    def sizeHint(self) -> QSize:
        return QSize(128 * 4 + 32, 64 * 4 + 32)

    def hasHeightForWidth(self) -> bool:
        return True

    def heightForWidth(self, w: int) -> int:
        return int((w - 24) / 2) + 24

    def set_frame(self, rows: Optional[list[list[bool]]]) -> None:
        self._img = bitmap_image(rows) if rows else None
        self.update()

    def set_placeholder(self, text: str) -> None:
        self._placeholder = text
        self._img = None
        self.update()

    def image(self) -> Optional[QImage]:
        return self._img

    def mousePressEvent(self, e):  # noqa: N802
        self.clicked.emit()

    def paintEvent(self, _e):  # noqa: N802
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        r = QRectF(self.rect())
        # Gehäuse
        bezel = QPainterPath()
        bezel.addRoundedRect(r.adjusted(1, 1, -1, -1), 18, 18)
        p.fillPath(bezel, QColor("#050505"))
        p.setPen(QPen(QColor(theme.BORDER), 1))
        p.drawPath(bezel)
        # Bildschirm mit 2:1-Seitenverhältnis einpassen
        avail = r.adjusted(14, 14, -14, -14)
        w = min(avail.width(), avail.height() * 2)
        h = w / 2
        screen = QRectF(avail.center().x() - w / 2, avail.center().y() - h / 2, w, h)
        p.fillRect(screen.adjusted(-3, -3, 3, 3), QColor("#2a1a08"))
        if self._img is not None:
            p.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform, False)
            p.drawImage(screen, self._img)
        else:
            p.fillRect(screen, QColor("#1c1208"))
            p.setPen(QColor(theme.AMBER_DIM))
            f = p.font()
            f.setFamily("monospace")
            f.setPointSize(11)
            p.setFont(f)
            p.drawText(screen, Qt.AlignmentFlag.AlignCenter, self._placeholder)
        p.end()


def app_icon() -> QPixmap:
    """Programm-Icon: schwarzes Gehäuse, bernsteinfarbener Bildschirm, Drehrad."""
    size = 256
    pm = QPixmap(size, size)
    pm.fill(Qt.GlobalColor.transparent)
    p = QPainter(pm)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    body = QPainterPath()
    body.addRoundedRect(QRectF(8, 56, 240, 144), 70, 70)
    p.fillPath(body, QColor("#161616"))
    p.setPen(QPen(QColor(theme.AMBER_DIM), 4))
    p.drawPath(body)
    p.fillRect(QRectF(40, 92, 112, 72), QColor(theme.AMBER))
    # Pixel-Zickzack auf dem Display
    p.setPen(Qt.PenStyle.NoPen)
    p.setBrush(QColor(theme.LCD_FG))
    for i, y in enumerate([0, 1, 2, 1, 0, 1, 2, 3, 2, 1, 0]):
        p.drawRect(QRectF(50 + i * 8, 140 - y * 10, 8, 8))
    p.setBrush(QColor("#0b0b0b"))
    p.setPen(QPen(QColor("#2b2b2b"), 4))
    p.drawEllipse(QRectF(170, 92, 66, 66))
    p.setBrush(QColor(theme.AMBER_DIM))
    p.setPen(Qt.PenStyle.NoPen)
    p.drawEllipse(QRectF(192, 114, 22, 22))
    p.end()
    return pm
