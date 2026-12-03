// Gemeinsame Helfer der Oberfläche: Größenangaben, Dateiauswahl, Rückfragen, Panels.

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/controller.dart';
import '../theme/n8_theme.dart';
import 'widgets/n8_widgets.dart';

String fmtSize(num b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// Seite mit Titel und scrollbarem Inhalt.
class PageBody extends StatelessWidget {
  final List<Widget> children;
  const PageBody({super.key, required this.children});
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
    children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 16), children[i]],
    ],
  );
}

/// Glas-Karte mit Abschnittskopf.
class Panel extends StatelessWidget {
  final String title;
  final IconData? icon;
  final String? count;
  final Widget? trailing;
  final Widget child;
  const Panel(this.title, {super.key, this.icon, this.count, this.trailing, required this.child});
  @override
  Widget build(BuildContext context) => Glass(
    padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title, icon: icon, count: count, trailing: trailing),
        child,
      ],
    ),
  );
}

/// Zeile „Bezeichnung – Wert“.
class KV extends StatelessWidget {
  final String k;
  final String v;
  final bool mono;
  const KV(this.k, this.v, {super.key, this.mono = false});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(k, style: TextStyle(color: l.textDim, fontSize: 13)),
          ),
          Expanded(
            child: SelectableText(
              v.isEmpty ? '–' : v,
              style: TextStyle(color: l.text, fontSize: 13, fontWeight: FontWeight.w600, fontFamily: mono ? n8Mono : null),
            ),
          ),
        ],
      ),
    );
  }
}

/// Hinweistext mit Symbol.
class Hint extends StatelessWidget {
  final String text;
  final IconData icon;
  final N8Tone tone;
  const Hint(this.text, {super.key, this.icon = Icons.info_outline, this.tone = N8Tone.plain});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final c = tone == N8Tone.plain ? l.textDim : toneColor(tone);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: c),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: TextStyle(color: l.textDim, fontSize: 12.5, height: 1.4)),
        ),
      ],
    );
  }
}

/// Wrap mit Knöpfen.
class Buttons extends StatelessWidget {
  final List<Widget> children;
  const Buttons(this.children, {super.key});
  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: children);
}

/// Hinweis, wenn eine Seite ein Gerät braucht.
class NeedsDevice extends StatelessWidget {
  final AppController c;
  const NeedsDevice(this.c, {super.key});
  @override
  Widget build(BuildContext context) => Panel(
    'Kein Gerät',
    icon: Icons.usb_off,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Hint(
          'Den T-Embed per USB anschließen. Die App weckt die Flipper-Schnittstelle selbst auf '
          '(Einstellung „Gerät wecken“) und verbindet sich automatisch.',
        ),
        const SizedBox(height: 12),
        Buttons([
          N8Button(
            c.connecting ? 'Verbinde …' : 'Verbinden',
            icon: Icons.usb,
            kind: N8BtnKind.primary,
            onPressed: c.connecting ? null : () => c.connect(),
          ),
          if (c.connectStatus.isNotEmpty) N8Chip(c.connectStatus, small: true),
        ]),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String text, {String ok = 'OK', bool danger = false}) async =>
    await showN8Dialog<bool>(
      context,
      title: title,
      subtitle: text,
      body: (_) => const SizedBox.shrink(),
      actions: (ctx) => [
        N8Button('Abbrechen', onPressed: () => Navigator.pop(ctx, false)),
        N8Button(ok, kind: danger ? N8BtnKind.danger : N8BtnKind.primary, onPressed: () => Navigator.pop(ctx, true)),
      ],
    ) ??
    false;

Future<String?> askText(BuildContext context, String title, {String label = 'Name', String value = ''}) {
  var v = value;
  return showN8Dialog<String>(
    context,
    title: title,
    body: (_) => N8Field(label: label, value: value, onChanged: (s) => v = s),
    actions: (ctx) => [
      N8Button('Abbrechen', onPressed: () => Navigator.pop(ctx)),
      N8Button('OK', kind: N8BtnKind.primary, onPressed: () => Navigator.pop(ctx, v.trim())),
    ],
  );
}

const zipTypes = [
  XTypeGroup(label: 'ZIP', extensions: ['zip']),
];
const binTypes = [
  XTypeGroup(label: 'Firmware', extensions: ['bin']),
];
const fapTypes = [
  XTypeGroup(label: 'Flipper-App', extensions: ['fap']),
];

Future<String?> pickFile([List<XTypeGroup> types = const []]) async => (await openFile(acceptedTypeGroups: types))?.path;
Future<List<String>> pickFiles() async => [for (final f in await openFiles()) f.path];
Future<String?> pickDir() => getDirectoryPath();
Future<String?> pickSave(String name) async => (await getSaveLocation(suggestedName: name))?.path;
