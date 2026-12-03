#!/usr/bin/env python3
"""Erzeugt die Python-Protobuf-Module aus src/*.proto.

Die .proto-Dateien stammen aus flipperdevices/flipperzero-protobuf (Tag 0.25),
passend zu PROTOBUF_MAJOR/MINOR_VERSION in components/flipper_protobuf/.
Aufruf (einmalig nach Proto-Update):  python -m grpc_tools.protoc ... via
    python desktop_app/portstudio/proto/generate.py
"""
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE / "src"


def main() -> int:
    protos = sorted(p.name for p in SRC.glob("*.proto"))
    cmd = [sys.executable, "-m", "grpc_tools.protoc", f"-I{SRC}", f"--python_out={HERE}", *protos]
    subprocess.check_call(cmd, cwd=SRC)
    # protoc erzeugt absolute Imports ("import storage_pb2"); im Paket brauchen wir relative.
    for gen in HERE.glob("*_pb2.py"):
        text = gen.read_text()
        text = re.sub(r"^import (\w+_pb2) as", r"from . import \1 as", text, flags=re.M)
        gen.write_text(text)
    print("ok:", ", ".join(protos))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
