import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:port_studio/device/device.dart';
import 'package:port_studio/device/ports.dart';
import 'package:port_studio/device/rpc.dart';
import 'package:port_studio/proto/flipper.pb.dart';
import 'package:port_studio/proto/system.pb.dart';

import 'emulator.dart';

void main() {
  test('Varint und Rahmen', () {
    for (final n in [0, 1, 127, 128, 300, 1 << 21, 0xFFFFFFFF]) {
      final e = encodeVarint(n);
      expect(decodeVarint(e), (n, e.length));
    }
    final blob = <int>[];
    for (var i = 1; i <= 3; i++) {
      blob.addAll(frame(Main(commandId: i, systemPingRequest: PingRequest(data: List.filled(300, i)))));
    }
    final dec = FrameDecoder();
    final out = <Main>[];
    for (var i = 0; i < blob.length; i += 7) {
      out.addAll(dec.feed(blob.sublist(i, min(i + 7, blob.length))));
    }
    expect(out.map((m) => m.commandId), [1, 2, 3]);
    expect(out[2].systemPingRequest.data.length, 300);
  });

  test('Decoder übersteht Müll und kaputte Nachrichten', () {
    final dec = FrameDecoder();
    final good1 = frame(Main(commandId: 7, systemPingRequest: PingRequest(data: [1, 2, 3])));
    final good2 = frame(Main(commandId: 8, systemPingRequest: PingRequest(data: [4])));
    // Ein Rahmen mit kaputtem Inhalt, dann gültige Nachrichten: der Decoder muss weiterlaufen.
    final broken = [3, 0x0A, 0xFF, 0xFF];
    final out = dec.feed([...broken, ...good1, ...good2]);
    expect(out.map((m) => m.commandId), [7, 8]);
    expect(dec.badFrames, 1);
    // Unsinnige Länge (> 64 KB) wird byteweise übersprungen statt ewig auf Daten zu warten.
    final dec2 = FrameDecoder();
    expect(dec2.feed([0x80, 0x80, 0x80, 0x80, 0x01]), isEmpty);
    expect(dec2.skippedBytes, greaterThan(0));
  });

  final skip = Emulator.python() == null ? 'Python-Emulator nicht verfügbar' : null;

  group('gegen Emulator', () {
    late Emulator emu;
    late Device dev;
    setUp(() async {
      emu = await Emulator.start();
      dev = Device(await openRpc(emu.url));
      await dev.deviceInfo();
    });
    tearDown(() async {
      await dev.close();
      await emu.stop();
    });

    test('Info und Ping', () async {
      expect(await dev.ping(), isTrue);
      expect(dev.firmwareVersion, '2.0.0');
      expect(dev.board, 'lilygo_t_embed_cc1101');
      expect(dev.hasOta, isTrue);
    });

    test('Schreiben, Lesen, Liste, Löschen', () async {
      final data = Uint8List.fromList(List.generate(512 * 9 + 17, (i) => i * 7 & 0xFF));
      var last = 0;
      await dev.makedirs('/ext/t/deep');
      await dev.write('/ext/t/deep/a.bin', data, progress: (d, t) => last = d);
      expect(last, data.length);
      expect(await dev.read('/ext/t/deep/a.bin'), data);
      expect(await dev.md5('/ext/t/deep/a.bin'), md5Hex(data));
      final l = await dev.list('/ext/t/deep', md5: true);
      expect(l.single.size, data.length);
      expect(l.single.md5, md5Hex(data));
      await dev.rename('/ext/t/deep/a.bin', '/ext/t/deep/b.bin');
      expect(await dev.stat('/ext/t/deep/a.bin'), isNull);
      await expectLater(dev.delete('/ext/t'), throwsA(isA<RpcError>()));
      await dev.delete('/ext/t', recursive: true);
      expect(await dev.stat('/ext/t'), isNull);
    });

    test('Leere Datei und viele Einträge', () async {
      await dev.write('/ext/empty.txt', []);
      expect(await dev.read('/ext/empty.txt'), isEmpty);
      await dev.mkdir('/ext/many');
      for (var i = 0; i < 20; i++) {
        await dev.write('/ext/many/f$i.txt', [i]);
      }
      expect((await dev.list('/ext/many')).length, 20);
    });

    test('uploadIfChanged und Download-Baum', () async {
      expect(await dev.uploadIfChanged([1, 2, 3], '/ext/x/y.bin'), isTrue);
      expect(await dev.uploadIfChanged([1, 2, 3], '/ext/x/y.bin'), isFalse);
      final tmp = await Directory.systemTemp.createTemp();
      expect(await dev.downloadTree('/ext/x', tmp.path), 1);
      expect(File('${tmp.path}/y.bin').readAsBytesSync(), [1, 2, 3]);
      await tmp.delete(recursive: true);
    });

    test('Bildschirm und Tasten', () async {
      final frames = <Uint8List>[];
      await dev.screenStart(frames.add);
      for (var i = 0; i < 50 && frames.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await dev.screenStop();
      final rows = frameToRows(frames.first);
      expect(rows.length, 64);
      expect(rows[0][5] && rows[63][5], isTrue);
      await dev.sendInput('ok');
    });

    test('OTA-Update', () async {
      final img = Uint8List(4096)..[0] = 0xE9;
      await dev.startOtaUpdate(img);
      expect(File('${emu.ext.path}/update/furi_esp32.bin').readAsBytesSync(), img);
    });
  }, skip: skip);
}
