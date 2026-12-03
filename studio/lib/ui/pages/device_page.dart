// Gerät: Live-Bild mit Steuerkreuz, Statuswerte, Neustart und Uhrzeit.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/controller.dart';
import '../../theme/n8_theme.dart';
import '../common.dart';
import '../widgets/lcd_view.dart';
import '../widgets/n8_widgets.dart';

class DevicePage extends StatefulWidget {
  final AppController c;
  const DevicePage(this.c, {super.key});
  @override
  State<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<DevicePage> {
  final _focus = FocusNode();
  AppController get c => widget.c;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent || c.device == null) return KeyEventResult.ignored;
    final k = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowUp => 'up',
      LogicalKeyboardKey.arrowDown => 'down',
      LogicalKeyboardKey.arrowLeft => 'left',
      LogicalKeyboardKey.arrowRight => 'right',
      LogicalKeyboardKey.enter || LogicalKeyboardKey.space => 'ok',
      LogicalKeyboardKey.backspace || LogicalKeyboardKey.escape => 'back',
      _ => null,
    };
    if (k == null) return KeyEventResult.ignored;
    c.press(k, long: HardwareKeyboard.instance.isShiftPressed);
    return KeyEventResult.handled;
  }

  Future<void> _screenshot() async {
    final f = c.frame.value;
    if (f == null) return;
    final png = await lcdPng(f, N8Scope.of(context).accent);
    final ts = DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-');
    final path = await pickSave('screenshot-$ts.png');
    if (path == null) return;
    await File(path).writeAsBytes(png);
    c.say('Bildschirmfoto gespeichert: $path');
  }

  @override
  Widget build(BuildContext context) {
    final d = c.device;
    if (d == null) return PageBody(children: [NeedsDevice(c)]);
    final l = N8Scope.of(context);
    final wide = MediaQuery.sizeOf(context).width > 980;
    final screen = Panel(
      'Bildschirm',
      icon: Icons.monitor,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Live',
            style: TextStyle(color: l.textDim, fontSize: 13, fontWeight: FontWeight.w600),
          ),
          Transform.scale(
            scale: .78,
            child: Switch(value: c.streaming, onChanged: (v) => v ? c.startStream() : c.stopStream()),
          ),
        ],
      ),
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _key,
        child: GestureDetector(
          onTap: _focus.requestFocus,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LcdView(frame: c.frame, placeholder: c.streaming ? 'Warte auf Bild …' : 'Live-Bild aus'),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _Pad(c),
                  const SizedBox(width: 26),
                  Column(
                    children: [
                      N8Button('Zurück', icon: Icons.undo, onPressed: () => c.press('back')),
                      const SizedBox(height: 8),
                      N8Button(
                        'Lang Zurück',
                        icon: Icons.keyboard_return,
                        small: true,
                        onPressed: () => c.press('back', long: true),
                      ),
                      const SizedBox(height: 8),
                      N8Button(
                        'Foto',
                        icon: Icons.photo_camera_outlined,
                        small: true,
                        onPressed: c.frame.value == null ? null : _screenshot,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Tastatur: Pfeile, Enter = OK, Esc/Rück = Zurück, mit Umschalt = langer Druck',
                textAlign: TextAlign.center,
                style: TextStyle(color: l.textFaint, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );

    final info = d.info;
    final p = c.power;
    final sd = c.sdSpace;
    final status = Panel(
      'Gerät',
      icon: Icons.memory,
      trailing: N8Button(
        '',
        icon: Icons.refresh,
        small: true,
        onPressed: () async {
          await c.deviceJob('Geräteinfo', (d, j) => d.deviceInfo(refresh: true), quiet: true);
          await c.refreshStatus();
          c.changed();
        },
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KV('Firmware', '${d.firmwareName} ${d.firmwareVersion}'.trim()),
          KV('Board', d.board),
          KV('Name', info['hardware_name'] ?? ''),
          KV('OTA-Update', d.hasOta ? 'möglich' : 'altes Layout – einmal komplett flashen'),
          KV(
            'API',
            '${info['firmware_api_major'] ?? info['firmware_api.major'] ?? '?'}.${info['firmware_api_minor'] ?? info['firmware_api.minor'] ?? '?'}',
          ),
          if (sd != null) KV('SD-Karte', '${fmtSize(sd.$2)} frei von ${fmtSize(sd.$1)}'),
          if (p['charge_level'] != null || p['charge.level'] != null)
            KV(
              'Akku',
              '${p['charge_level'] ?? p['charge.level']} %${(p['charge_state'] ?? p['charge.state'] ?? '').isEmpty ? '' : ' (${p['charge_state'] ?? p['charge.state']})'}',
            ),
          const SizedBox(height: 14),
          Buttons([
            N8Button(
              'Uhrzeit setzen',
              icon: Icons.schedule,
              small: true,
              onPressed: () => c.deviceJob('Uhrzeit', (d, j) async {
                await d.setDateTimeNow();
                c.say('Uhrzeit vom Rechner übernommen.');
              }),
            ),
            N8Button(
              'Neustart',
              icon: Icons.restart_alt,
              small: true,
              onPressed: () async {
                d.reboot();
                await c.disconnect('Gerät startet neu …');
              },
            ),
            N8Button('Trennen', icon: Icons.link_off, small: true, onPressed: () => c.disconnect()),
          ]),
          const SizedBox(height: 12),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              'Alle Werte',
              style: TextStyle(color: l.textDim, fontSize: 13, fontWeight: FontWeight.w600),
            ),
            children: [
              for (final e in [...info.entries, ...p.entries]) KV(e.key, e.value, mono: true),
            ],
          ),
        ],
      ),
    );

    if (!wide) return PageBody(children: [screen, status]);
    return PageBody(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 6, child: screen),
            const SizedBox(width: 16),
            Expanded(flex: 5, child: status),
          ],
        ),
      ],
    );
  }
}

class _Pad extends StatelessWidget {
  final AppController c;
  const _Pad(this.c);
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    Widget b(String k, IconData i) => GestureDetector(
      onLongPress: () => c.press(k, long: true),
      child: N8Button('', icon: i, onPressed: () => c.press(k)),
    );
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: l.glassBg,
        border: Border.all(color: l.glassBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          b('up', Icons.keyboard_arrow_up),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              b('left', Icons.keyboard_arrow_left),
              const SizedBox(width: 4),
              GestureDetector(
                onLongPress: () => c.press('ok', long: true),
                child: N8Button('', icon: Icons.circle, kind: N8BtnKind.primary, onPressed: () => c.press('ok')),
              ),
              const SizedBox(width: 4),
              b('right', Icons.keyboard_arrow_right),
            ],
          ),
          b('down', Icons.keyboard_arrow_down),
        ],
      ),
    );
  }
}
