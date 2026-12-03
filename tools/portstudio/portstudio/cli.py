"""Kommandozeile: portstudio-cli <befehl> …  (gleiche Funktionen wie das GUI)."""

from __future__ import annotations

import argparse
import logging
import posixpath
import sys
import time
from pathlib import Path

from . import APP_NAME, __version__
from .content import AppInfo, SdBundle, apply_sync, install_app, installed_apps, plan_sync, uninstall_app
from .device import ports
from .device.device import Device
from .firmware import flasher, image, releases


def _bar(prefix: str):
    last = [0.0]

    def cb(cur, total, *_):
        now = time.monotonic()
        if now - last[0] < 0.1 and cur < total:
            return
        last[0] = now
        pct = cur * 100 // total if total else 0
        sys.stderr.write(f"\r{prefix} {pct:3d}% ({cur // 1024}/{total // 1024} KiB)")
        if cur >= total:
            sys.stderr.write("\n")
        sys.stderr.flush()
    return cb


def _connect(args) -> Device:
    if args.port:
        return Device(ports.open_rpc(args.port))
    return Device(ports.connect(progress=lambda s: print(s, file=sys.stderr)))


def _source(args) -> releases.Source:
    return releases.make_source(args.source)


def _remote(p: str) -> str:
    if p.startswith("/"):
        return p
    return posixpath.join("/ext", p)


def cmd_ports(args):
    found = ports.find_ports()
    if not found:
        print("Kein Gerät gefunden.")
    for p in found:
        print(p.label, p.description)


def cmd_info(args):
    dev = _connect(args)
    for k, v in sorted(dev.device_info().items()):
        print(f"{k:32} {v}")
    total, free = dev.storage_info("/ext")
    print(f"{'sd_card':32} {free // 1048576} MiB frei von {total // 1048576} MiB")
    dev.close()


def cmd_ls(args):
    dev = _connect(args)
    for e in dev.list(_remote(args.path)):
        print(f"{'<DIR>' if e.is_dir else e.size:>10}  {e.name}{'/' if e.is_dir else ''}")
    dev.close()


def cmd_get(args):
    dev = _connect(args)
    remote = _remote(args.remote)
    st = dev.stat(remote)
    if st is None:
        sys.exit(f"{remote} existiert nicht")
    local = Path(args.local or posixpath.basename(remote))
    if st.is_dir:
        n = dev.download_tree(remote, local, progress=lambda p: print(p, file=sys.stderr))
        print(f"{n} Dateien nach {local}")
    else:
        local.write_bytes(dev.read(remote, _bar(posixpath.basename(remote)), st.size))
    dev.close()


def cmd_put(args):
    dev = _connect(args)
    remote = _remote(args.remote)
    for loc in args.local:
        loc = Path(loc)
        if loc.is_dir():
            files = [p for p in loc.rglob("*") if p.is_file()]
            for p in files:
                target = posixpath.join(remote, loc.name, p.relative_to(loc).as_posix())
                dev.makedirs(posixpath.dirname(target))
                dev.write(target, p.read_bytes(), _bar(target))
        else:
            st = dev.stat(remote)
            target = posixpath.join(remote, loc.name) if (st and st.is_dir) or len(args.local) > 1 else remote
            dev.makedirs(posixpath.dirname(target))
            dev.write(target, loc.read_bytes(), _bar(target))
    dev.close()


def cmd_rm(args):
    dev = _connect(args)
    dev.delete(_remote(args.path), recursive=args.recursive)
    dev.close()


def cmd_mkdir(args):
    dev = _connect(args)
    dev.makedirs(_remote(args.path))
    dev.close()


def cmd_mv(args):
    dev = _connect(args)
    dev.rename(_remote(args.old), _remote(args.new))
    dev.close()


def _bundle(args) -> SdBundle:
    if args.sd:
        p = Path(args.sd)
        return SdBundle.from_dir(p) if p.is_dir() else SdBundle.from_zip(p.read_bytes(), p.name)
    src = _source(args)
    rel = src.latest(args.pre)
    print(f"SD-Inhalt aus {src.label} {rel.version}", file=sys.stderr)
    return SdBundle.from_zip(src.fetch(rel, releases.SDCARD, _bar("sdcard.zip")))


def cmd_sync(args):
    bundle = _bundle(args)
    dev = _connect(args)
    plan = plan_sync(dev, bundle, verify_md5=args.md5, status=lambda s: print(s, file=sys.stderr))
    size = sum(i.size for i in plan)
    print(f"{len(plan)} Dateien ({size // 1024} KiB) zu übertragen.")
    for i in plan[:50]:
        print(f"  [{i.reason}] {i.path}")
    if len(plan) > 50:
        print(f"  … und {len(plan) - 50} weitere")
    if plan and not args.dry_run:
        apply_sync(dev, bundle, plan, progress=lambda c, t, p: _bar("SD")(c, t))
    dev.close()


def cmd_apps(args):
    dev = _connect(args)
    if args.action == "list":
        for a in installed_apps(dev):
            print(f"{a.category:12} {a.name:28} {a.size // 1024:5} KiB  {a.path}")
    elif args.action == "install":
        for f in args.items:
            p = Path(f)
            data = p.read_bytes()
            info = AppInfo.from_bytes(data, f"apps/{args.category}/{p.name}")
            install_app(dev, data, info.path, progress=_bar(info.name))
            print(f"{info.name} → /ext/{info.path}")
    elif args.action == "remove":
        for f in args.items:
            uninstall_app(dev, f if f.startswith("apps/") else posixpath.relpath(_remote(f), "/ext"))
    elif args.action == "start":
        dev.app_start(_remote(args.items[0]))
    dev.close()


def cmd_releases(args):
    for r in _source(args).releases():
        flags = " (Vorab)" if r.prerelease else ""
        print(f"{r.version:16} {r.date}  {', '.join(sorted(r.assets))}{flags}")


def _firmware_files(args) -> tuple[str, dict[str, bytes]]:
    if args.file:
        return Path(args.file).name, {releases.FIRMWARE: Path(args.file).read_bytes()}
    src = _source(args)
    rel = src.latest(args.pre)
    names = [releases.FIRMWARE] + ([releases.BOOTLOADER, releases.PARTITIONS] if args.cmd == "flash" else [])
    return f"{src.label} {rel.version}", {n: src.fetch(rel, n, _bar(n)) for n in names}


def cmd_update(args):
    label, files = _firmware_files(args)
    img = image.check_firmware(files[releases.FIRMWARE])
    print(f"Firmware {img.version} ({label}), gebaut {img.build_date}")
    dev = _connect(args)
    print(f"Gerät: {dev.firmware_version or '?'} auf {dev.board or '?'}")
    if not dev.has_ota:
        sys.exit("Gerät hat kein OTA-Layout → einmal 'portstudio-cli flash' ausführen.")
    dev.start_ota_update(files[releases.FIRMWARE], _bar("Upload"))
    print("Update läuft auf dem Gerät – Fortschritt auf dem Display, danach Neustart.")


def cmd_flash(args):
    if args.dir:
        src = releases.DirectorySource(args.dir)
        rel = src.latest(True)
        files = {n: src.fetch(rel, n) for n in (releases.FIRMWARE, releases.BOOTLOADER, releases.PARTITIONS)}
    else:
        _, files = _firmware_files(args)
    fs = flasher.FlashSet(files[releases.BOOTLOADER], files[releases.PARTITIONS], files[releases.FIRMWARE])
    for off, data, name in fs.plan():
        print(f"0x{off:06x} {name} {len(data) // 1024} KiB")
    port = args.port
    if not port:
        console = ports.find_console()
        if console:
            port = console.device
        else:
            bridge = ports.find_bridge()
            if not bridge:
                sys.exit("Kein Gerät gefunden.")
            print("Gerät im RPC-Modus → Neustart in den Download-Modus …")
            Device(ports.open_rpc(bridge.device)).reboot("dfu")
            port = flasher.wait_for_console()
    flasher.flash(port, fs, status=print, progress=_bar("Flash"), erase_all=args.erase_all)
    print("Fertig. Gerät startet neu.")


def build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(prog="portstudio-cli", description=f"{APP_NAME} {__version__} – Kommandozeile")
    ap.add_argument("--port", help="Gerätepfad der RPC-Bridge oder socket://host:port (Emulator)")
    ap.add_argument("--source", default=releases.DEFAULT_REPO,
                    help="Release-Quelle: owner/repo, URL oder Ordner (Standard: %(default)s)")
    ap.add_argument("--pre", action="store_true", help="auch Vorab-Releases nehmen")
    ap.add_argument("-v", "--verbose", action="store_true")
    sub = ap.add_subparsers(dest="cmd", required=True)

    sub.add_parser("ports", help="erkannte USB-Ports").set_defaults(fn=cmd_ports)
    sub.add_parser("info", help="Geräteinfos").set_defaults(fn=cmd_info)
    p = sub.add_parser("ls", help="Ordner auflisten")
    p.add_argument("path", nargs="?", default="/ext")
    p.set_defaults(fn=cmd_ls)
    p = sub.add_parser("get", help="Datei/Ordner herunterladen")
    p.add_argument("remote")
    p.add_argument("local", nargs="?")
    p.set_defaults(fn=cmd_get)
    p = sub.add_parser("put", help="Dateien/Ordner hochladen")
    p.add_argument("local", nargs="+")
    p.add_argument("remote")
    p.set_defaults(fn=cmd_put)
    p = sub.add_parser("rm", help="löschen")
    p.add_argument("path")
    p.add_argument("-r", "--recursive", action="store_true")
    p.set_defaults(fn=cmd_rm)
    p = sub.add_parser("mkdir")
    p.add_argument("path")
    p.set_defaults(fn=cmd_mkdir)
    p = sub.add_parser("mv")
    p.add_argument("old")
    p.add_argument("new")
    p.set_defaults(fn=cmd_mv)
    p = sub.add_parser("sync", help="SD-Karte mit sdcard.zip abgleichen (nur Neues/Geändertes)")
    p.add_argument("--sd", help="lokale sdcard.zip oder sdcard-Ordner statt Release")
    p.add_argument("--md5", action="store_true", help="gleich große Dateien per MD5 vergleichen")
    p.add_argument("-n", "--dry-run", action="store_true")
    p.set_defaults(fn=cmd_sync)
    p = sub.add_parser("apps", help="FAP-Apps: list | install <fap…> | remove <pfad…> | start <pfad>")
    p.add_argument("action", choices=["list", "install", "remove", "start"])
    p.add_argument("items", nargs="*")
    p.add_argument("--category", default="Misc")
    p.set_defaults(fn=cmd_apps)
    sub.add_parser("releases", help="verfügbare Releases der Quelle").set_defaults(fn=cmd_releases)
    p = sub.add_parser("update", help="Firmware per OTA über USB aktualisieren")
    p.add_argument("--file", help="lokale furi_esp32.bin")
    p.set_defaults(fn=cmd_update)
    p = sub.add_parser("flash", help="Komplett-Flash mit esptool (Bootloader+Partitionen+Firmware)")
    p.add_argument("--dir", help="Ordner mit bootloader.bin, partition-table.bin, furi_esp32.bin (z. B. build_t_embed)")
    p.add_argument("--file", help=argparse.SUPPRESS)
    p.add_argument("--erase-all", action="store_true", help="gesamten Flash löschen (Einstellungen weg!)")
    p.set_defaults(fn=cmd_flash)
    return ap


def main(argv=None) -> int:
    args = build_parser().parse_args(argv)
    logging.basicConfig(level=logging.INFO if args.verbose else logging.WARNING,
                        format="%(levelname)s %(name)s: %(message)s")
    try:
        args.fn(args)
    except KeyboardInterrupt:
        return 130
    except Exception as exc:  # noqa: BLE001
        if args.verbose:
            raise
        print(f"Fehler: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
