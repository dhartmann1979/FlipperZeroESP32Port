"""Startpunkt: ``python -m portstudio`` (GUI) bzw. ``portstudio``."""

from __future__ import annotations

import logging
import sys


def main() -> int:
    # Aus einem PyInstaller-Bundle startet der Flasher esptool als Unterprozess über die eigene EXE.
    if len(sys.argv) > 1 and sys.argv[1] == "--run-esptool":
        import esptool
        sys.argv = ["esptool"] + sys.argv[2:]
        esptool._main()
        return 0
    if len(sys.argv) > 1 and sys.argv[1] == "--cli":
        from .cli import main as cli_main
        return cli_main(sys.argv[2:])

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    from PySide6.QtGui import QIcon
    from PySide6.QtWidgets import QApplication

    from . import APP_NAME
    from .gui import theme
    from .gui.main_window import MainWindow
    from .gui.widgets import app_icon

    app = QApplication(sys.argv)
    app.setApplicationName(APP_NAME)
    app.setOrganizationName("PortStudio")
    app.setStyle("Fusion")
    app.setStyleSheet(theme.STYLESHEET)
    app.setWindowIcon(QIcon(app_icon()))
    win = MainWindow()
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
