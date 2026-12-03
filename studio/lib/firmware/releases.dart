// Bezugsquellen für Firmware und SD-Karten-Inhalt.
//  * GitHub-Releases eines Repos (Standard: der Fork) – Assets aus .github/workflows/release.yml:
//    furi_esp32.bin, bootloader.bin, partition-table.bin, sdcard.zip, version.txt …
//  * Verzeichnis: lokaler Ordner (z. B. build_t_embed) oder URL mit version.txt + Images
//    (z. B. der Upstream-Updateserver).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../version.dart';
import 'image.dart';

const defaultRepo = 'dhartmann1979/FlipperZeroESP32Port';
const upstreamRepo = 'Sor3nt/Flipper-Zero-ESP32-Port';
const upstreamServer = 'https://sor3nt.github.io/release/t-embed/latest';

const fFirmware = 'furi_esp32.bin', fBootloader = 'bootloader.bin', fPartitions = 'partition-table.bin';
const fSdcard = 'sdcard.zip', fVersion = 'version.txt';

class SourceError implements Exception {
  final String message;
  const SourceError(this.message);
  @override
  String toString() => message;
}

class Release {
  final String version, name, notes, date;
  final bool prerelease;
  final Map<String, String> assets; // Dateiname → URL oder Pfad
  final Map<String, String> sha256;
  final Map<String, int> sizes;
  const Release(this.version,
      {this.name = '', this.notes = '', this.date = '', this.prerelease = false, this.assets = const {},
      this.sha256 = const {}, this.sizes = const {}});
  bool has(String n) => assets.containsKey(n);
  bool get canFullFlash => has(fFirmware) && has(fBootloader) && has(fPartitions);
}

typedef DownloadProgress = void Function(int done, int total);

abstract class Source {
  String get label;
  Future<List<Release>> releases();

  Future<Uint8List> fetch(Release r, String name, {DownloadProgress? progress}) async {
    final loc = r.assets[name] ?? (throw SourceError('Release ${r.version} enthält keine Datei $name'));
    final want = r.sha256[name];
    File? cached;
    if (want != null) {
      cached = File(p.join((await _cacheDir()).path, '$want-$name'));
      if (await cached.exists()) return cached.readAsBytes();
    }
    final data = loc.startsWith('http') ? await httpGet(loc, progress: progress, size: r.sizes[name] ?? 0) : await File(loc).readAsBytes();
    if (want != null && sha256.convert(data).toString() != want) {
      throw SourceError('$name: Prüfsumme stimmt nicht – Download beschädigt?');
    }
    await cached?.writeAsBytes(data);
    return data;
  }

  static Source parse(String spec) {
    final s = spec.trim();
    if (s.startsWith('http://') || s.startsWith('https://')) return DirectorySource(s);
    if (s.startsWith('/') || s.startsWith('.') || s.startsWith('~') || s.contains(r'\') || (s.length > 1 && s[1] == ':')) {
      return DirectorySource(s.startsWith('~') ? s.replaceFirst('~', Platform.environment['HOME'] ?? '') : s);
    }
    if (RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(s)) return GitHubSource(s);
    throw SourceError('Unbekannte Quelle: $s');
  }
}

Future<Directory> _cacheDir() async {
  final d = Directory(p.join((await getApplicationCacheDirectory()).path, 'downloads'));
  await d.create(recursive: true);
  return d;
}

Map<String, String> _headers(String url) => {
      'User-Agent': 'port-studio/$appVersion',
      if (url.contains('api.github.com')) 'Accept': 'application/vnd.github+json',
    };

Future<Uint8List> httpGet(String url, {DownloadProgress? progress, int size = 0}) async {
  final client = http.Client();
  try {
    final resp = await client.send(http.Request('GET', Uri.parse(url))..headers.addAll(_headers(url)));
    if (resp.statusCode != 200) throw SourceError('$url: HTTP ${resp.statusCode}');
    final total = resp.contentLength ?? size;
    final out = BytesBuilder(copy: false);
    await for (final chunk in resp.stream) {
      out.add(chunk);
      progress?.call(out.length, total);
    }
    return out.takeBytes();
  } on SocketException catch (e) {
    throw SourceError('$url: ${e.message}');
  } finally {
    client.close();
  }
}

class GitHubSource extends Source {
  final String repo;
  GitHubSource(this.repo);
  @override
  String get label => 'GitHub $repo';

  @override
  Future<List<Release>> releases() async {
    final raw = await httpGet('https://api.github.com/repos/$repo/releases?per_page=20');
    final out = <Release>[];
    for (final r in (jsonDecode(utf8.decode(raw)) as List).cast<Map<String, dynamic>>()) {
      if (r['draft'] == true) continue;
      final assets = <String, String>{}, shas = <String, String>{}, sizes = <String, int>{};
      for (final a in (r['assets'] as List? ?? []).cast<Map<String, dynamic>>()) {
        final n = a['name'] as String;
        assets[n] = a['browser_download_url'] as String;
        sizes[n] = (a['size'] as num?)?.toInt() ?? 0;
        final d = '${a['digest'] ?? ''}';
        if (d.startsWith('sha256:')) shas[n] = d.substring(7);
      }
      out.add(Release('${r['tag_name'] ?? ''}'.replaceFirst(RegExp('^v'), ''),
          name: '${r['name'] ?? r['tag_name'] ?? ''}',
          notes: '${r['body'] ?? ''}',
          date: '${r['published_at'] ?? ''}'.split('T').first,
          prerelease: r['prerelease'] == true,
          assets: assets,
          sha256: shas,
          sizes: sizes));
    }
    if (out.isEmpty) throw SourceError('$label: noch keine Releases veröffentlicht');
    return out;
  }
}

class DirectorySource extends Source {
  final String location;
  DirectorySource(String loc) : location = loc.endsWith('/') ? loc.substring(0, loc.length - 1) : loc;
  bool get remote => location.startsWith('http');
  @override
  String get label => location;

  static const names = [fFirmware, fBootloader, fPartitions, fSdcard, fVersion, 'files.txt', 'flash_args.txt'];

  String _path(String n) {
    if (remote) return '$location/$n';
    for (final c in [p.join(location, n), p.join(location, 'bootloader', n), p.join(location, 'partition_table', n)]) {
      if (File(c).existsSync()) return c;
    }
    return p.join(location, n);
  }

  @override
  Future<List<Release>> releases() async {
    if (remote) {
      final v = utf8.decode(await httpGet(_path(fVersion))).trim();
      return [Release(v, name: location, assets: {for (final n in names) n: _path(n)})];
    }
    final assets = {for (final n in names) if (File(_path(n)).existsSync()) n: _path(n)};
    if (assets.isEmpty) throw SourceError('$location: keine Firmware-Dateien gefunden');
    var v = assets.containsKey(fVersion) ? (await File(assets[fVersion]!).readAsString()).trim() : '';
    if (v.isEmpty && assets.containsKey(fFirmware)) {
      try {
        v = parseAppImage(await File(assets[fFirmware]!).readAsBytes()).version;
      } catch (_) {
        v = '?';
      }
    }
    return [Release(v, name: location, assets: assets)];
  }
}

List<Object> _versionKey(String v) => [
      for (final part in v.replaceFirst(RegExp('^v'), '').split(RegExp(r'[.\-+]')))
        int.tryParse(part) ?? part,
    ];

/// true, wenn [candidate] neuer ist als [installed].
bool isNewer(String candidate, String installed) {
  if (installed.isEmpty) return true;
  final a = _versionKey(candidate), b = _versionKey(installed);
  for (var i = 0; i < a.length || i < b.length; i++) {
    if (i >= a.length) return false; // 2.0 < 2.0.1
    if (i >= b.length) return a[i] is int; // 2.0.1 > 2.0, aber 2.0-rc < 2.0
    final x = a[i], y = b[i];
    if (x == y) continue;
    if (x is int && y is int) return x > y;
    if (x is int) return true; // Zahl > Text (Release > Vorabversion)
    if (y is int) return false;
    return (x as String).compareTo(y as String) > 0;
  }
  return false;
}
