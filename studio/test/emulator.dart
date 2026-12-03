// Startet den Python-Geräteemulator (tools/portstudio) für Tests ohne Hardware.

import 'dart:convert';
import 'dart:io';

class Emulator {
  final Process proc;
  final int port;
  final Directory root;
  Emulator._(this.proc, this.port, this.root);

  String get url => 'socket://127.0.0.1:$port';
  Directory get ext => Directory('${root.path}/ext');

  static String? python() {
    for (final c in [Platform.environment['PORTSTUDIO_PYTHON'], 'python3', 'python']) {
      if (c == null) continue;
      try {
        final r = Process.runSync(c, ['-c', 'import google.protobuf, serial']);
        if (r.exitCode == 0) return c;
      } catch (_) {}
    }
    return null;
  }

  static Future<Emulator> start() async {
    final py = python() ?? (throw StateError('Python mit protobuf + pyserial fehlt'));
    final root = await Directory.systemTemp.createTemp('portstudio-emu');
    final sock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = sock.port;
    await sock.close();
    final tools = File.fromUri(Platform.script).parent.path.contains('studio')
        ? '${Directory.current.path}/../tools/portstudio'
        : 'tools/portstudio';
    final proc = await Process.start(
      py,
      ['-u', '-m', 'portstudio.emulator', '--root', root.path, '--port', '$port'],
      workingDirectory: tools,
      environment: {'PYTHONIOENCODING': 'utf-8', 'PYTHONUNBUFFERED': '1'},
    );
    final ready = proc.stdout.transform(utf8.decoder).firstWhere((l) => l.contains('Emulator läuft'));
    proc.stderr.transform(utf8.decoder).listen((_) {});
    await ready.timeout(const Duration(seconds: 15));
    return Emulator._(proc, port, root);
  }

  Future<void> stop() async {
    proc.kill();
    await proc.exitCode;
    await root.delete(recursive: true);
  }
}
