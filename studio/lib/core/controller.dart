// Zentrale Steuerung: Verbindung, Aufträge mit Fortschritt, Releases, SD-Inhalt, Apps.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../content/sd_content.dart';
import '../device/channel.dart';
import '../device/device.dart';
import '../device/ports.dart';
import '../device/rpc.dart';
import '../firmware/esp_flasher.dart';
import '../firmware/image.dart';
import '../firmware/releases.dart';
import '../theme/n8_theme.dart';
import 'settings.dart';

class Job {
  final String title;
  String text = '';
  double? progress; // null = unbestimmt
  bool cancelled = false;
  Job(this.title);
}

class LogLine {
  final DateTime time;
  final String text;
  final bool error;
  LogLine(this.text, {this.error = false}) : time = DateTime.now();
}

class AppController extends ChangeNotifier {
  final settings = AppSettings();
  Device? device;
  bool connecting = false;
  String connectStatus = '';
  bool holdConnection = false; // z. B. während des Flashens
  Map<String, String> power = {};
  (int, int)? sdSpace;

  Job? job;
  final _jobQueue = <Future<void> Function()>[];
  bool _jobRunning = false;
  final log = <LogLine>[];
  final message = ValueNotifier<String?>(null);
  final frame = ValueNotifier<Uint8List?>(null);
  bool streaming = false;

  List<Release> releases = [];
  Release? release;
  String releasesError = '';
  bool loadingReleases = false;
  Source? _source;

  SdBundle? bundle;
  List<AppInfo> catalog = [];
  List<AppInfo> installed = [];
  bool appsLoading = false;

  Timer? _poll;
  DateTime _lastFrame = DateTime.fromMillisecondsSinceEpoch(0);
  bool _restartingStream = false;

  N8Look get look => N8Look(presetByKey(settings.preset),
      n8Fonts.firstWhere((f) => f.key == settings.font, orElse: () => n8Fonts.first),
      scale: settings.scale, effects: settings.effects);

  Future<void> init() async {
    await settings.load();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
    Future<void>.delayed(const Duration(milliseconds: 300), _tick);
    unawaited(loadReleases());
  }

  @override
  void dispose() {
    _poll?.cancel();
    device?.close();
    super.dispose();
  }

  void changed() => notifyListeners();

  Future<void> saveSettings() async {
    await settings.save();
    notifyListeners();
  }

  void info(String t) {
    log.add(LogLine(t));
    if (log.length > 2000) log.removeRange(0, 500);
    debugPrint(t);
  }

  void say(String t, {bool error = false}) {
    log.add(LogLine(t, error: error));
    message.value = t;
    notifyListeners();
  }

  // ── Aufträge ──────────────────────────────────────────────────────
  /// Führt [fn] nacheinander mit anderen Aufträgen aus (das Gerät kann nur eins zur Zeit).
  Future<T?> run<T>(String title, Future<T> Function(Job job) fn, {bool quiet = false, bool showError = true}) {
    final c = Completer<T?>();
    _jobQueue.add(() async {
      final j = Job(title);
      if (!quiet) {
        job = j;
        notifyListeners();
      }
      try {
        c.complete(await fn(j));
      } catch (e, s) {
        info('$title fehlgeschlagen: $e\n$s');
        if (showError) say('$title: $e', error: true);
        c.complete(null);
      } finally {
        if (!quiet && job == j) job = null;
        notifyListeners();
      }
    });
    _pump();
    return c.future;
  }

  Future<void> _pump() async {
    if (_jobRunning) return;
    _jobRunning = true;
    while (_jobQueue.isNotEmpty) {
      await _jobQueue.removeAt(0)();
    }
    _jobRunning = false;
  }

  void progress(Job j, int done, int total, [String? text]) {
    j.progress = total > 0 ? (done / total).clamp(0, 1).toDouble() : null;
    if (text != null) j.text = text;
    notifyListeners();
  }

  void status(Job j, String text) {
    j.text = text;
    info(text);
    notifyListeners();
  }

  void cancelJob() {
    job?.cancelled = true;
    notifyListeners();
  }

  // ── Verbindung ────────────────────────────────────────────────────
  void _tick() {
    _streamWatchdog();
    if (device != null || connecting || holdConnection || !settings.autoconnect) return;
    if (settings.manualPort.isNotEmpty || findPorts().isNotEmpty) connect(quiet: true);
  }

  Future<void> connect({bool quiet = false}) async {
    if (device != null || connecting) return;
    connecting = true;
    connectStatus = 'Suche Gerät …';
    notifyListeners();
    RpcClient? rpc;
    try {
      rpc = settings.manualPort.isNotEmpty
          ? await openRpc(settings.manualPort)
          : await connectDevice(wake: settings.wake, status: (s) {
              connectStatus = s;
              notifyListeners();
            });
      final dev = Device(rpc);
      await dev.deviceInfo();
      rpc.onClosed = (reason) => _lost(dev, reason);
      device = dev;
      rpc = null; // gehört jetzt dem Gerät
      connectStatus = '';
      info('Verbunden: Firmware ${dev.firmwareVersion} (${dev.board})');
      if (dev.lastCrash.isNotEmpty) {
        say('Das Gerät ist vor dem letzten Start abgestürzt (${dev.resetReason}): ${dev.lastCrash}', error: true);
      } else if (dev.resetReason.isNotEmpty) {
        info('Letzter Neustart des Geräts: ${dev.resetReason}');
      }
      // Live-Bild zuerst: die Aufträge laufen nacheinander, und die App-Liste kann bei vielen Apps dauern.
      if (settings.autostream) unawaited(startStream());
      unawaited(refreshStatus());
      unawaited(refreshInstalled());
    } catch (e) {
      // Halb aufgebaute Verbindung schließen. Sonst blieb der Port offen, der nächste Versuch öffnete ihn
      // ein zweites Mal und beide Leser teilten sich die Bytes – danach kam weder Antwort noch Bild an.
      final r = rpc;
      if (r != null) unawaited(r.close(sendStop: false).catchError((_) {}));
      connectStatus = '$e';
      if (!quiet) say('$e', error: true);
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  void _lost(Device dev, String reason) {
    if (device != dev) return;
    device = null;
    streaming = false;
    frame.value = null;
    sdSpace = null;
    power = {};
    installed = [];
    connectStatus = reason;
    info('Getrennt: $reason');
    notifyListeners();
  }

  Future<void> disconnect([String reason = 'Getrennt']) async {
    final dev = device;
    if (dev == null) return;
    device = null;
    streaming = false;
    frame.value = null;
    dev.rpc.onClosed = null;
    connectStatus = reason;
    notifyListeners();
    await dev.close();
  }

  Future<void> refreshStatus() => run('Status', (j) async {
        final d = device;
        if (d == null) return;
        try {
          sdSpace = await d.storageInfo('/ext');
        } catch (_) {
          sdSpace = null;
        }
        try {
          power = await d.powerInfo();
        } catch (_) {}
      }, quiet: true, showError: false);

  /// Gerät-Auftrag: bricht mit Meldung ab, wenn nichts verbunden ist.
  Future<T?> deviceJob<T>(String title, Future<T> Function(Device d, Job j) fn, {bool quiet = false}) {
    final d = device;
    if (d == null) {
      say('Kein Gerät verbunden.', error: true);
      return Future.value(null);
    }
    return run(title, (j) => fn(d, j), quiet: quiet);
  }

  // ── Bildschirm ────────────────────────────────────────────────────
  Future<void> startStream() async {
    if (streaming || device == null) return;
    streaming = true;
    _lastFrame = DateTime.now();
    notifyListeners();
    final ok = await deviceJob('Live-Bild', (d, j) async {
      await d.screenStart(_onFrame);
      return true;
    }, quiet: true);
    if (ok != true) {
      streaming = false;
      notifyListeners();
    }
  }

  void _onFrame(Uint8List f) {
    _lastFrame = DateTime.now();
    if (!listEquals(frame.value, f)) frame.value = f; // gleiches Bild nicht neu zeichnen
  }

  /// Kommt länger kein Bild, Stream neu anfordern. Die Firmware baut die RPC-Sitzung nach einem Fehler neu auf,
  /// dann läuft der Stream dort nicht mehr. Bei unverändertem Bild schickt sie nichts – ein erneutes Starten ist
  /// harmlos (ALREADY_STARTED).
  void _streamWatchdog() {
    if (!streaming || device == null || _restartingStream || job != null) return;
    if (DateTime.now().difference(_lastFrame) < const Duration(seconds: 6)) return;
    _restartingStream = true;
    _lastFrame = DateTime.now();
    run('Live-Bild', (j) async {
      final d = device;
      if (d != null && streaming) await d.screenStart(_onFrame);
    }, quiet: true, showError: false)
        .whenComplete(() => _restartingStream = false);
  }

  Future<void> stopStream() async {
    if (!streaming) return;
    streaming = false;
    notifyListeners();
    await deviceJob('Live-Bild', (d, j) => d.screenStop(), quiet: true);
  }

  Future<void> press(String key, {bool long = false}) =>
      deviceJob('Taste', (d, j) => d.sendInput(key, long: long), quiet: true);

  // ── Releases / SD-Inhalt ──────────────────────────────────────────
  Future<void> loadReleases() async {
    loadingReleases = true;
    releasesError = '';
    notifyListeners();
    try {
      _source = Source.parse(settings.source);
      final all = await _source!.releases();
      releases = all.where((r) => settings.prerelease || !r.prerelease).toList();
      release = releases.firstOrNull;
      if (release != null && settings.autoCatalog && bundle == null && release!.has(fSdcard)) {
        unawaited(loadBundle());
      }
    } catch (e) {
      releases = [];
      release = null;
      releasesError = '$e';
      info('Releases: $e');
    } finally {
      loadingReleases = false;
      notifyListeners();
    }
  }

  void selectRelease(Release r) {
    release = r;
    notifyListeners();
  }

  Future<Uint8List> fetch(String name, Job j, {Release? from}) {
    final r = from ?? release ?? (throw const SourceError('Kein Release geladen'));
    return (_source ?? Source.parse(settings.source))
        .fetch(r, name, progress: (d, t) => progress(j, d, t, 'Lade $name …'));
  }

  /// SD-Inhalt laden: aus dem Release (path == null), einer .zip oder einem Ordner.
  Future<void> loadBundle([String? path]) async {
    final b = await run('SD-Inhalt laden', (j) async {
      if (path != null) return SdBundle.load(path);
      final r = release ?? (throw const SourceError('Kein Release geladen – Quelle in den Einstellungen prüfen'));
      if (!r.has(fSdcard)) throw SourceError('Release ${r.version} enthält keine sdcard.zip');
      return SdBundle.fromZip(await fetch(fSdcard, j), 'sdcard.zip (${r.version})');
    });
    if (b == null) return;
    bundle = b;
    appsLoading = true;
    notifyListeners();
    await Future<void>.delayed(Duration.zero);
    catalog = b.apps();
    appsLoading = false;
    info('App-Katalog: ${catalog.length} Apps aus ${b.label}');
    notifyListeners();
  }

  /// [md5]: Prüfsummen vom Gerät rechnen lassen (genau, aber bei vielen Apps langsam). Ohne wird über die
  /// Dateigröße verglichen.
  Future<void> refreshInstalled({bool md5 = false}) async {
    final l = await deviceJob('Installierte Apps', (d, j) => installedApps(d, withMd5: md5), quiet: true);
    if (l != null) {
      installed = l;
      notifyListeners();
    }
  }

  // ── Firmware ──────────────────────────────────────────────────────
  Future<bool> otaUpdate(Uint8List image) async {
    final ok = await deviceJob('Firmware-Update', (d, j) async {
      final img = checkFirmware(image);
      if (!d.hasOta) throw const ImageError('Das Gerät hat noch das alte Partitionslayout – bitte einmal „Komplett flashen“.');
      status(j, 'Lade Firmware ${img.version} auf die SD-Karte …');
      await d.startOtaUpdate(image, progress: (a, b) => progress(j, a, b, 'Upload furi_esp32.bin'));
      return true;
    });
    if (ok == true) {
      await disconnect('Update läuft auf dem Gerät …');
      say('Update gestartet – das Gerät flasht sich selbst und startet neu.');
    }
    return ok == true;
  }

  /// Komplett-Flash (Bootloader + Partitionen + Firmware) über den ROM-Bootloader.
  Future<bool> fullFlash(Future<(Uint8List, Uint8List, Uint8List)> Function(Job j) load) async {
    holdConnection = true;
    final dev = device;
    if (dev != null) {
      dev.rpc.onClosed = null;
      device = null;
      streaming = false;
      frame.value = null;
      notifyListeners();
    }
    final ok = await run('Komplett flashen', (j) async {
      final (boot, parts, fw) = await load(j);
      final plan = planFullFlash(boot, parts, fw);
      var console = findConsole();
      var fromDfu = false;
      if (console == null) {
        if (dev == null) throw const FlashError('Kein Gerät gefunden. BOOT-Taste halten und einstecken.');
        status(j, 'Gerät startet in den Download-Modus …');
        dev.reboot('dfu');
        await dev.rpc.close(sendStop: false);
        fromDfu = true;
        final end = DateTime.now().add(const Duration(seconds: 30));
        while ((console = findConsole()) == null) {
          if (DateTime.now().isAfter(end)) {
            throw const FlashError('Kein Download-Port erschienen. BOOT halten, einstecken und erneut versuchen.');
          }
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        await Future<void>.delayed(const Duration(milliseconds: 600));
      } else if (dev != null) {
        await dev.rpc.close(sendStop: false);
      }
      status(j, 'Flashe über ${console!.path} …');
      final ch = await ByteChannel.open(console.path, dtr: false, rts: false);
      final f = EspRomFlasher(ch, status: (s) => status(j, s));
      try {
        await f.flash(plan, flashSize: flashSizeFromHeader(boot), progress: (a, b) => progress(j, a, b), allowReset: true);
      } finally {
        await f.dispose();
        await ch.close();
      }
      info('Komplett-Flash fertig${fromDfu ? ' (über DFU-Neustart)' : ''}');
      return true;
    });
    holdConnection = false;
    notifyListeners();
    if (ok == true) say('Flashen abgeschlossen – das Gerät startet neu.');
    return ok == true;
  }
}
