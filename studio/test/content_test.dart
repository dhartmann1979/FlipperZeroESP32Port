import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:port_studio/content/sd_content.dart';
import 'package:port_studio/ui/pages/apps_page.dart';

/// Minimales ELF32 mit .fapmeta-Sektion (wie tools/portstudio/tests).
Uint8List fakeFap(String name, {int appVersion = 3}) {
  final meta = BytesBuilder()
    ..add((ByteData(20)
          ..setUint32(0, 0x52474448, Endian.little)
          ..setUint32(4, 1, Endian.little)
          ..setUint16(8, 1, Endian.little)
          ..setUint16(10, 87, Endian.little)
          ..setUint16(14, 16384, Endian.little)
          ..setUint32(16, appVersion, Endian.little))
        .buffer
        .asUint8List())
    ..add(Uint8List(32)..setAll(0, utf8.encode(name)))
    ..addByte(1)
    ..add(Uint8List(32)..setAll(1, [0x01, 0x00]));
  final m = meta.toBytes();
  final shstr = ascii.encode('\x00.fapmeta\x00.shstrtab\x00');
  const metaOff = 52;
  final strOff = metaOff + m.length;
  final shOff = (strOff + shstr.length + 3) & ~3;
  final out = Uint8List(shOff + 3 * 40);
  final bd = ByteData.sublistView(out);
  out.setAll(0, [0x7F, 0x45, 0x4C, 0x46, 1, 1]);
  bd.setUint32(0x20, shOff, Endian.little);
  bd.setUint16(0x2E, 40, Endian.little);
  bd.setUint16(0x30, 3, Endian.little);
  bd.setUint16(0x32, 2, Endian.little);
  out.setAll(metaOff, m);
  out.setAll(strOff, shstr);
  void sh(int i, int name, int off, int size) {
    bd.setUint32(shOff + i * 40, name, Endian.little);
    bd.setUint32(shOff + i * 40 + 16, off, Endian.little);
    bd.setUint32(shOff + i * 40 + 20, size, Endian.little);
  }

  sh(1, 1, metaOff, m.length);
  sh(2, 10, strOff, shstr.length);
  return out;
}

void main() {
  test('FAP-Manifest mit Name, Version, API und Symbol', () {
    final a = AppInfo.fromBytes(fakeFap('Snake'), 'apps/Games/snake.fap');
    expect(a.name, 'Snake');
    expect(a.appVersion, 3);
    expect(a.api, '87.1');
    expect(a.category, 'Games');
    expect(a.appid, 'snake');
    expect(a.icon![0][0], isTrue);
    expect(a.icon![0][1], isFalse);
  });

  test('sdcard.zip mit Oberordner wird entpackt wie die Karte', () {
    final arc = Archive()
      ..add(ArchiveFile.bytes('sdcard/apps/Games/snake.fap', fakeFap('Snake')))
      ..add(ArchiveFile.bytes('sdcard/apps_assets/snake/level.txt', utf8.encode('1')))
      ..add(ArchiveFile.bytes('sdcard/.DS_Store', [0]));
    final b = SdBundle.fromZip(Uint8List.fromList(ZipEncoder().encode(arc)));
    expect(b.files.keys.toSet(), {'apps/Games/snake.fap', 'apps_assets/snake/level.txt'});
    expect(b.apps().single.name, 'Snake');
    expect(b.assetsFor('snake').single.path, 'apps_assets/snake/level.txt');
  });

  test('Katalog gegen Gerät: Status je App', () {
    const cat = [
      AppInfo('apps/A/a.fap', 'A', size: 10, md5: 'x'),
      AppInfo('apps/A/b.fap', 'B', size: 10, md5: 'y'),
      AppInfo('apps/A/c.fap', 'C', size: 10, md5: 'z'),
    ];
    const dev = [
      AppInfo('apps/A/a.fap', 'a', size: 10, md5: 'x'),
      AppInfo('apps/A/b.fap', 'b', size: 12, md5: 'q'),
      AppInfo('apps/M/m.fap', 'm', size: 5),
    ];
    final rows = {for (final r in mergeApps(cat, dev)) r.path: r.state};
    expect(rows, {
      'apps/A/a.fap': AppState.installed,
      'apps/A/b.fap': AppState.update,
      'apps/A/c.fap': AppState.missing,
      'apps/M/m.fap': AppState.deviceOnly,
    });
  });
}
