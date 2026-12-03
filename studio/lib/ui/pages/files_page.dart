// Dateien: Explorer für SD-Karte (/ext) und internen Speicher (/int).

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/controller.dart';
import '../../device/device.dart';
import '../../theme/n8_theme.dart';
import '../common.dart';
import '../widgets/n8_widgets.dart';

class FilesPage extends StatefulWidget {
  final AppController c;
  const FilesPage(this.c, {super.key});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  String path = '/ext';
  List<Entry>? entries;
  String error = '';
  bool loading = false;
  AppController get c => widget.c;
  Device? _dev;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _load();
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (c.device != _dev) {
      _dev = c.device;
      entries = null;
      if (_dev != null) _load();
    }
  }

  Future<void> _load([String? to]) async {
    _dev = c.device;
    if (_dev == null) return;
    final target = to ?? path;
    setState(() => loading = true);
    final r = await c.deviceJob('Liste', (d, j) => d.list(target), quiet: true);
    if (!mounted) return;
    setState(() {
      loading = false;
      if (r != null) {
        path = target;
        entries = r;
        error = '';
      } else {
        error = 'Ordner $target konnte nicht gelesen werden.';
      }
    });
  }

  String _join(String n) => pp.join(path, n);

  Future<void> _upload() async {
    final files = await pickFiles();
    if (files.isEmpty) return;
    await c.deviceJob('Hochladen', (d, j) async {
      for (final (i, f) in files.indexed) {
        if (j.cancelled) break;
        final name = p.basename(f);
        c.status(j, 'Lade $name hoch (${i + 1}/${files.length}) …');
        await d.write(_join(name), await File(f).readAsBytes(), progress: (a, b) => c.progress(j, a, b));
      }
      c.say('${files.length} Datei(en) nach $path hochgeladen.');
    });
    await _load();
  }

  Future<void> _uploadDir() async {
    final dir = await pickDir();
    if (dir == null) return;
    final base = p.basename(dir);
    final files = Directory(dir).listSync(recursive: true).whereType<File>().toList();
    await c.deviceJob('Ordner hochladen', (d, j) async {
      final made = <String>{};
      for (final (i, f) in files.indexed) {
        if (j.cancelled) break;
        final rel = p.relative(f.path, from: dir).replaceAll(r'\', '/');
        final remote = pp.join(path, base, rel);
        if (made.add(pp.dirname(remote))) await d.makedirs(pp.dirname(remote));
        c.status(j, '$rel (${i + 1}/${files.length})');
        await d.write(remote, await f.readAsBytes());
        c.progress(j, i + 1, files.length);
      }
      c.say('Ordner $base hochgeladen (${files.length} Dateien).');
    });
    await _load();
  }

  Future<void> _download(Entry e) async {
    final remote = _join(e.name);
    if (e.isDir) {
      final dir = await pickDir();
      if (dir == null) return;
      await c.deviceJob('Herunterladen', (d, j) async {
        final n = await d.downloadTree(remote, p.join(dir, e.name), status: (s) => c.status(j, s), cancelled: () => j.cancelled);
        c.say('$n Datei(en) nach ${p.join(dir, e.name)} gespeichert.');
      });
    } else {
      final dest = await pickSave(e.name);
      if (dest == null) return;
      await c.deviceJob('Herunterladen', (d, j) async {
        final data = await d.read(remote, total: e.size, progress: (a, b) => c.progress(j, a, b, e.name));
        await File(dest).writeAsBytes(data);
        c.say('${e.name} gespeichert.');
      });
    }
  }

  Future<void> _mkdir() async {
    final n = await askText(context, 'Neuer Ordner');
    if (n == null || n.isEmpty) return;
    await c.deviceJob('Ordner anlegen', (d, j) => d.mkdir(_join(n)));
    await _load();
  }

  Future<void> _rename(Entry e) async {
    final n = await askText(context, 'Umbenennen', value: e.name);
    if (n == null || n.isEmpty || n == e.name) return;
    await c.deviceJob('Umbenennen', (d, j) => d.rename(_join(e.name), _join(n)));
    await _load();
  }

  Future<void> _delete(Entry e) async {
    if (!await confirm(
      context,
      '${e.name} löschen?',
      e.isDir ? 'Der Ordner wird mit seinem gesamten Inhalt gelöscht.' : 'Die Datei wird vom Gerät gelöscht.',
      ok: 'Löschen',
      danger: true,
    )) {
      return;
    }
    await c.deviceJob('Löschen', (d, j) => d.delete(_join(e.name), recursive: e.isDir));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (c.device == null) return PageBody(children: [NeedsDevice(c)]);
    final l = N8Scope.of(context);
    final parts = path.split('/').where((s) => s.isNotEmpty).toList();
    final list = entries;
    return PageBody(
      children: [
        Glass(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Row(
            children: [
              N8Seg<String>(
                items: const [('/ext', 'SD-Karte'), ('/int', 'Intern')],
                value: '/${parts.firstOrNull ?? 'ext'}',
                onChanged: (v) => _load(v),
              ),
              const SizedBox(width: 12),
              N8Button(
                '',
                icon: Icons.arrow_upward,
                small: true,
                onPressed: parts.length > 1 ? () => _load(pp.dirname(path)) : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < parts.length; i++) ...[
                        if (i > 0) Icon(Icons.chevron_right, size: 16, color: l.textFaint),
                        InkWell(
                          onTap: () => _load('/${parts.sublist(0, i + 1).join('/')}'),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                            child: Text(
                              parts[i],
                              style: TextStyle(
                                fontFamily: n8Mono,
                                fontSize: 13,
                                color: i == parts.length - 1 ? l.text : l.textDim,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              N8Button('', icon: Icons.refresh, small: true, onPressed: () => _load()),
            ],
          ),
        ),
        Buttons([
          N8Button('Dateien hochladen', icon: Icons.upload_file, kind: N8BtnKind.primary, onPressed: _upload),
          N8Button('Ordner hochladen', icon: Icons.drive_folder_upload, onPressed: _uploadDir),
          N8Button('Neuer Ordner', icon: Icons.create_new_folder_outlined, onPressed: _mkdir),
        ]),
        Glass(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: list == null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: loading ? const CircularProgressIndicator() : Text(error, style: TextStyle(color: l.textDim)),
                  ),
                )
              : list.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text('Leer', style: TextStyle(color: l.textDim)),
                  ),
                )
              : Column(children: [for (final e in list) _row(e, l)]),
        ),
      ],
    );
  }

  Widget _row(Entry e, N8Look l) {
    final isFap = !e.isDir && e.name.endsWith('.fap');
    return InkWell(
      onTap: e.isDir ? () => _load(_join(e.name)) : null,
      onDoubleTap: e.isDir ? null : () => _download(e),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Row(
          children: [
            Icon(
              e.isDir ? Icons.folder : (isFap ? Icons.extension : Icons.insert_drive_file_outlined),
              size: 20,
              color: e.isDir ? l.accent : l.textDim,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                e.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: l.text, fontSize: 14),
              ),
            ),
            if (!e.isDir)
              Text(
                fmtSize(e.size),
                style: TextStyle(color: l.textDim, fontSize: 12.5, fontFamily: n8Mono),
              ),
            const SizedBox(width: 6),
            PopupMenuButton<String>(
              tooltip: 'Aktionen',
              icon: Icon(Icons.more_vert, size: 18, color: l.textDim),
              onSelected: (a) => switch (a) {
                'get' => _download(e),
                'ren' => _rename(e),
                'del' => _delete(e),
                'run' => c.deviceJob('App starten', (d, j) => d.appStart(_join(e.name))),
                _ => null,
              },
              itemBuilder: (_) => [
                if (isFap) const PopupMenuItem(value: 'run', child: Text('Auf dem Gerät starten')),
                const PopupMenuItem(value: 'get', child: Text('Herunterladen')),
                const PopupMenuItem(value: 'ren', child: Text('Umbenennen')),
                const PopupMenuItem(value: 'del', child: Text('Löschen')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
