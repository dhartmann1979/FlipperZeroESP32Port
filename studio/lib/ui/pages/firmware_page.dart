// Firmware: installierte Version, Releases, OTA-Update und Komplett-Flash über den ROM-Bootloader.

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/controller.dart';
import '../../firmware/image.dart';
import '../../firmware/releases.dart';
import '../../theme/n8_theme.dart';
import '../common.dart';
import '../widgets/n8_widgets.dart';

class FirmwarePage extends StatelessWidget {
  final AppController c;
  const FirmwarePage(this.c, {super.key});

  Future<void> _otaRelease(BuildContext context, Release r) async {
    if (!await confirm(
      context,
      'Firmware ${r.version} installieren?',
      'Die Firmware wird auf die SD-Karte geladen, das Gerät installiert sie selbst und startet neu. '
          'Einstellungen und SD-Inhalt bleiben erhalten.',
      ok: 'Installieren',
    )) {
      return;
    }
    final img = await c.run('Firmware laden', (j) => c.fetch(fFirmware, j, from: r));
    if (img != null) await c.otaUpdate(img);
  }

  Future<void> _otaFile(BuildContext context) async {
    final f = await pickFile(binTypes);
    if (f == null) return;
    final data = await File(f).readAsBytes();
    final AppImage img;
    try {
      img = checkFirmware(data);
    } catch (e) {
      c.say('$e', error: true);
      return;
    }
    if (!context.mounted) return;
    if (!await confirm(
      context,
      'Firmware ${img.version} installieren?',
      '${img.project} · gebaut ${img.buildDate} · ${fmtSize(img.size)}',
      ok: 'Installieren',
    )) {
      return;
    }
    await c.otaUpdate(data);
  }

  Future<void> _full(BuildContext context, Source src, Release r) async {
    if (!await confirm(
      context,
      'Komplett flashen (${r.version})?',
      'Bootloader, Partitionstabelle und Firmware werden über den Download-Modus neu geschrieben. '
          'Die SD-Karte bleibt unberührt, die Einstellungen im internen Speicher können zurückgesetzt werden.\n\n'
          'Klappt der automatische Wechsel nicht: BOOT-Taste halten, USB einstecken, loslassen und erneut starten.',
      ok: 'Flashen',
      danger: true,
    )) {
      return;
    }
    await c.fullFlash((j) async {
      Future<Uint8List> get(String n) => src.fetch(r, n, progress: (a, b) => c.progress(j, a, b, 'Lade $n …'));
      return (await get(fBootloader), await get(fPartitions), await get(fFirmware));
    });
  }

  Future<void> _fullDir(BuildContext context) async {
    final dir = await pickDir();
    if (dir == null) return;
    final src = DirectorySource(dir);
    try {
      final r = (await src.releases()).first;
      if (!r.canFullFlash) throw SourceError('Im Ordner fehlen bootloader.bin, partition-table.bin oder furi_esp32.bin.');
      if (context.mounted) await _full(context, src, r);
    } catch (e) {
      c.say('$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final d = c.device;
    final r = c.release;
    final installed = d?.firmwareVersion ?? '';
    final newer = r != null && d != null && isNewer(r.version, installed);
    return PageBody(
      children: [
        Panel(
          'Installiert',
          icon: Icons.memory,
          child: d == null
              ? const Hint(
                  'Kein Gerät verbunden. Komplett flashen geht auch ohne Verbindung im Download-Modus (BOOT halten und einstecken).',
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    KV('Version', installed),
                    KV('Board', d.board),
                    KV('Update-Weg', d.hasOta ? 'OTA über die SD-Karte' : 'nur Komplett-Flash (altes Partitionslayout)'),
                    if (r != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: N8Chip(
                          newer ? 'Neue Version ${r.version} verfügbar' : 'Aktuell',
                          tone: newer ? N8Tone.warn : N8Tone.ok,
                          icon: newer ? Icons.new_releases_outlined : Icons.check,
                        ),
                      ),
                    ],
                  ],
                ),
        ),
        Panel(
          'Releases',
          icon: Icons.cloud_outlined,
          trailing: N8Button('', icon: Icons.refresh, small: true, onPressed: c.loadingReleases ? null : c.loadReleases),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KV('Quelle', c.settings.source),
              if (c.loadingReleases) const LinearProgressIndicator(),
              if (c.releasesError.isNotEmpty) Hint(c.releasesError, icon: Icons.error_outline, tone: N8Tone.bad),
              if (c.releases.isNotEmpty) ...[
                const SizedBox(height: 8),
                N8Select<Release>(
                  label: 'Version',
                  value: r!,
                  items: [
                    for (final x in c.releases)
                      (
                        x,
                        '${x.version}${x.prerelease ? ' (Vorabversion)' : ''}${x.date.isEmpty ? '' : '\n${x.date.split('T').first}'}',
                      ),
                  ],
                  onChanged: (x) => x == null ? null : c.selectRelease(x),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final n in r.assets.keys) N8Chip(r.sizes[n] == null ? n : '$n · ${fmtSize(r.sizes[n]!)}', small: true),
                  ],
                ),
                if (r.notes.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 220),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: l.inputBg, borderRadius: BorderRadius.circular(12)),
                    child: SingleChildScrollView(
                      child: SelectableText(r.notes.trim(), style: TextStyle(color: l.textDim, fontSize: 12.5, height: 1.45)),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Buttons([
                  N8Button(
                    'Update installieren',
                    icon: Icons.system_update_alt,
                    kind: N8BtnKind.primary,
                    onPressed: d != null && d.hasOta && r.has(fFirmware) ? () => _otaRelease(context, r) : null,
                  ),
                  N8Button(
                    'Komplett flashen',
                    icon: Icons.bolt,
                    kind: N8BtnKind.danger,
                    onPressed: r.canFullFlash ? () => _full(context, Source.parse(c.settings.source), r) : null,
                  ),
                ]),
              ],
            ],
          ),
        ),
        Panel(
          'Aus Dateien',
          icon: Icons.folder_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Hint(
                'Eigene Builds: furi_esp32.bin per OTA installieren, oder einen Build-Ordner mit bootloader.bin, '
                'partition-table.bin und furi_esp32.bin komplett flashen (z. B. build_t_embed oder ein entpacktes Firmware-ZIP).',
              ),
              const SizedBox(height: 12),
              Buttons([
                N8Button(
                  'furi_esp32.bin installieren',
                  icon: Icons.upload_file,
                  onPressed: d != null && d.hasOta ? () => _otaFile(context) : null,
                ),
                N8Button('Ordner komplett flashen', icon: Icons.bolt, onPressed: () => _fullDir(context)),
              ]),
            ],
          ),
        ),
      ],
    );
  }
}
