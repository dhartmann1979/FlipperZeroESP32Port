// USB-Erkennung und Aufbau der RPC-Sitzung.
//
// Das Gerät meldet sich in zwei Rollen:
//  * Konsole: ESP32-S3 USB-Serial/JTAG (303a:1001) – Logs und Flashen. Die Firmware lauscht dort auf „qflipper“.
//  * Bridge: nach „qflipper“ schaltet die Firmware auf ein TinyUSB-CDC mit Flipper-IDs (0483:5740) um. Dort läuft ein
//    Mini-CLI mit „start_rpc_session“ → Protobuf-RPC. DTR low beendet die Sitzung, kurz danach verlässt die Firmware
//    den Bridge-Modus von selbst.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_libserialport/flutter_libserialport.dart';

import 'channel.dart';
import 'rpc.dart';

const espressifVid = 0x303A, usjPid = 0x1001;
const bridgeVid = 0x0483, bridgePid = 0x5740;

enum PortRole { bridge, console }

class FoundPort {
  final String path;
  final PortRole role;
  final String description;
  const FoundPort(this.path, this.role, this.description);
  String get label => '$path (${role == PortRole.bridge ? 'RPC-Bridge' : 'Konsole/Flashen'})';
}

List<FoundPort> findPorts() {
  final out = <FoundPort>[];
  List<String> names;
  try {
    names = SerialPort.availablePorts;
  } catch (_) {
    return out;
  }
  for (final name in names) {
    if (Platform.isMacOS && name.startsWith('/dev/tty.')) continue; // macOS listet jeden Port doppelt
    SerialPort? p;
    try {
      p = SerialPort(name);
      final vid = p.vendorId, pid = p.productId;
      if (vid == bridgeVid && pid == bridgePid) {
        out.add(FoundPort(name, PortRole.bridge, p.description ?? ''));
      } else if (vid == espressifVid && pid == usjPid) {
        out.add(FoundPort(name, PortRole.console, p.description ?? ''));
      }
    } catch (_) {
    } finally {
      p?.dispose();
    }
  }
  return out;
}

FoundPort? findBridge() => findPorts().where((p) => p.role == PortRole.bridge).firstOrNull;
FoundPort? findConsole() => findPorts().where((p) => p.role == PortRole.console).firstOrNull;

/// Schickt „qflipper“ an die USJ-Konsole. RTS bleibt aus (RTS = EN → Reset).
Future<String> sendWakeup(String path) async {
  final ch = await ByteChannel.open(path, dtr: true, rts: false);
  final buf = ChannelBuffer(ch);
  try {
    ch.write(ascii.encode('\r\nqflipper\r\n'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return String.fromCharCodes(buf.take()).trim();
  } finally {
    await buf.dispose();
    await ch.close();
  }
}

final _prompt = ascii.encode('>: ');
final _rpcStart = ascii.encode('start_rpc_session\r');

/// Öffnet die Bridge (Pfad oder socket://host:port) und startet die RPC-Sitzung.
Future<RpcClient> openRpc(String target, {Duration timeout = const Duration(seconds: 5)}) async {
  final ch = await ByteChannel.open(target, baud: 230400, dtr: true, rts: false);
  final buf = ChannelBuffer(ch);
  try {
    try {
      await buf.readUntil(_prompt, const Duration(milliseconds: 1500));
    } on TimeoutException {
      ch.write([13]); // Prompt verpasst → neu anfordern
      await buf.readUntil(_prompt, timeout);
    }
    buf.clear();
    ch.write(_rpcStart);
    await buf.readUntil([..._rpcStart, 10], timeout);
    final rest = buf.take();
    final rpc = RpcClient(ch, initial: rest);
    await buf.dispose();
    return rpc;
  } catch (_) {
    await buf.dispose();
    await ch.close();
    rethrow;
  }
}

class ConnectException implements Exception {
  final String message;
  const ConnectException(this.message);
  @override
  String toString() => message;
}

/// Sucht das Gerät, weckt es bei Bedarf in den Bridge-Modus und verbindet.
Future<RpcClient> connectDevice({
  Duration wait = const Duration(seconds: 12),
  bool wake = true,
  void Function(String)? status,
}) async {
  final end = DateTime.now().add(wait);
  final woke = <String>{};
  while (true) {
    final bridge = findBridge();
    if (bridge != null) {
      status?.call('Verbinde mit ${bridge.path} …');
      Object? last;
      for (var i = 0; i < 4; i++) {
        try {
          return await openRpc(bridge.path);
        } catch (e) {
          last = e;
          await Future<void>.delayed(const Duration(milliseconds: 800)); // CDC braucht nach dem Umschalten etwas
        }
      }
      throw ConnectException('Bridge gefunden, aber keine RPC-Sitzung: $last');
    }
    final console = findConsole();
    if (console != null && wake && !woke.contains(console.path)) {
      status?.call('Gerät auf ${console.path} gefunden – schalte in den RPC-Modus …');
      try {
        await sendWakeup(console.path);
        woke.add(console.path);
      } catch (e) {
        throw ConnectException('${console.path} ist belegt (serieller Monitor offen?): $e');
      }
    }
    if (DateTime.now().isAfter(end)) {
      if (console != null) {
        throw const ConnectException('Gerät gefunden, aber es wechselt nicht in den RPC-Modus. Firmware zu alt? '
            'Dann einmal unter „Firmware“ komplett flashen oder im Sperrmenü „Enable qFlipper“ wählen.');
      }
      throw const ConnectException('Kein Gerät gefunden. USB-Kabel (mit Datenleitungen) prüfen.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

Uint8List asciiBytes(String s) => Uint8List.fromList(ascii.encode(s));
