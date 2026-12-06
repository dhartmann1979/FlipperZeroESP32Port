// Komfort-API über dem RPC-Client: Speicher, System, Apps, Bildschirm.

import 'dart:async';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../proto/flipper.pb.dart';
import '../proto/gui.pb.dart' as gui;
import '../proto/storage.pb.dart' as st;
import '../proto/system.pb.dart' as sys;
import '../proto/application.pb.dart' as app;
import 'rpc.dart';

const chunkSize = 512; // PB_Storage.File.data max_size
const updateDir = '/ext/update';
const updateImage = '$updateDir/furi_esp32.bin';

typedef Progress = void Function(int done, int total);

final pp = p.posix;

class Entry {
  final String name;
  final bool isDir;
  final int size;
  final String md5;
  const Entry(this.name, this.isDir, [this.size = 0, this.md5 = '']);
  static Entry fromPb(st.File f) => Entry(f.name, f.type == st.File_FileType.DIR, f.size, f.md5sum);
}

class Device {
  final RpcClient rpc;
  Map<String, String> _info = {};
  Device(this.rpc);

  Future<void> close() => rpc.close();
  bool get isOpen => rpc.isOpen;

  // ── System ──────────────────────────────────────────────────────────
  Future<bool> ping() async {
    final data = [0x65, 0x73, 0x70];
    final r = await rpc.call1((m) => m.systemPingRequest = sys.PingRequest(data: data),
        timeout: const Duration(seconds: 3), what: 'Ping');
    return r.systemPingResponse.data.length == data.length;
  }

  Map<String, String> get info => _info;

  Future<Map<String, String>> deviceInfo({bool refresh = false}) async {
    if (_info.isNotEmpty && !refresh) return _info;
    final out = <String, String>{};
    await for (final m in rpc.stream([(m) => m.systemDeviceInfoRequest = sys.DeviceInfoRequest()], what: 'Geräteinfo')) {
      final r = m.systemDeviceInfoResponse;
      if (r.key.isNotEmpty) out[r.key] = r.value;
    }
    return _info = out;
  }

  Future<Map<String, String>> powerInfo() async {
    final out = <String, String>{};
    await for (final m in rpc.stream([(m) => m.systemPowerInfoRequest = sys.PowerInfoRequest()], what: 'Akku')) {
      final r = m.systemPowerInfoResponse;
      if (r.key.isNotEmpty) out[r.key] = r.value;
    }
    return out;
  }

  String get firmwareVersion => _info['firmware_esp32_version'] ?? '';
  String get firmwareName => _info['firmware_esp32_name'] ?? '';
  String get board => _info['firmware_esp32_board'] ?? '';
  bool get hasOta => ['1', 'yes', 'true'].contains(_info['firmware_esp32_ota']);

  /// Grund des letzten Neustarts (ab Firmware 2.0.0-dh2) und ggf. Absturzinfo.
  String get resetReason => _info['firmware_esp32_reset_reason'] ?? '';
  String get lastCrash => _info['firmware_esp32_crash'] ?? '';

  void reboot([String mode = 'os']) {
    final rm = switch (mode) {
      'dfu' => sys.RebootRequest_RebootMode.DFU, // ROM-Download-Modus → Flashen
      'update' => sys.RebootRequest_RebootMode.UPDATE,
      _ => sys.RebootRequest_RebootMode.OS,
    };
    rpc.sendNoReply((m) => m.systemRebootRequest = sys.RebootRequest(mode: rm));
  }

  Future<void> setDateTimeNow() async {
    final n = DateTime.now();
    await rpc.call((m) => m.systemSetDatetimeRequest = sys.SetDateTimeRequest(
        datetime: sys.DateTime(
            year: n.year, month: n.month, day: n.day, hour: n.hour, minute: n.minute, second: n.second, weekday: n.weekday)),
        what: 'Uhrzeit');
  }

  // ── Speicher ────────────────────────────────────────────────────────
  Future<(int total, int free)> storageInfo([String path = '/ext']) async {
    final r = await rpc.call1((m) => m.storageInfoRequest = st.InfoRequest(path: path), what: 'Speicherinfo');
    return (r.storageInfoResponse.totalSpace.toInt(), r.storageInfoResponse.freeSpace.toInt());
  }

  Future<List<Entry>> list(String path, {bool md5 = false}) async {
    final out = <Entry>[];
    await for (final m in rpc.stream([(m) => m.storageListRequest = st.ListRequest(path: path, includeMd5: md5)],
        timeout: Duration(seconds: md5 ? 60 : 10), what: 'Liste $path')) {
      out.addAll(m.storageListResponse.file.map(Entry.fromPb));
    }
    out.sort((a, b) => a.isDir != b.isDir ? (a.isDir ? -1 : 1) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  Future<Entry?> stat(String path) async {
    try {
      final r = await rpc.call1((m) => m.storageStatRequest = st.StatRequest(path: path), what: 'Stat $path');
      final f = r.storageStatResponse.file;
      return Entry(pp.basename(path), f.type == st.File_FileType.DIR, f.size);
    } on RpcError catch (e) {
      if (e.status == CommandStatus.ERROR_STORAGE_NOT_EXIST || e.status == CommandStatus.ERROR_STORAGE_INVALID_NAME) {
        return null;
      }
      rethrow;
    }
  }

  Future<String> md5(String path) async {
    final r = await rpc.call1((m) => m.storageMd5sumRequest = st.Md5sumRequest(path: path),
        timeout: const Duration(seconds: 60), what: 'MD5 $path');
    return r.storageMd5sumResponse.md5sum;
  }

  Future<void> mkdir(String path) async {
    try {
      await rpc.call((m) => m.storageMkdirRequest = st.MkdirRequest(path: path), what: 'Ordner $path');
    } on RpcError catch (e) {
      if (e.status != CommandStatus.ERROR_STORAGE_EXIST) rethrow;
    }
  }

  /// Wie mkdir -p (ab /ext bzw. /int).
  Future<void> makedirs(String path) async {
    final parts = path.split('/').where((s) => s.isNotEmpty).toList();
    var cur = '';
    for (var i = 0; i < parts.length; i++) {
      cur += '/${parts[i]}';
      if (i == 0) continue;
      await mkdir(cur);
    }
  }

  Future<void> delete(String path, {bool recursive = false}) => rpc.call(
      (m) => m.storageDeleteRequest = st.DeleteRequest(path: path, recursive: recursive),
      timeout: const Duration(seconds: 120),
      what: 'Löschen $path');

  Future<void> rename(String from, String to) =>
      rpc.call((m) => m.storageRenameRequest = st.RenameRequest(oldPath: from, newPath: to), what: 'Umbenennen');

  Future<Uint8List> read(String path, {Progress? progress, int total = 0}) async {
    if (progress != null && total == 0) total = (await stat(path))?.size ?? 0;
    final out = BytesBuilder(copy: false);
    await for (final m in rpc.stream([(m) => m.storageReadRequest = st.ReadRequest(path: path)],
        timeout: const Duration(seconds: 30), what: 'Lesen $path')) {
      out.add(m.storageReadResponse.file.data);
      progress?.call(out.length, total);
    }
    return out.takeBytes();
  }

  Future<void> write(String path, List<int> data, {Progress? progress}) async {
    final total = data.length;
    Iterable<void Function(Main)> parts() sync* {
      if (total == 0) {
        yield (m) => m.storageWriteRequest = st.WriteRequest(path: path);
        return;
      }
      for (var off = 0; off < total; off += chunkSize) {
        final end = off + chunkSize > total ? total : off + chunkSize;
        final chunk = data.sublist(off, end);
        yield (m) {
          m.storageWriteRequest = st.WriteRequest(path: path, file: st.File(data: chunk));
          progress?.call(end, total);
        };
      }
    }

    await rpc.stream(parts(), timeout: const Duration(seconds: 60), what: 'Schreiben $path').drain<void>();
  }

  /// Lädt nur hoch, wenn Größe oder MD5 abweichen. true = übertragen.
  Future<bool> uploadIfChanged(List<int> data, String remote, {Progress? progress}) async {
    final s = await stat(remote);
    if (s != null && !s.isDir && s.size == data.length && await md5(remote) == md5Hex(data)) return false;
    await makedirs(pp.dirname(remote));
    await write(remote, data, progress: progress);
    return true;
  }

  Stream<(String dir, List<Entry> dirs, List<Entry> files)> walk(String path, {bool md5 = false}) async* {
    final entries = await list(path, md5: md5);
    final dirs = entries.where((e) => e.isDir).toList();
    yield (path, dirs, entries.where((e) => !e.isDir).toList());
    for (final d in dirs) {
      yield* walk(pp.join(path, d.name), md5: md5);
    }
  }

  Future<int> downloadTree(String remote, String local, {void Function(String)? status, bool Function()? cancelled}) async {
    var n = 0;
    await for (final (dir, _, files) in walk(remote)) {
      final rel = pp.relative(dir, from: remote);
      final target = rel == '.' ? local : p.join(local, p.joinAll(rel.split('/')));
      await io.Directory(target).create(recursive: true);
      for (final f in files) {
        if (cancelled?.call() ?? false) return n;
        status?.call(pp.join(dir, f.name));
        await io.File(p.join(target, f.name)).writeAsBytes(await read(pp.join(dir, f.name)));
        n++;
      }
    }
    return n;
  }

  // ── OTA-Update ──────────────────────────────────────────────────────
  /// Lädt furi_esp32.bin nach /ext/update und startet den Updater auf dem Gerät (es startet danach neu).
  Future<void> startOtaUpdate(List<int> image, {Progress? progress}) async {
    await makedirs(updateDir);
    await uploadIfChanged(image, updateImage, progress: progress);
    final r = await rpc.call1((m) => m.systemUpdateRequest = sys.UpdateRequest(updateManifest: updateImage),
        what: 'Update vorbereiten');
    final code = r.systemUpdateResponse.code;
    if (code != sys.UpdateResponse_UpdateResultCode.OK) {
      throw RpcError(CommandStatus.ERROR, 'Update abgelehnt (${code.name})');
    }
    reboot('update');
  }

  // ── Apps ────────────────────────────────────────────────────────────
  Future<void> appStart(String nameOrPath, [String args = '']) =>
      rpc.call((m) => m.appStartRequest = app.StartRequest(name: nameOrPath, args: args), what: 'App starten');

  // ── Bildschirm ──────────────────────────────────────────────────────
  Future<void> screenStart(void Function(Uint8List frame) onFrame) async {
    rpc.onUnsolicited = (m) {
      if (m.whichContent() == Main_Content.guiScreenFrame) onFrame(Uint8List.fromList(m.guiScreenFrame.data));
    };
    try {
      await rpc.call((m) => m.guiStartScreenStreamRequest = gui.StartScreenStreamRequest(), what: 'Bildschirm');
    } on RpcError catch (e) {
      // Läuft schon (z. B. nach einem Neuaufbau der Sitzung) – die Bilder kommen trotzdem.
      if (e.status != CommandStatus.ERROR_VIRTUAL_DISPLAY_ALREADY_STARTED) {
        rpc.onUnsolicited = null;
        rethrow;
      }
    } catch (_) {
      rpc.onUnsolicited = null;
      rethrow;
    }
  }

  Future<void> screenStop() async {
    try {
      await rpc.call((m) => m.guiStopScreenStreamRequest = gui.StopScreenStreamRequest(), what: 'Bildschirm');
    } finally {
      rpc.onUnsolicited = null;
    }
  }

  /// key: up/down/left/right/ok/back; long = langer Druck. Sendet die vollständige Sequenz.
  Future<void> sendInput(String key, {bool long = false}) async {
    final k = gui.InputKey.values.firstWhere((v) => v.name == key.toUpperCase());
    final seq = long
        ? [gui.InputType.PRESS, gui.InputType.LONG, gui.InputType.RELEASE]
        : [gui.InputType.PRESS, gui.InputType.SHORT, gui.InputType.RELEASE];
    for (final t in seq) {
      await rpc.call((m) => m.guiSendInputEventRequest = gui.SendInputEventRequest(key: k, type: t), what: 'Taste');
    }
  }
}

String md5Hex(List<int> data) => md5.convert(data).toString();

/// Flipper-Framebuffer (u8g2-Seiten: je Byte 8 Pixel senkrecht) → Zeilen.
List<List<bool>> frameToRows(List<int> data, {int width = 128, int height = 64}) {
  final rows = List.generate(height, (_) => List.filled(width, false));
  for (var page = 0; page < height ~/ 8; page++) {
    for (var x = 0; x < width; x++) {
      final idx = page * width + x;
      if (idx >= data.length) return rows;
      final b = data[idx];
      for (var bit = 0; bit < 8; bit++) {
        rows[page * 8 + bit][x] = (b >> bit) & 1 == 1;
      }
    }
  }
  return rows;
}
