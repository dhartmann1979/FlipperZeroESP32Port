import 'dart:async';
import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:port_studio/device/channel.dart';
import 'package:port_studio/firmware/esp_flasher.dart';
import 'package:port_studio/firmware/image.dart';

/// Simuliert den ROM-Bootloader eines ESP32-S3 (nur die Befehle, die der Flasher nutzt).
class FakeRom implements ByteChannel {
  final _out = StreamController<Uint8List>.broadcast();
  final _slip = SlipDecoder();
  final flash = Uint8List(16 * 1024 * 1024)..fillRange(0, 16 * 1024 * 1024, 0xAB);
  bool inDownloadMode;
  final ops = <int>[];
  final signals = <String>[];
  int _deflOffset = 0;
  final _comp = BytesBuilder();
  int corruptBlock = -1;

  FakeRom({this.inDownloadMode = false});

  @override
  String get name => 'fake';
  @override
  bool get isOpen => true;
  @override
  Stream<Uint8List> get input => _out.stream;
  @override
  Future<void> close() async {}

  bool _dtr = false, _rts = false;
  @override
  void setSignals({bool? dtr, bool? rts}) {
    final wasReset = _rts && !_dtr;
    _dtr = dtr ?? _dtr;
    _rts = rts ?? _rts;
    signals.add('dtr=$_dtr rts=$_rts');
    // Reset losgelassen, während DTR (IO0) zuvor gesetzt war → Download-Modus
    if (wasReset && !_rts) inDownloadMode = signals.any((s) => s.startsWith('dtr=true'));
  }

  void _reply(int op, List<int> data, {int value = 0, bool ok = true}) {
    final body = [...data, ok ? 0 : 1, ok ? 0 : 0x05, 0, 0];
    final pkt = Uint8List(8 + body.length);
    final bd = ByteData.sublistView(pkt);
    pkt[0] = 1;
    pkt[1] = op;
    bd.setUint16(2, body.length, Endian.little);
    bd.setUint32(4, value, Endian.little);
    pkt.setAll(8, body);
    scheduleMicrotask(() => _out.add(slipEncode(pkt)));
  }

  @override
  void write(List<int> data) {
    for (final pkt in _slip.feed(data)) {
      if (!inDownloadMode) continue; // läuft noch die Firmware → keine Antwort
      final op = pkt[1];
      ops.add(op);
      final bd = ByteData.sublistView(pkt);
      final body = Uint8List.sublistView(pkt, 8);
      final bbd = ByteData.sublistView(body);
      switch (op) {
        case Op.sync:
          for (var i = 0; i < 3; i++) {
            _reply(op, []);
          }
        case Op.getSecurityInfo:
          final d = ByteData(20)..setUint32(12, 9, Endian.little);
          _reply(op, d.buffer.asUint8List());
        case Op.spiAttach || Op.spiSetParams:
          _reply(op, []);
        case Op.flashDeflBegin:
          _deflOffset = bbd.getUint32(12, Endian.little);
          final size = bbd.getUint32(0, Endian.little);
          flash.fillRange(_deflOffset, _deflOffset + size, 0xFF);
          _comp.clear();
          _reply(op, []);
        case Op.flashDeflData:
          final len = bbd.getUint32(0, Endian.little), seq = bbd.getUint32(4, Endian.little);
          final block = body.sublist(16, 16 + len);
          final chkOk = espChecksum(block) == bd.getUint32(4, Endian.little);
          if (seq == corruptBlock) {
            corruptBlock = -1;
            _reply(op, [], ok: false);
            break;
          }
          if (chkOk) _comp.add(block);
          _reply(op, [], ok: chkOk);
        case Op.spiFlashMd5:
          final addr = bbd.getUint32(0, Endian.little), size = bbd.getUint32(4, Endian.little);
          final raw = ZLibCodec().decode(_comp.toBytes());
          flash.setAll(_deflOffset, raw);
          _reply(op, ascii.encode(md5.convert(flash.sublist(addr, addr + size)).toString()));
        case Op.flashDeflEnd:
          _reply(op, []);
        default:
          _reply(op, [], ok: false);
      }
    }
  }
}

Uint8List fakeApp(String version) {
  final d = Uint8List(200000);
  for (var i = 0; i < d.length; i++) {
    d[i] = (i * 31 + i ~/ 7) & 0xFF;
  }
  d[0] = 0xE9;
  ByteData.sublistView(d)
    ..setUint16(12, 9, Endian.little)
    ..setUint32(32, appDescMagic, Endian.little);
  d.setAll(48, ascii.encode(version).followedBy(List.filled(32 - version.length, 0)));
  d.setAll(80, ascii.encode(projectName).followedBy(List.filled(32 - projectName.length, 0)));
  return d;
}

Uint8List fakeBootloader() {
  final d = Uint8List(20000);
  d[0] = 0xE9;
  d[3] = 0x40; // 16 MB
  ByteData.sublistView(d).setUint16(12, 9, Endian.little);
  return d;
}

Uint8List partitionTable() {
  final rows = [('nvs', 1, 2, 0x9000, 0x6000), ('ota_0', 0, 0x10, 0x10000, 0x5F0000), ('ota_1', 0, 0x11, 0x600000, 0x5F0000),
    ('otadata', 1, 0, 0xBF0000, 0x2000)];
  final b = BytesBuilder();
  for (final (label, t, s, off, size) in rows) {
    final e = ByteData(32)
      ..setUint16(0, 0x50AA, Endian.little)
      ..setUint8(2, t)
      ..setUint8(3, s)
      ..setUint32(4, off, Endian.little)
      ..setUint32(8, size, Endian.little);
    final bytes = e.buffer.asUint8List();
    bytes.setAll(12, ascii.encode(label));
    b.add(bytes);
  }
  b.add([0xEB, 0xEB, ...List.filled(30, 0xFF)]);
  return b.toBytes();
}

void main() {
  test('SLIP hin und zurück', () {
    final data = [1, 0xC0, 2, 0xDB, 3];
    final enc = slipEncode(data);
    expect(enc.where((b) => b == 0xC0).length, 2);
    final dec = SlipDecoder();
    final out = <Uint8List>[];
    for (final b in [...enc, ...enc]) {
      out.addAll(dec.feed([b]));
    }
    expect(out, [data, data]);
  });

  test('Image- und Partitionsprüfung', () {
    final img = checkFirmware(fakeApp('2.1.0'));
    expect(img.version, '2.1.0');
    expect(img.chip, 'esp32s3');
    expect(() => checkFirmware(fakeBootloader()), throwsA(isA<ImageError>()));
    final plan = planFullFlash(fakeBootloader(), partitionTable(), fakeApp('2.1.0'));
    expect(plan.map((r) => (r.offset, r.name)).toList(),
        [(0, 'bootloader.bin'), (0x8000, 'partition-table.bin'), (0x10000, 'furi_esp32.bin'), (0xBF0000, 'otadata (leer)')]);
    expect(flashSizeFromHeader(fakeBootloader()), 16 * 1024 * 1024);
  });

  test('Komplett flashen gegen simulierten ROM (mit Reset und Blockfehler)', () async {
    final rom = FakeRom()..corruptBlock = 2;
    final f = EspRomFlasher(rom);
    final regions = planFullFlash(fakeBootloader(), partitionTable(), fakeApp('2.1.0'));
    var last = 0;
    await f.flash(regions, flashSize: 16 << 20, progress: (d, t) => last = d);
    await f.dispose();
    for (final r in regions) {
      expect(rom.flash.sublist(r.offset, r.offset + r.data.length), r.data, reason: r.name);
    }
    expect(last, regions.fold<int>(0, (s, r) => s + r.data.length));
    expect(rom.ops.first, Op.sync);
    expect(rom.signals.last, 'dtr=false rts=false'); // Hard-Reset beendet
  });
}
