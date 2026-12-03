// Prüfung von ESP-IDF-Images und Partitionstabellen vor dem Flashen.

import 'dart:convert';
import 'dart:typed_data';

const imageMagic = 0xE9;
const appDescMagic = 0xABCD5432;
const projectName = 'furi_esp32';

/// esp_chip_id_t (esp_app_format.h)
const chipIds = {0: 'esp32', 2: 'esp32s2', 5: 'esp32c3', 9: 'esp32s3', 12: 'esp32c2', 13: 'esp32c6', 16: 'esp32h2', 18: 'esp32p4'};

class ImageError implements Exception {
  final String message;
  const ImageError(this.message);
  @override
  String toString() => message;
}

String _cstr(Uint8List d, int from, int to) {
  final s = d.sublist(from, to);
  final z = s.indexOf(0);
  return utf8.decode(z >= 0 ? s.sublist(0, z) : s, allowMalformed: true);
}

class AppImage {
  final String chip, version, project, buildDate, idfVersion;
  final int size;
  const AppImage(this.chip, this.version, this.project, this.buildDate, this.idfVersion, this.size);
}

AppImage parseAppImage(Uint8List d) {
  if (d.length < 256) throw const ImageError('Datei zu klein für ein ESP32-Image');
  if (d[0] != imageMagic) throw const ImageError('Kein ESP32-Image (falsches Magic-Byte)');
  final bd = ByteData.sublistView(d);
  final chipId = bd.getUint16(12, Endian.little);
  if (bd.getUint32(32, Endian.little) != appDescMagic) {
    throw const ImageError('Image ohne App-Beschreibung – ist das ein Bootloader statt furi_esp32.bin?');
  }
  return AppImage(chipIds[chipId] ?? 'unbekannt ($chipId)', _cstr(d, 48, 80), _cstr(d, 80, 112),
      '${_cstr(d, 128, 144)} ${_cstr(d, 112, 128)}'.trim(), _cstr(d, 144, 176), d.length);
}

AppImage checkFirmware(Uint8List d, {String chip = 'esp32s3'}) {
  final img = parseAppImage(d);
  if (img.chip != chip) throw ImageError('Image ist für ${img.chip}, das Gerät ist ein $chip');
  if (img.project != projectName) throw ImageError('Image ist „${img.project}“, keine Port-Firmware ($projectName)');
  return img;
}

void checkBootloader(Uint8List d, {String chip = 'esp32s3'}) {
  if (d.length < 24 || d[0] != imageMagic) throw const ImageError('bootloader.bin ist kein ESP32-Image');
  final c = chipIds[ByteData.sublistView(d).getUint16(12, Endian.little)];
  if (c != chip) throw ImageError('Bootloader ist für $c, erwartet $chip');
}

/// Flash-Größe aus dem Image-Header (Byte 3, oberes Nibble) in Byte.
int flashSizeFromHeader(Uint8List d) {
  const sizes = [1, 2, 4, 8, 16, 32, 64, 128];
  final code = d.length > 3 ? d[3] >> 4 : 4;
  return (code < sizes.length ? sizes[code] : 16) * 1024 * 1024;
}

class Partition {
  final String label;
  final int type, subtype, offset, size;
  const Partition(this.label, this.type, this.subtype, this.offset, this.size);
}

List<Partition> parsePartitionTable(Uint8List d) {
  final bd = ByteData.sublistView(d);
  final out = <Partition>[];
  for (var off = 0; off + 32 <= d.length && off < 0xC00; off += 32) {
    final magic = bd.getUint16(off, Endian.little);
    if (magic == 0xEBEB || magic == 0xFFFF) break;
    if (magic != 0x50AA) throw const ImageError('Ungültige Partitionstabelle');
    out.add(Partition(_cstr(d, off + 12, off + 28), d[off + 2], d[off + 3], bd.getUint32(off + 4, Endian.little),
        bd.getUint32(off + 8, Endian.little)));
  }
  if (out.isEmpty) throw const ImageError('Partitionstabelle ist leer');
  return out;
}

Partition? findOtadata(List<Partition> p) => p.where((e) => e.type == 1 && e.subtype == 0).firstOrNull;
Partition? findFirstApp(List<Partition> p) => p.where((e) => e.type == 0).firstOrNull;

class FlashRegion {
  final int offset;
  final Uint8List data;
  final String name;
  const FlashRegion(this.offset, this.data, this.name);
}

/// Bootloader + Partitionstabelle + Firmware (+ leeres otadata) prüfen und in Schreibreihenfolge bringen.
List<FlashRegion> planFullFlash(Uint8List bootloader, Uint8List partitions, Uint8List firmware, {String chip = 'esp32s3'}) {
  checkBootloader(bootloader, chip: chip);
  checkFirmware(firmware, chip: chip);
  final parts = parsePartitionTable(partitions);
  final app = findFirstApp(parts) ?? (throw const ImageError('Partitionstabelle ohne App-Partition'));
  if (firmware.length > app.size) throw const ImageError('Firmware ist größer als die App-Partition');
  final plan = [
    FlashRegion(0x0, bootloader, 'bootloader.bin'),
    FlashRegion(0x8000, partitions, 'partition-table.bin'),
    FlashRegion(app.offset, firmware, 'furi_esp32.bin'),
  ];
  final ota = findOtadata(parts);
  // otadata leeren → Bootloader startet sicher von der ersten App-Partition
  if (ota != null) plan.add(FlashRegion(ota.offset, Uint8List(ota.size)..fillRange(0, ota.size, 0xFF), 'otadata (leer)'));
  return plan;
}
