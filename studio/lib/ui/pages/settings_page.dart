// Einstellungen: Firmware-Quelle, Verbindung, Aussehen, Protokoll.

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/controller.dart';
import '../../device/ports.dart';
import '../../firmware/releases.dart';
import '../../theme/n8_theme.dart';
import '../../version.dart';
import '../common.dart';
import '../widgets/n8_widgets.dart';

const _sources = [
  (defaultRepo, 'Mein Fork (GitHub)\n$defaultRepo'),
  (upstreamRepo, 'Upstream (GitHub)\n$upstreamRepo'),
  (upstreamServer, 'Upstream-Server\nsor3nt.github.io – nur aktuelle Version, ohne SD-Inhalt'),
];

class SettingsPage extends StatefulWidget {
  final AppController c;
  const SettingsPage(this.c, {super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppController get c => widget.c;
  late bool custom = !_sources.any((s) => s.$1 == c.settings.source);

  Future<void> _set(void Function() f, {bool reload = false}) async {
    f();
    await c.saveSettings();
    if (reload) await c.loadReleases();
  }

  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final s = c.settings;
    final ports = findPorts();
    return PageBody(
      children: [
        Panel(
          'Firmware-Quelle',
          icon: Icons.cloud_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              N8Select<String>(
                label: 'Releases laden von',
                value: custom ? '' : s.source,
                items: [..._sources, ('', 'Eigene Quelle\nGitHub „besitzer/repo“, URL oder lokaler Ordner')],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => custom = v.isEmpty);
                  if (v.isNotEmpty) _set(() => s.source = v, reload: true);
                },
              ),
              if (custom) ...[
                const SizedBox(height: 12),
                N8Field(
                  label: 'Eigene Quelle',
                  value: s.source,
                  mono: true,
                  hint: 'besitzer/repo, https://… oder /pfad/zum/build',
                  onChanged: (v) => s.source = v.trim(),
                ),
                const SizedBox(height: 8),
                Buttons([N8Button('Übernehmen', icon: Icons.check, small: true, onPressed: () => _set(() {}, reload: true))]),
              ],
              const SizedBox(height: 8),
              N8Switch(
                label: 'Vorabversionen anzeigen',
                value: s.prerelease,
                onChanged: (v) => _set(() => s.prerelease = v, reload: true),
              ),
              N8Switch(
                label: 'App-Katalog automatisch laden',
                help: 'Lädt die sdcard.zip des neuesten Releases beim Start (für die Apps-Seite).',
                value: s.autoCatalog,
                onChanged: (v) => _set(() => s.autoCatalog = v),
              ),
            ],
          ),
        ),
        Panel(
          'Verbindung',
          icon: Icons.usb,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              N8Switch(label: 'Automatisch verbinden', value: s.autoconnect, onChanged: (v) => _set(() => s.autoconnect = v)),
              N8Switch(
                label: 'Gerät wecken',
                help: 'Schickt „qflipper“ an die Konsole, damit der T-Embed die Flipper-Schnittstelle einschaltet.',
                value: s.wake,
                onChanged: (v) => _set(() => s.wake = v),
              ),
              N8Switch(
                label: 'Live-Bild beim Verbinden starten',
                value: s.autostream,
                onChanged: (v) => _set(() => s.autostream = v),
              ),
              const SizedBox(height: 10),
              N8Field(
                label: 'Fester Anschluss (optional)',
                value: s.manualPort,
                mono: true,
                hint: _portHint,
                help: 'Leer lassen für automatische Suche. socket://host:port verbindet mit dem Emulator.',
                onChanged: (v) => s.manualPort = v.trim(),
              ),
              const SizedBox(height: 8),
              Buttons([
                N8Button('Speichern', icon: Icons.save_outlined, small: true, onPressed: () => _set(() {})),
                for (final p in ports)
                  N8Chip('${p.path} · ${p.role == PortRole.bridge ? 'Flipper-RPC' : 'Konsole/Download'}', small: true),
                if (ports.isEmpty) const N8Chip('Kein T-Embed-Anschluss gefunden', small: true),
              ]),
            ],
          ),
        ),
        Panel(
          'Aussehen',
          icon: Icons.palette_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in n8Presets)
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _set(() => s.preset = p.key),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          color: s.preset == p.key ? l.accentSoft : l.glassBg,
                          border: Border.all(color: s.preset == p.key ? l.accentBorder : l.glassBorder),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(colors: [p.accent, p.glow2]),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              p.name,
                              style: TextStyle(color: l.text, fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              N8Select<String>(
                label: 'Schrift',
                value: s.font,
                items: [for (final f in n8Fonts) (f.key, '${f.name}\n${f.note}')],
                onChanged: (v) => v == null ? null : _set(() => s.font = v),
              ),
              const SizedBox(height: 12),
              N8Slider(
                label: 'Größe',
                valueText: '${(s.scale * 100).round()} %',
                value: s.scale,
                min: .8,
                max: 1.4,
                divisions: 12,
                onChanged: (v) => setState(() => s.scale = v),
                onChangeEnd: (v) => _set(() => s.scale = v),
              ),
              N8Switch(
                label: 'Glas-Effekte',
                help: 'Unschärfe hinter den Karten – auf schwacher Grafik ausschalten.',
                value: s.effects,
                onChanged: (v) => _set(() => s.effects = v),
              ),
            ],
          ),
        ),
        Panel(
          'Protokoll',
          icon: Icons.receipt_long_outlined,
          count: '${c.log.length}',
          child: Container(
            height: 220,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: l.inputBg, borderRadius: BorderRadius.circular(12)),
            child: ListView(
              reverse: true,
              children: [
                for (final e in c.log.reversed.take(300))
                  SelectableText(
                    '${e.time.toIso8601String().substring(11, 19)}  ${e.text.split('\n').first}',
                    style: TextStyle(fontFamily: n8Mono, fontSize: 11.5, color: e.error ? N8Colors.red : l.textDim),
                  ),
              ],
            ),
          ),
        ),
        Panel(
          'Über',
          icon: Icons.info_outline,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KV('App', '$appName $appVersion'),
              KV('Projekt', 'github.com/$appRepo'),
              const SizedBox(height: 8),
              Buttons([
                N8Button(
                  'Auf GitHub öffnen',
                  icon: Icons.open_in_new,
                  small: true,
                  onPressed: () => launchUrl(Uri.parse('https://github.com/$appRepo')),
                ),
              ]),
            ],
          ),
        ),
      ],
    );
  }
}

const _portHint = '/dev/ttyACM1, COM5 oder socket://127.0.0.1:7777';
