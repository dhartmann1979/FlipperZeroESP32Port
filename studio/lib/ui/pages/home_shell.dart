// Hauptfenster: Kopfzeile mit Menü und Statusleiste, Seiten, Auftragsleiste.

import 'package:material_ui/material_ui.dart';

import '../../core/controller.dart';
import '../../firmware/releases.dart';
import '../../theme/n8_theme.dart';
import '../../version.dart';
import '../common.dart';
import '../widgets/n8_widgets.dart';
import 'apps_page.dart';
import 'device_page.dart';
import 'files_page.dart';
import 'firmware_page.dart';
import 'sd_page.dart';
import 'settings_page.dart';

class HomeShell extends StatefulWidget {
  final AppController c;
  const HomeShell(this.c, {super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  String page = 'device';
  AppController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.message.addListener(_toast);
  }

  @override
  void dispose() {
    c.message.removeListener(_toast);
    super.dispose();
  }

  void _toast() {
    final m = c.message.value;
    if (m == null || !mounted) return;
    c.message.value = null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 5)));
  }

  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final w = MediaQuery.sizeOf(context).width;
    final compact = w < 980;
    final d = c.device;
    final updates = mergeApps(c.catalog, c.installed).where((r) => r.state == AppState.update).length;
    final fwNew = d != null && c.release != null && isNewer(c.release!.version, d.firmwareVersion);
    final items = [
      const N8MenuItem('device', 'Gerät', Icons.developer_board),
      const N8MenuItem('files', 'Dateien', Icons.folder_outlined),
      N8MenuItem('apps', 'Apps', Icons.extension_outlined, badge: updates),
      const N8MenuItem('sd', 'SD-Karte', Icons.sd_card_outlined),
      N8MenuItem('firmware', 'Firmware', Icons.system_update_alt, badge: fwNew ? 1 : 0),
      const N8MenuItem('settings', 'Einstellungen', Icons.tune),
    ];
    final sd = c.sdSpace;
    final batt = c.power['charge_level'] ?? c.power['charge.level'];
    final strip = <StripItem>[
      d != null
          ? const StripItem(N8Tone.ok, 'Verbunden')
          : c.connecting
          ? StripItem(N8Tone.warn, c.connectStatus.isEmpty ? 'Verbinde …' : c.connectStatus)
          : StripItem(N8Tone.idle, 'Nicht verbunden', value: c.connectStatus.isEmpty ? null : c.connectStatus, long: true),
      if (d != null) StripItem(N8Tone.plain, 'Firmware', value: d.firmwareVersion),
      if (d != null && d.board.isNotEmpty)
        StripItem(N8Tone.plain, 'Board', value: d.board.replaceFirst('lilygo_', ''), long: true),
      if (sd != null) StripItem(N8Tone.plain, 'SD frei', value: fmtSize(sd.$2)),
      if (batt != null) StripItem(N8Tone.plain, 'Akku', value: '$batt %'),
    ];
    final job = c.job;
    final stripRight = <StripItem>[
      if (c.release != null) StripItem(N8Tone.plain, 'Release', value: c.release!.version, long: true),
      if (job != null)
        StripItem(N8Tone.warn, job.title, value: job.progress == null ? null : '${(job.progress! * 100).round()} %'),
    ];

    final body = switch (page) {
      'files' => FilesPage(c),
      'apps' => AppsPage(c),
      'sd' => SdPage(c),
      'firmware' => FirmwarePage(c),
      'settings' => SettingsPage(c),
      _ => DevicePage(c),
    };

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: N8Background(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(compact ? 10 : 18, compact ? 8 : 14, compact ? 10 : 18, 0),
                child: N8TopBar(
                  compact: compact,
                  brand: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      N8Logo(size: compact ? 34 : 40),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GradientText(
                              appName,
                              style: TextStyle(fontSize: compact ? 16 : 18, fontWeight: FontWeight.w700),
                              gradient: l.titleGradient,
                            ),
                            if (!compact)
                              Text('Flipper-Zero-Port für den T-Embed', style: TextStyle(color: l.textDim, fontSize: 11.5)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  menu: N8Menu(items: items, active: page, compact: compact, onSelect: (k) => setState(() => page = k)),
                  actions: [
                    d == null
                        ? N8Button(
                            c.connecting ? 'Verbinde …' : 'Verbinden',
                            icon: Icons.usb,
                            kind: N8BtnKind.primary,
                            small: compact,
                            onPressed: c.connecting ? null : () => c.connect(),
                          )
                        : N8Button('', icon: Icons.link_off, small: compact, onPressed: () => c.disconnect()),
                  ],
                  strip: strip,
                  stripRight: stripRight,
                ),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: KeyedSubtree(key: ValueKey(page), child: body),
                  ),
                ),
              ),
              if (job != null) _JobBar(c, job),
            ],
          ),
        ),
      ),
    );
  }
}

class _JobBar extends StatelessWidget {
  final AppController c;
  final Job job;
  const _JobBar(this.c, this.job);
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
      child: Glass(
        color: l.headerBg,
        padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        job.title,
                        style: TextStyle(color: l.text, fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          job.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: l.textDim, fontSize: 12.5, fontFamily: n8Mono),
                        ),
                      ),
                      if (job.progress != null)
                        Text(
                          '${(job.progress! * 100).round()} %',
                          style: TextStyle(color: l.accent, fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: job.progress,
                      minHeight: 6,
                      backgroundColor: l.inputBg,
                      color: l.accent,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            N8Button(job.cancelled ? 'Bricht ab …' : 'Abbrechen', small: true, onPressed: job.cancelled ? null : c.cancelJob),
          ],
        ),
      ),
    );
  }
}
