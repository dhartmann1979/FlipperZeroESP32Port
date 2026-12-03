"""Optik im Stil des Ports: schwarzes Gehäuse, bernsteinfarbenes LCD."""

AMBER = "#FF8A1F"
AMBER_DIM = "#B85F10"
AMBER_SOFT = "#3A2410"
LCD_BG = "#FF9A2E"
LCD_FG = "#1A0E00"
BG = "#111111"
PANEL = "#1B1B1B"
PANEL_2 = "#242424"
BORDER = "#2E2E2E"
TEXT = "#EDEDED"
MUTED = "#9A9A9A"
OK = "#5FD068"
WARN = "#FFC23D"
ERR = "#FF5C5C"

MONO = "'JetBrains Mono','DejaVu Sans Mono','Consolas','Menlo',monospace"

STYLESHEET = f"""
* {{ color: {TEXT}; font-size: 13px; }}
QMainWindow, QWidget#root {{ background: {BG}; }}
QWidget {{ background: transparent; }}
QToolTip {{ background: {PANEL_2}; color: {TEXT}; border: 1px solid {AMBER_DIM}; }}

#sidebar {{ background: #0B0B0B; border-right: 1px solid {BORDER}; }}
#brand {{ font-family: {MONO}; font-size: 15px; font-weight: 700; color: {AMBER}; letter-spacing: 1px; }}
#brandSub {{ color: {MUTED}; font-size: 11px; }}
#nav QPushButton {{
    text-align: left; padding: 10px 14px; border: none; border-radius: 8px; background: transparent;
    font-family: {MONO}; font-size: 13px; color: {MUTED};
}}
#nav QPushButton:hover {{ background: {PANEL}; color: {TEXT}; }}
#nav QPushButton:checked {{ background: {AMBER_SOFT}; color: {AMBER}; }}
#nav QPushButton:disabled {{ color: #4a4a4a; }}

#pageTitle {{ font-family: {MONO}; font-size: 20px; font-weight: 700; color: {TEXT}; }}
#pageHint {{ color: {MUTED}; }}
#card {{ background: {PANEL}; border: 1px solid {BORDER}; border-radius: 12px; }}
#cardTitle {{ font-family: {MONO}; color: {AMBER}; font-weight: 700; letter-spacing: 1px; }}
#big {{ font-family: {MONO}; font-size: 22px; font-weight: 700; }}
#muted {{ color: {MUTED}; }}
#pill {{ border-radius: 10px; padding: 3px 10px; font-family: {MONO}; font-size: 12px; }}

QPushButton {{
    background: {PANEL_2}; border: 1px solid {BORDER}; border-radius: 8px; padding: 7px 14px;
}}
QPushButton:hover {{ border-color: {AMBER_DIM}; }}
QPushButton:pressed {{ background: {AMBER_SOFT}; }}
QPushButton:disabled {{ color: #555; border-color: #222; }}
QPushButton#primary {{ background: {AMBER}; color: #140A00; border: none; font-weight: 700; }}
QPushButton#primary:hover {{ background: #FFA040; }}
QPushButton#primary:disabled {{ background: #4A3420; color: #8a6a4a; }}
QPushButton#danger {{ color: {ERR}; }}
QPushButton#pad {{ font-family: {MONO}; font-size: 16px; min-width: 44px; min-height: 36px; padding: 4px; }}

QLineEdit, QComboBox, QSpinBox {{
    background: {PANEL_2}; border: 1px solid {BORDER}; border-radius: 6px; padding: 6px 8px;
    selection-background-color: {AMBER}; selection-color: #000;
}}
QLineEdit:focus, QComboBox:focus {{ border-color: {AMBER}; }}
QComboBox QAbstractItemView {{ background: {PANEL_2}; selection-background-color: {AMBER_SOFT}; }}
QCheckBox::indicator {{ width: 16px; height: 16px; border: 1px solid {BORDER}; border-radius: 4px; background: {PANEL_2}; }}
QCheckBox::indicator:checked {{ background: {AMBER}; border-color: {AMBER}; }}

QTreeWidget, QTableWidget, QListWidget, QPlainTextEdit, QTextBrowser {{
    background: {PANEL}; border: 1px solid {BORDER}; border-radius: 8px;
    alternate-background-color: #1F1F1F; outline: none;
}}
QTreeWidget::item, QTableWidget::item {{ padding: 4px; }}
QTreeWidget::item:selected, QTableWidget::item:selected, QListWidget::item:selected {{
    background: {AMBER_SOFT}; color: {AMBER};
}}
QHeaderView::section {{
    background: {PANEL_2}; color: {MUTED}; border: none; border-bottom: 1px solid {BORDER};
    padding: 6px; font-family: {MONO}; font-size: 12px;
}}
QPlainTextEdit {{ font-family: {MONO}; font-size: 12px; color: #cfcfcf; }}

QProgressBar {{
    background: {PANEL_2}; border: 1px solid {BORDER}; border-radius: 6px; height: 14px;
    text-align: center; font-family: {MONO}; font-size: 11px; color: {TEXT};
}}
QProgressBar::chunk {{ background: {AMBER}; border-radius: 5px; }}

QScrollBar:vertical {{ background: transparent; width: 10px; margin: 2px; }}
QScrollBar::handle:vertical {{ background: #3a3a3a; border-radius: 4px; min-height: 30px; }}
QScrollBar::handle:vertical:hover {{ background: {AMBER_DIM}; }}
QScrollBar::add-line, QScrollBar::sub-line {{ height: 0; width: 0; }}
QScrollBar:horizontal {{ background: transparent; height: 10px; margin: 2px; }}
QScrollBar::handle:horizontal {{ background: #3a3a3a; border-radius: 4px; min-width: 30px; }}

QTabBar::tab {{ background: transparent; padding: 8px 14px; color: {MUTED}; border-bottom: 2px solid transparent; }}
QTabBar::tab:selected {{ color: {AMBER}; border-bottom-color: {AMBER}; }}
QStatusBar {{ background: #0B0B0B; border-top: 1px solid {BORDER}; color: {MUTED}; }}
QSplitter::handle {{ background: {BORDER}; }}
QMenu {{ background: {PANEL_2}; border: 1px solid {BORDER}; }}
QMenu::item:selected {{ background: {AMBER_SOFT}; color: {AMBER}; }}
"""
