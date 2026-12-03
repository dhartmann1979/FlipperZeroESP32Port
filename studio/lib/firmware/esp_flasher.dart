// Flashen über den ROM-Bootloader des ESP32-S3 (serielles Protokoll wie esptool, ohne Stub, ohne Python).
//
// Ablauf: Download-Modus (USB-Serial/JTAG-Reset oder Neustart per RPC), SYNC, SPI_ATTACH, SPI_SET_PARAMS,
// je Bereich FLASH_DEFL_BEGIN/DATA (zlib-komprimiert), MD5-Vergleich, am Ende Hard-Reset über RTS.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../device/channel.dart';
import 'image.dart';

class FlashError implements Exception {
  final String message;
  const FlashError(this.message);
  @override
  String toString() => message;
}

abstract final class Op {
  static const flashBegin = 0x02, flashData = 0x03, flashEnd = 0x04, readReg = 0x0A, spiSetParams = 0x0B;
  static const spiAttach = 0x0D, sync = 0x08, flashDeflBegin = 0x10, flashDeflData = 0x11, flashDeflEnd = 0x12;
  static const spiFlashMd5 = 0x13, getSecurityInfo = 0x14;
}

const _checksumMagic = 0xEF;
const flashWriteSize = 0x400; // Blockgröße des ROM-Loaders

int espChecksum(List<int> data) {
  var c = _checksumMagic;
  for (final b in data) {
    c ^= b;
  }
  return c;
}

Uint8List slipEncode(List<int> data) {
  final out = BytesBuilder()..addByte(0xC0);
  for (final b in data) {
    if (b == 0xC0) {
      out.add([0xDB, 0xDC]);
    } else if (b == 0xDB) {
      out.add([0xDB, 0xDD]);
    } else {
      out.addByte(b);
    }
  }
  out.addByte(0xC0);
  return out.takeBytes();
}

/// Zerlegt einen Byte-Strom in SLIP-Pakete.
class SlipDecoder {
  final _cur = BytesBuilder();
  bool _in = false, _esc = false;
  List<Uint8List> feed(List<int> data) {
    final out = <Uint8List>[];
    for (final b in data) {
      if (!_in) {
        if (b == 0xC0) _in = true;
        continue;
      }
      if (_esc) {
        _cur.addByte(b == 0xDC ? 0xC0 : (b == 0xDD ? 0xDB : b));
        _esc = false;
      } else if (b == 0xDB) {
        _esc = true;
      } else if (b == 0xC0) {
        if (_cur.length > 0) {
          out.add(_cur.takeBytes());
        }
        // 0xC0 beendet das Paket; ein direkt folgendes 0xC0 beginnt das nächste
      } else {
        _cur.addByte(b);
      }
    }
    return out;
  }
}

class RomResponse {
  final int op, value;
  final Uint8List data;
  const RomResponse(this.op, this.value, this.data);
}

typedef FlashStatus = void Function(String text);
typedef FlashProgress = void Function(int done, int total);

class EspRomFlasher {
  final ByteChannel ch;
  final _slip = SlipDecoder();
  final _queue = <RomResponse>[];
  Completer<void>? _wake;
  late final StreamSubscription<Uint8List> _sub;
  final FlashStatus? status;
  Object? _err;

  EspRomFlasher(this.ch, {this.status}) {
    _sub = ch.input.listen((d) {
      for (final pkt in _slip.feed(d)) {
        if (pkt.length >= 8 && pkt[0] == 0x01) {
          final bd = ByteData.sublistView(pkt);
          final size = bd.getUint16(2, Endian.little);
          final end = 8 + size <= pkt.length ? 8 + size : pkt.length;
          _queue.add(RomResponse(pkt[1], bd.getUint32(4, Endian.little), Uint8List.sublistView(pkt, 8, end)));
        }
      }
      _wake?.complete();
      _wake = null;
    }, onError: (Object e) {
      _err = e;
      _wake?.complete();
      _wake = null;
    });
  }

  Future<void> dispose() => _sub.cancel();

  void _send(int op, List<int> data, [int chk = 0]) {
    final pkt = Uint8List(8 + data.length);
    final bd = ByteData.sublistView(pkt);
    pkt[0] = 0x00;
    pkt[1] = op;
    bd.setUint16(2, data.length, Endian.little);
    bd.setUint32(4, chk, Endian.little);
    pkt.setAll(8, data);
    ch.write(slipEncode(pkt));
  }

  Future<RomResponse> _wait(int op, Duration timeout) async {
    final end = DateTime.now().add(timeout);
    while (true) {
      if (_err != null) throw FlashError('Verbindung verloren: $_err');
      final i = _queue.indexWhere((r) => r.op == op);
      if (i >= 0) {
        final r = _queue.removeAt(i);
        _queue.removeRange(0, i); // ältere, nicht passende Antworten verwerfen
        return r;
      }
      final left = end.difference(DateTime.now());
      if (left.isNegative) throw FlashError('Keine Antwort vom Bootloader (Befehl 0x${op.toRadixString(16)})');
      _wake = Completer<void>();
      await _wake!.future.timeout(left, onTimeout: () {});
    }
  }

  /// Befehl senden, Status prüfen; liefert die Nutzdaten ohne Status-Bytes.
  Future<RomResponse> command(int op, List<int> data,
      {int chk = 0, Duration timeout = const Duration(seconds: 3), int respLen = 0}) async {
    _send(op, data, chk);
    final r = await _wait(op, timeout);
    if (r.data.length < respLen + 2) throw FlashError('Kurze Antwort auf Befehl 0x${op.toRadixString(16)}');
    final st = r.data[respLen], reason = r.data[respLen + 1];
    if (st != 0) throw FlashError('Bootloader meldet Fehler 0x${reason.toRadixString(16)} bei Befehl 0x${op.toRadixString(16)}');
    return RomResponse(r.op, r.value, Uint8List.sublistView(r.data, 0, respLen));
  }

  static Uint8List _u32s(List<int> v) {
    final b = ByteData(v.length * 4);
    for (var i = 0; i < v.length; i++) {
      b.setUint32(i * 4, v[i], Endian.little);
    }
    return b.buffer.asUint8List();
  }

  Future<void> _sleep(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  /// USB-Serial/JTAG: Reset in den Download-Modus (Sequenz wie esptool „usb_reset“).
  Future<void> resetIntoBootloader() async {
    ch.setSignals(rts: false, dtr: false);
    await _sleep(100);
    ch.setSignals(dtr: true, rts: false);
    await _sleep(100);
    ch.setSignals(rts: true);
    ch.setSignals(dtr: false);
    ch.setSignals(rts: true);
    await _sleep(100);
    ch.setSignals(dtr: false, rts: false);
    await _sleep(300);
  }

  Future<bool> _trySync() async {
    final data = [0x07, 0x07, 0x12, 0x20, ...List.filled(32, 0x55)];
    for (var i = 0; i < 6; i++) {
      _queue.clear();
      _send(Op.sync, data);
      try {
        await _wait(Op.sync, const Duration(milliseconds: 300));
        await _sleep(100); // Der ROM antwortet mehrfach auf SYNC – Rest abwarten und verwerfen
        _queue.clear();
        return true;
      } on FlashError {
        continue;
      }
    }
    return false;
  }

  /// Verbindung zum ROM herstellen (erst ohne, dann mit Reset).
  Future<void> connect({bool allowReset = true}) async {
    status?.call('Verbinde mit dem Bootloader …');
    if (await _trySync()) return;
    if (allowReset) {
      for (var attempt = 0; attempt < 3; attempt++) {
        status?.call('Starte Gerät in den Download-Modus …');
        await resetIntoBootloader();
        if (await _trySync()) return;
      }
    }
    throw const FlashError('Bootloader antwortet nicht. BOOT-Taste gedrückt halten, Gerät neu einstecken und erneut versuchen.');
  }

  /// Chip-ID über GET_SECURITY_INFO (ESP32-S3 ROM), null wenn nicht unterstützt.
  Future<int?> chipId() async {
    try {
      final r = await command(Op.getSecurityInfo, [], respLen: 20);
      return ByteData.sublistView(r.data).getUint32(12, Endian.little);
    } on FlashError {
      _queue.clear();
      return null;
    }
  }

  Future<void> attachFlash(int flashSize) async {
    await command(Op.spiAttach, Uint8List(8));
    await command(Op.spiSetParams, _u32s([0, flashSize, 64 * 1024, 4 * 1024, 256, 0xFFFF]));
  }

  Future<void> writeRegion(FlashRegion r, {FlashProgress? progress, int doneBefore = 0, int total = 0}) async {
    final comp = ZLibCodec(level: 9).encode(r.data);
    final blocks = (comp.length + flashWriteSize - 1) ~/ flashWriteSize;
    final eraseSize = ((r.data.length + flashWriteSize - 1) ~/ flashWriteSize) * flashWriteSize;
    final mb = eraseSize / (1024 * 1024);
    status?.call('Lösche 0x${r.offset.toRadixString(16)} (${r.name}) …');
    await command(Op.flashDeflBegin, _u32s([eraseSize, blocks, flashWriteSize, r.offset, 0]),
        timeout: Duration(milliseconds: (10000 + mb * 40000).round()));
    status?.call('Schreibe ${r.name} …');
    for (var seq = 0; seq < blocks; seq++) {
      final from = seq * flashWriteSize;
      final to = from + flashWriteSize < comp.length ? from + flashWriteSize : comp.length;
      final block = comp.sublist(from, to);
      final payload = BytesBuilder()
        ..add(_u32s([block.length, seq, 0, 0]))
        ..add(block);
      FlashError? last;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          await command(Op.flashDeflData, payload.toBytes(), chk: espChecksum(block), timeout: const Duration(seconds: 10));
          last = null;
          break;
        } on FlashError catch (e) {
          last = e;
        }
      }
      if (last != null) throw last;
      progress?.call(doneBefore + (r.data.length * (seq + 1) ~/ blocks), total);
    }
    status?.call('Prüfe ${r.name} …');
    final md5r = await command(Op.spiFlashMd5, _u32s([r.offset, r.data.length, 0, 0]),
        respLen: 32, timeout: Duration(milliseconds: (8000 + mb * 8000).round()));
    final got = ascii.decode(md5r.data).toLowerCase();
    final want = md5.convert(r.data).toString();
    if (got != want) throw FlashError('Prüfsumme von ${r.name} stimmt nicht (Flash $got, Datei $want)');
  }

  /// Hard-Reset über RTS (EN) – startet die neue Firmware.
  Future<void> hardReset() async {
    try {
      await command(Op.flashDeflEnd, _u32s([1]), timeout: const Duration(seconds: 2)); // im Loader bleiben
    } catch (_) {}
    ch.setSignals(dtr: false, rts: true);
    await _sleep(200);
    ch.setSignals(rts: false);
  }

  /// Kompletter Ablauf für [regions].
  Future<void> flash(List<FlashRegion> regions,
      {required int flashSize, FlashProgress? progress, bool allowReset = true, String chip = 'esp32s3'}) async {
    await connect(allowReset: allowReset);
    final id = await chipId();
    if (id != null && chipIds[id] != null && chipIds[id] != chip) {
      throw FlashError('Angeschlossen ist ein ${chipIds[id]}, die Firmware ist für $chip');
    }
    await attachFlash(flashSize);
    final total = regions.fold<int>(0, (s, r) => s + r.data.length);
    var done = 0;
    for (final r in regions) {
      await writeRegion(r, progress: progress, doneBefore: done, total: total);
      done += r.data.length;
    }
    status?.call('Fertig – Gerät startet neu.');
    await hardReset();
  }
}
