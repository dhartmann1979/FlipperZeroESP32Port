// Apps: Katalog aus dem SD-Inhalt des Releases gegen die installierten FAPs auf der Karte.

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../content/sd_content.dart';
import '../../core/controller.dart';
import '../../device/device.dart';
import '../../theme/n8_theme.dart';
import '../common.dart';
import '../widgets/n8_widgets.dart';

enum AppState { missing, installed, update, deviceOnly }

class AppRow {
  final AppInfo? cat, dev;
  AppRow(this.cat, this.dev);
  AppInfo get any => cat ?? dev!;
  String get path => any.path;
  AppState get state {
    if (dev == null) return AppState.missing;
    if (cat == null) return AppState.deviceOnly;
    if (dev!.md5.isNotEmpty && cat!.md5.isNotEmpty) return dev!.md5 == cat!.md5 ? AppState.installed : AppState.update;
    return dev!.size == cat!.size ? AppState.installed : AppState.update;
  }
}

List<AppRow> mergeApps(List<AppInfo> catalog, List<AppInfo> installed) {
  final dev = {for (final a in installed) a.path: a};
  final out = [for (final c in catalog) AppRow(c, dev.remove(c.path))];
  out.addAll(dev.values.map((d) => AppRow(null, d)));
  return out;
}

class AppsPage extends StatefulWidget {
  final AppController c;
  const AppsPage(this.c, {super.key});
  @override
  State<AppsPage> createState() => _AppsPageState();
}

class _AppsPageState extends State<AppsPage> {
  String query = '';
  String category = '';
  AppState? filter;
  AppController get c => widget.c;

  Future<void> _install(List<AppRow> rows) async {
    final b = c.bundle;
    if (b == null) return;
    await c.deviceJob(rows.length == 1 ? 'App installieren' : 'Apps installieren', (d, j) async {
      for (final (i, r) in rows.indexed) {
        if (j.cancelled) break;
        final a = r.cat!;
        c.status(j, '${a.name} (${i + 1}/${rows.length})');
        await installApp(
          d,
          b.files[a.path]!.data(),
          a.path,
          extra: b.assetsFor(a.appid),
          progress: rows.length == 1 ? (x, y) => c.progress(j, x, y) : null,
        );
        if (rows.length > 1) c.progress(j, i + 1, rows.length);
      }
      c.say(rows.length == 1 ? '${rows.first.any.name} installiert.' : '${rows.length} Apps installiert.');
    });
    await c.refreshInstalled();
  }

  Future<void> _remove(AppRow r) async {
    if (!await confirm(
      context,
      '${r.any.name} entfernen?',
      'Die App wird von der SD-Karte gelöscht (${r.path}).',
      ok: 'Entfernen',
      danger: true,
    )) {
      return;
    }
    await c.deviceJob('App entfernen', (d, j) => uninstallApp(d, r.path));
    await c.refreshInstalled();
  }

  Future<void> _installLocal() async {
    final f = await pickFile(fapTypes);
    if (f == null || !mounted) return;
    final data = await File(f).readAsBytes();
    final info = AppInfo.fromBytes(data, 'apps/x/${p.basename(f)}');
    final cats = {
      for (final a in [...c.catalog, ...c.installed]) a.category,
      'Tools',
      'Games',
      'GPIO',
      'Sub-GHz',
      'NFC',
      'RFID',
      'Infrared',
      'Bluetooth',
      'USB',
      'Media',
      'Misc',
    }.where((x) => x != 'Sonstige').toList()..sort();
    var cat = cats.contains('Tools') ? 'Tools' : cats.first;
    if (!mounted) return;
    final ok = await showN8Dialog<bool>(
      context,
      title: info.name,
      subtitle: '${p.basename(f)} · ${fmtSize(data.length)}${info.api.isEmpty ? '' : ' · API ${info.api}'}',
      body: (ctx) => StatefulBuilder(
        builder: (ctx, set) => N8Select<String>(
          label: 'Kategorie (Ordner unter /ext/apps)',
          value: cat,
          items: [for (final x in cats) (x, x)],
          onChanged: (v) => set(() => cat = v ?? cat),
        ),
      ),
      actions: (ctx) => [
        N8Button('Abbrechen', onPressed: () => Navigator.pop(ctx, false)),
        N8Button('Installieren', kind: N8BtnKind.primary, onPressed: () => Navigator.pop(ctx, true)),
      ],
    );
    if (ok != true) return;
    final rel = '$appsDir/$cat/${p.basename(f)}';
    await c.deviceJob('App installieren', (d, j) async {
      await installApp(d, data, rel, progress: (a, b) => c.progress(j, a, b));
      c.say('${info.name} nach /ext/$rel installiert.');
    });
    await c.refreshInstalled();
  }

  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final rows = mergeApps(c.catalog, c.installed);
    final cats = (rows.map((r) => r.any.category).toSet().toList()..sort());
    final q = query.toLowerCase();
    final shown = rows
        .where(
          (r) =>
              (category.isEmpty || r.any.category == category) &&
              (filter == null || r.state == filter) &&
              (q.isEmpty || r.any.name.toLowerCase().contains(q) || r.path.toLowerCase().contains(q)),
        )
        .toList();
    final updates = rows.where((r) => r.state == AppState.update).toList();
    final missing = rows.where((r) => r.state == AppState.missing).length;
    final connected = c.device != null;

    return PageBody(
      children: [
        Glass(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Apps',
                          style: TextStyle(color: l.text, fontSize: 20, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          c.bundle == null
                              ? 'Kein Katalog geladen – SD-Inhalt aus dem Release, einer ZIP oder einem Ordner laden.'
                              : 'Katalog: ${c.catalog.length} Apps aus ${c.bundle!.label} · auf dem Gerät: ${c.installed.length}',
                          style: TextStyle(color: l.textDim, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  if (c.appsLoading) const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
              const SizedBox(height: 12),
              Buttons([
                if (updates.isNotEmpty)
                  N8Button(
                    '${updates.length} aktualisieren',
                    icon: Icons.system_update_alt,
                    kind: N8BtnKind.primary,
                    onPressed: connected ? () => _install(updates) : null,
                  ),
                N8Button(
                  'Katalog aus Release',
                  icon: Icons.cloud_download_outlined,
                  onPressed: c.release == null ? null : () => c.loadBundle(),
                ),
                N8Button(
                  'Katalog aus ZIP',
                  icon: Icons.folder_zip_outlined,
                  onPressed: () async {
                    final f = await pickFile(zipTypes);
                    if (f != null) await c.loadBundle(f);
                  },
                ),
                N8Button('Eigene .fap installieren', icon: Icons.add_box_outlined, onPressed: connected ? _installLocal : null),
                N8Button('', icon: Icons.refresh, small: true, onPressed: connected ? () => c.refreshInstalled(md5: true) : null),
              ]),
              if (!connected) ...[const SizedBox(height: 10), const Hint('Zum Installieren den T-Embed verbinden.')],
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: N8Field(label: 'Suchen', value: query, icon: Icons.search, onChanged: (s) => setState(() => query = s)),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 220,
              child: N8Select<AppState?>(
                label: 'Status',
                value: filter,
                items: [
                  (null, 'Alle (${rows.length})'),
                  (AppState.update, 'Update verfügbar (${updates.length})'),
                  (AppState.missing, 'Nicht installiert ($missing)'),
                  (AppState.installed, 'Aktuell'),
                  (AppState.deviceOnly, 'Nur auf dem Gerät'),
                ],
                onChanged: (v) => setState(() => filter = v),
              ),
            ),
          ],
        ),
        if (cats.length > 1)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final x in ['', ...cats])
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => category = x),
                  child: N8Chip(x.isEmpty ? 'Alle' : x, small: true, tone: category == x ? N8Tone.info : N8Tone.plain),
                ),
            ],
          ),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(30),
            child: Center(
              child: Text('Keine Apps', style: TextStyle(color: l.textDim)),
            ),
          )
        else
          LayoutBuilder(
            builder: (_, box) {
              final cols = (box.maxWidth / 340).floor().clamp(1, 4);
              final w = (box.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [for (final r in shown) SizedBox(width: w, child: _card(r, l, connected))],
              );
            },
          ),
      ],
    );
  }

  Widget _card(AppRow r, N8Look l, bool connected) {
    final a = r.any;
    final (label, tone) = switch (r.state) {
      AppState.missing => ('nicht installiert', N8Tone.plain),
      AppState.installed => ('installiert', N8Tone.ok),
      AppState.update => ('Update verfügbar', N8Tone.warn),
      AppState.deviceOnly => ('nur auf dem Gerät', N8Tone.info),
    };
    return Glass(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      radius: 18,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(color: l.accent, borderRadius: BorderRadius.circular(10)),
            child: r.cat?.icon != null
                ? CustomPaint(painter: _IconPainter(r.cat!.icon!))
                : const Icon(Icons.extension, color: Color(0xFF1A0E02), size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  a.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: l.text, fontWeight: FontWeight.w700, fontSize: 14.5),
                ),
                const SizedBox(height: 2),
                Text(
                  '${a.category} · ${fmtSize(a.size)}${r.cat != null && r.cat!.api.isNotEmpty ? ' · API ${r.cat!.api}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: l.textDim, fontSize: 12),
                ),
                const SizedBox(height: 6),
                N8Chip(label, tone: tone, small: true),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Aktionen',
            enabled: connected,
            icon: Icon(Icons.more_vert, size: 18, color: l.textDim),
            onSelected: (x) => switch (x) {
              'inst' => _install([r]),
              'run' => c.deviceJob('App starten', (d, j) => d.appStart(pp.join(sdRoot, r.path))),
              'del' => _remove(r),
              _ => null,
            },
            itemBuilder: (_) => [
              if (r.state == AppState.missing) const PopupMenuItem(value: 'inst', child: Text('Installieren')),
              if (r.state == AppState.update) const PopupMenuItem(value: 'inst', child: Text('Aktualisieren')),
              if (r.state == AppState.installed) const PopupMenuItem(value: 'inst', child: Text('Neu installieren')),
              if (r.dev != null) const PopupMenuItem(value: 'run', child: Text('Auf dem Gerät starten')),
              if (r.dev != null) const PopupMenuItem(value: 'del', child: Text('Entfernen')),
            ],
          ),
          if (r.state == AppState.missing || r.state == AppState.update)
            N8Button(
              '',
              icon: Icons.download,
              small: true,
              kind: N8BtnKind.primary,
              onPressed: connected ? () => _install([r]) : null,
            ),
        ],
      ),
    );
  }
}

class _IconPainter extends CustomPainter {
  final List<List<bool>> icon;
  _IconPainter(this.icon);
  @override
  void paint(Canvas canvas, Size size) {
    final h = icon.length, w = icon.first.length;
    final px = size.width / w, py = size.height / h;
    final paint = Paint()..color = const Color(0xFF1A0E02);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (icon[y][x]) canvas.drawRect(Rect.fromLTWH(x * px, y * py, px + .2, py + .2), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.icon != icon;
}
