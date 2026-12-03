"""Software-Emulator des Geräts (Bridge-CLI + RPC) für Tests und Entwicklung.

Startet einen TCP-Server, der sich wie die qFlipper-Bridge der Firmware
verhält. Verbinden mit ``socket://127.0.0.1:<port>``:

    python -m portstudio.emulator --root /tmp/fake-sd --port 7777
    portstudio-cli --port socket://127.0.0.1:7777 ls /ext
"""

from __future__ import annotations

import argparse
import hashlib
import logging
import shutil
import socket
import socketserver
import threading
import time
from pathlib import Path

from .device.rpc import FrameDecoder, frame
from .proto import flipper_pb2, storage_pb2, system_pb2

PB = flipper_pb2
log = logging.getLogger("emulator")

DEVICE_INFO = {
    "hardware_name": "Emulator",
    "hardware_model": "T-Embed",
    "firmware_version": "1.3.4",
    "firmware_api.major": "87",
    "firmware_api.minor": "1",
    "firmware_esp32_version": "2.0.0",
    "firmware_esp32_name": "Emulator",
    "firmware_esp32_board": "lilygo_t_embed_cc1101",
    "firmware_esp32_chip": "esp32s3",
    "firmware_esp32_partition": "ota_0",
    "firmware_esp32_ota": "true",
    "protobuf_version_major": "0",
    "protobuf_version_minor": "25",
}


class FakeStorage:
    def __init__(self, root: Path):
        self.root = Path(root)
        for vol in ("ext", "int"):
            (self.root / vol).mkdir(parents=True, exist_ok=True)

    def path(self, p: str) -> Path:
        parts = [x for x in p.split("/") if x]
        if not parts or parts[0] not in ("ext", "int", "any"):
            raise KeyError(p)
        if parts[0] == "any":
            parts[0] = "ext"
        if any(x in ("..", ".") for x in parts):
            raise KeyError(p)
        return self.root.joinpath(*parts)


class Session:
    def __init__(self, sock: socket.socket, storage: FakeStorage, srv: "Emulator"):
        self.sock = sock
        self.fs = storage
        self.srv = srv
        self.write_buf: dict[int, bytearray] = {}
        self.streaming = False
        self.lock = threading.Lock()

    def send(self, msg: "PB.Main") -> None:
        with self.lock:
            self.sock.sendall(frame(msg))

    def reply(self, req, status=PB.OK, has_next=False, **content):
        m = PB.Main(command_id=req.command_id, command_status=status, has_next=has_next)
        for k, v in content.items():
            getattr(m, k).CopyFrom(v)
        self.send(m)

    def empty(self, req, status=PB.OK):
        m = PB.Main(command_id=req.command_id, command_status=status)
        m.empty.SetInParent()
        self.send(m)

    # ── Handler ──
    def handle(self, req: "PB.Main") -> bool:
        kind = req.WhichOneof("content")
        self.srv.requests.append(kind)
        fn = getattr(self, "h_" + (kind or ""), None)
        if fn is None:
            self.empty(req, PB.ERROR_NOT_IMPLEMENTED)
            return True
        try:
            return fn(req) is not False
        except KeyError:
            self.empty(req, PB.ERROR_STORAGE_INVALID_NAME)
        except FileNotFoundError:
            self.empty(req, PB.ERROR_STORAGE_NOT_EXIST)
        except FileExistsError:
            self.empty(req, PB.ERROR_STORAGE_EXIST)
        except IsADirectoryError:
            self.empty(req, PB.ERROR_STORAGE_INVALID_PARAMETER)
        except OSError:
            self.empty(req, PB.ERROR_STORAGE_INTERNAL)
        return True

    def h_stop_session(self, req):
        self.empty(req)
        return False

    def h_system_ping_request(self, req):
        r = system_pb2.PingResponse(data=req.system_ping_request.data)
        self.reply(req, system_ping_response=r)

    def h_system_device_info_request(self, req):
        items = list(DEVICE_INFO.items())
        for i, (k, v) in enumerate(items):
            self.reply(req, has_next=i < len(items) - 1,
                       system_device_info_response=system_pb2.DeviceInfoResponse(key=k, value=v))

    def h_system_power_info_request(self, req):
        items = [("charge_level", "87"), ("battery_voltage", "4.01")]
        for i, (k, v) in enumerate(items):
            self.reply(req, has_next=i < len(items) - 1,
                       system_power_info_response=system_pb2.PowerInfoResponse(key=k, value=v))

    def h_system_set_datetime_request(self, req):
        self.empty(req)

    def h_system_reboot_request(self, req):
        self.srv.reboots.append(req.system_reboot_request.mode)

    def h_system_update_request(self, req):
        path = req.system_update_request.update_manifest
        ok = self.fs.path(path).exists()
        code = system_pb2.UpdateResponse.OK if ok else system_pb2.UpdateResponse.ManifestPathInvalid
        self.reply(req, system_update_response=system_pb2.UpdateResponse(code=code))

    def h_storage_info_request(self, req):
        total, _used, free = shutil.disk_usage(self.fs.root)
        self.reply(req, storage_info_response=storage_pb2.InfoResponse(total_space=total, free_space=free))

    def _file(self, p: Path, md5=False) -> "storage_pb2.File":
        f = storage_pb2.File(name=p.name)
        if p.is_dir():
            f.type = storage_pb2.File.DIR
        else:
            f.size = p.stat().st_size
            if md5:
                f.md5sum = hashlib.md5(p.read_bytes()).hexdigest()
        return f

    def h_storage_list_request(self, req):
        lr = req.storage_list_request
        if lr.path in ("/", ""):
            names = [storage_pb2.File(name=n, type=storage_pb2.File.DIR) for n in ("ext", "int")]
        else:
            d = self.fs.path(lr.path)
            if not d.is_dir():
                raise FileNotFoundError(lr.path)
            names = [self._file(p, lr.include_md5) for p in sorted(d.iterdir())]
        chunks = [names[i:i + 8] for i in range(0, len(names), 8)] or [[]]
        for i, ch in enumerate(chunks):
            self.reply(req, has_next=i < len(chunks) - 1,
                       storage_list_response=storage_pb2.ListResponse(file=ch))

    def h_storage_stat_request(self, req):
        p = self.fs.path(req.storage_stat_request.path)
        if not p.exists():
            raise FileNotFoundError(p)
        self.reply(req, storage_stat_response=storage_pb2.StatResponse(file=self._file(p)))

    def h_storage_md5sum_request(self, req):
        p = self.fs.path(req.storage_md5sum_request.path)
        self.reply(req, storage_md5sum_response=storage_pb2.Md5sumResponse(
            md5sum=hashlib.md5(p.read_bytes()).hexdigest()))

    def h_storage_mkdir_request(self, req):
        p = self.fs.path(req.storage_mkdir_request.path)
        if p.exists():
            raise FileExistsError(p)
        p.mkdir()
        self.empty(req)

    def h_storage_delete_request(self, req):
        dr = req.storage_delete_request
        p = self.fs.path(dr.path)
        if not p.exists():
            raise FileNotFoundError(p)
        if p.is_dir():
            if any(p.iterdir()) and not dr.recursive:
                self.empty(req, PB.ERROR_STORAGE_DIR_NOT_EMPTY)
                return
            shutil.rmtree(p)
        else:
            p.unlink()
        self.empty(req)

    def h_storage_rename_request(self, req):
        rr = req.storage_rename_request
        src, dst = self.fs.path(rr.old_path), self.fs.path(rr.new_path)
        if dst.exists():
            raise FileExistsError(dst)
        src.rename(dst)
        self.empty(req)

    def h_storage_read_request(self, req):
        p = self.fs.path(req.storage_read_request.path)
        if p.is_dir():
            raise IsADirectoryError(p)
        data = p.read_bytes()
        chunks = [data[i:i + 512] for i in range(0, len(data), 512)] or [b""]
        for i, ch in enumerate(chunks):
            self.reply(req, has_next=i < len(chunks) - 1, storage_read_response=storage_pb2.ReadResponse(
                file=storage_pb2.File(data=ch)))

    def h_storage_write_request(self, req):
        wr = req.storage_write_request
        buf = self.write_buf.setdefault(req.command_id, bytearray())
        buf += wr.file.data
        if req.has_next:
            return
        del self.write_buf[req.command_id]
        p = self.fs.path(wr.path)
        if not p.parent.is_dir():
            raise FileNotFoundError(p.parent)
        if self.srv.fail_writes_over and len(buf) > self.srv.fail_writes_over:
            self.empty(req, PB.ERROR_STORAGE_INTERNAL)
            return
        p.write_bytes(bytes(buf))
        self.empty(req)

    def h_app_start_request(self, req):
        self.srv.started_apps.append(req.app_start_request.name)
        self.empty(req)

    def h_app_lock_status_request(self, req):
        from .proto import application_pb2
        self.reply(req, app_lock_status_response=application_pb2.LockStatusResponse(locked=False))

    def h_gui_start_screen_stream_request(self, req):
        self.empty(req)
        self.streaming = True
        threading.Thread(target=self._stream_frames, daemon=True).start()

    def h_gui_stop_screen_stream_request(self, req):
        self.streaming = False
        self.empty(req)

    def h_gui_send_input_event_request(self, req):
        self.srv.inputs.append((req.gui_send_input_event_request.key, req.gui_send_input_event_request.type))
        self.empty(req)

    def _stream_frames(self):
        n = 0
        while self.streaming:
            data = bytearray(1024)
            for x in range(128):  # wandernder Balken + Rahmen
                data[x] |= 1
                data[7 * 128 + x] |= 0x80
                if (x + n) % 32 < 4:
                    for page in range(8):
                        data[page * 128 + x] = 0xFF
            m = PB.Main(command_id=0)
            m.gui_screen_frame.data = bytes(data)
            try:
                self.send(m)
            except OSError:
                return
            n += 2
            time.sleep(0.1)


class Emulator:
    """TCP-Emulator; ``url`` für pyserial (socket://…)."""

    def __init__(self, root: Path, port: int = 0):
        self.storage = FakeStorage(root)
        self.requests: list[str] = []
        self.reboots: list[int] = []
        self.started_apps: list[str] = []
        self.inputs: list[tuple[int, int]] = []
        self.fail_writes_over = 0
        emu = self

        class Handler(socketserver.BaseRequestHandler):
            def handle(self):
                emu._serve(self.request)

        socketserver.ThreadingTCPServer.allow_reuse_address = True
        self.server = socketserver.ThreadingTCPServer(("127.0.0.1", port), Handler)
        self.server.daemon_threads = True
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)

    @property
    def url(self) -> str:
        return f"socket://127.0.0.1:{self.server.server_address[1]}"

    def start(self) -> "Emulator":
        self.thread.start()
        return self

    def stop(self) -> None:
        self.server.shutdown()
        self.server.server_close()

    def _serve(self, sock: socket.socket) -> None:
        sock.sendall(b"\r\n\r\nESP32 Port Emulator\r\n\r\n>: ")
        line = bytearray()
        while True:  # Mini-CLI wie in qflipper_bridge.c
            ch = sock.recv(1)
            if not ch:
                return
            sock.sendall(ch if ch != b"\r" else b"\r\n")
            if ch == b"\r":
                cmd = line.decode(errors="replace").strip()
                line.clear()
                if cmd == "start_rpc_session":
                    break
                if cmd:
                    sock.sendall(f"`{cmd}` command not found\r\n".encode())
                sock.sendall(b">: ")
            else:
                line += ch
        session = Session(sock, self.storage, self)
        dec = FrameDecoder()
        while True:
            data = sock.recv(4096)
            if not data:
                session.streaming = False
                return
            for msg in dec.feed(data):
                if not session.handle(msg):
                    session.streaming = False
                    return


def main() -> None:
    ap = argparse.ArgumentParser(description="ESP32-Port-Geräteemulator (RPC über TCP)")
    ap.add_argument("--root", default="./emulator-sd", help="Ordner, der als SD-Karte dient")
    ap.add_argument("--port", type=int, default=7777)
    a = ap.parse_args()
    logging.basicConfig(level=logging.INFO)
    emu = Emulator(Path(a.root), a.port).start()
    print(f"Emulator läuft: {emu.url}  (SD = {Path(a.root).resolve()}/ext)", flush=True)
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        emu.stop()


if __name__ == "__main__":
    main()
