"""Hintergrund-Aufträge: alles, was das Gerät oder das Netz anspricht,
läuft nacheinander in einem Arbeits-Thread; Ergebnisse kommen per Signal
zurück in den GUI-Thread."""

from __future__ import annotations

import logging
import threading
import traceback
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Callable, Optional

from PySide6.QtCore import QObject, Signal

log = logging.getLogger(__name__)


class JobContext:
    def __init__(self, runner: "JobRunner", title: str):
        self._runner = runner
        self.title = title
        self._cancel = threading.Event()

    def progress(self, cur: int, total: int, text: str = "") -> None:
        self._runner.progress.emit(int(cur), int(total), text)

    def status(self, text: str) -> None:
        self._runner.status.emit(text)

    def cancel(self) -> None:
        self._cancel.set()

    @property
    def cancelled(self) -> bool:
        return self._cancel.is_set()


class JobRunner(QObject):
    started = Signal(str)
    progress = Signal(int, int, str)
    status = Signal(str)
    finished = Signal(str, bool)  # Titel, ok
    _deliver = Signal(object, object)  # callback, value

    def __init__(self, parent=None):
        super().__init__(parent)
        self._pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="job")
        self._net = ThreadPoolExecutor(max_workers=2, thread_name_prefix="net")
        self._deliver.connect(lambda cb, val: cb(val))
        self.busy = 0
        self.current: Optional[JobContext] = None

    def run(self, title: str, fn: Callable[[JobContext], Any],
            on_done: Optional[Callable[[Any], None]] = None,
            on_error: Optional[Callable[[Exception], None]] = None,
            network: bool = False, quiet: bool = False) -> JobContext:
        """Führt ``fn(ctx)`` im Hintergrund aus. ``network=True`` → eigener Pool
        (blockiert keine Gerätezugriffe)."""
        ctx = JobContext(self, title)

        def task():
            if not quiet:
                self.current = ctx
                self.busy += 1
                self.started.emit(title)
            ok = False
            try:
                result = fn(ctx)
                ok = True
                if on_done:
                    self._deliver.emit(on_done, result)
            except Exception as exc:  # noqa: BLE001
                log.error("%s fehlgeschlagen: %s\n%s", title, exc, traceback.format_exc())
                if on_error:
                    self._deliver.emit(on_error, exc)
                else:
                    self.status.emit(f"{title}: {exc}")
            finally:
                if not quiet:
                    self.busy -= 1
                    if self.current is ctx:
                        self.current = None
                    self.finished.emit(title, ok)

        (self._net if network else self._pool).submit(task)
        return ctx

    def shutdown(self) -> None:
        if self.current:
            self.current.cancel()
        self._pool.shutdown(wait=False, cancel_futures=True)
        self._net.shutdown(wait=False, cancel_futures=True)
