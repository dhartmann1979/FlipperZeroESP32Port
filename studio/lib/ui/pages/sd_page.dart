// SD-Karte: Inhalt aus Release, ZIP oder Ordner mit der Karte abgleichen, Sicherung anlegen.

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../content/sd_content.dart';
import '../../core/controller.dart';
import '../../theme/n8_theme.dart';
import '../common.dart';
import '../widgets/n8_widgets.dart';

class SdPage extends StatefulWidget {
  final AppController c;
  const SdPage(this.c, {super.key});
  @override
  State<SdPage> createState() => _SdPageState();
}

class _SdPageState extends State<SdPage> {
  List<SyncItem>? plan;
  SdBundle? planFor;
  bool md5 = false;
  AppController get c => widget.c;

  Future<void> _check() async {
    final b = c.bundle!;
    final r = await c.deviceJob(
      'SD-Karte prüfen',
      (d, j) => planSync(d, b, verifyMd5: md5, status: (s) => c.status(j, s), cancelled: () => j.cancelled),
    );
    if (r != null && mounted) {
      setState(() {
        plan = r;
        planFor = b;
      });
    }
  }

  Future<void> _apply() async {
    final b = c.bundle!, pl = plan!;
    final n = await c.deviceJob(
      'SD-Karte übertragen',
      (d, j) => applySync(d, b, pl, progress: (a, t, path) => c.progress(j, a, t, path), cancelled: () => j.cancelled),
    );
    if (n != null) {
      c.say('$n Datei(en) auf die SD-Karte übertragen.');
      setState(() => plan = null);
      await c.refreshInstalled();
      await c.refreshStatus();
    }
  }

  Future<void> _backup() async {
    final dir = await pickDir();
    if (dir == null) return;
    final ts = DateTime.now().toIso8601String().substring(0, 16).replaceAll(':', '-');
    final target = p.join(dir, 'tembed-sd-$ts');
    await c.deviceJob('Sicherung', (d, j) async {
      final n = await d.downloadTree(sdRoot, target, status: (s) => c.status(j, s), cancelled: () => j.cancelled);
      c.say('Sicherung: $n Dateien in $target');
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final b = c.bundle;
    final connected = c.device != null;
    final pl = planFor == b ? plan : null;
    final total = pl?.fold<int>(0, (s, i) => s + i.size) ?? 0;
    return PageBody(
      children: [
        Panel(
          'SD-Inhalt',
          icon: Icons.sd_card_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (b == null)
                const Hint(
                  'Noch kein Inhalt geladen. Die sdcard.zip eines Releases enthält Apps, Datenbanken und Einstellungen '
                  'für den Port – oder eigene Dateien als ZIP bzw. Ordner wählen.',
                )
              else ...[
                KV('Quelle', b.label),
                KV('Dateien', '${b.files.length} · ${fmtSize(b.totalSize)}'),
                KV('Apps', '${c.catalog.length}'),
              ],
              const SizedBox(height: 12),
              Buttons([
                N8Button(
                  c.release == null ? 'Aus Release' : 'Aus Release ${c.release!.version}',
                  icon: Icons.cloud_download_outlined,
                  onPressed: c.release?.has('sdcard.zip') == true ? () => c.loadBundle() : null,
                ),
                N8Button(
                  'ZIP wählen',
                  icon: Icons.folder_zip_outlined,
                  onPressed: () async {
                    final f = await pickFile(zipTypes);
                    if (f != null) await c.loadBundle(f);
                  },
                ),
                N8Button(
                  'Ordner wählen',
                  icon: Icons.folder_open,
                  onPressed: () async {
                    final d = await pickDir();
                    if (d != null) await c.loadBundle(d);
                  },
                ),
              ]),
            ],
          ),
        ),
        if (!connected) NeedsDevice(c),
        if (connected && b != null)
          Panel(
            'Abgleich mit der Karte',
            icon: Icons.sync,
            count: pl == null ? null : '${pl.length}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                N8Switch(
                  label: 'Inhalt per MD5 vergleichen',
                  help: 'Gründlicher, aber langsamer. Ohne MD5 zählt nur die Dateigröße.',
                  value: md5,
                  onChanged: (v) => setState(() => md5 = v),
                ),
                const SizedBox(height: 8),
                Buttons([
                  N8Button('Prüfen', icon: Icons.fact_check_outlined, onPressed: _check),
                  if (pl != null && pl.isNotEmpty)
                    N8Button(
                      '${pl.length} Dateien übertragen (${fmtSize(total)})',
                      icon: Icons.upload,
                      kind: N8BtnKind.primary,
                      onPressed: _apply,
                    ),
                ]),
                if (pl != null) ...[
                  const SizedBox(height: 12),
                  if (pl.isEmpty)
                    const Hint('Die Karte ist auf dem Stand des Inhalts.', icon: Icons.check_circle_outline, tone: N8Tone.ok)
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 360),
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final i in pl)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  N8Chip(i.reason, small: true, tone: i.reason == 'neu' ? N8Tone.info : N8Tone.warn),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      i.path,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: l.text, fontFamily: n8Mono, fontSize: 12.5),
                                    ),
                                  ),
                                  Text(fmtSize(i.size), style: TextStyle(color: l.textDim, fontSize: 12)),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                const Hint(
                  'Es wird nur hinzugefügt und überschrieben, nie gelöscht. Eigene Dateien auf der Karte bleiben erhalten.',
                ),
              ],
            ),
          ),
        if (connected)
          Panel(
            'Sicherung',
            icon: Icons.backup_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (c.sdSpace != null) KV('Belegt', '${fmtSize(c.sdSpace!.$1 - c.sdSpace!.$2)} von ${fmtSize(c.sdSpace!.$1)}'),
                const SizedBox(height: 8),
                Buttons([N8Button('Ganze SD-Karte sichern', icon: Icons.save_alt, onPressed: _backup)]),
              ],
            ),
          ),
      ],
    );
  }
}
