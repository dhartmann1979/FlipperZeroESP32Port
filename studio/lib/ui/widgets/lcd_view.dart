// Live-Bild des Geräts (128×64) im Stil des T-Embed-Displays: Pixel auf Bernstein.

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../device/device.dart';
import '../../theme/n8_theme.dart';

const lcdOn = Color(0xFF1A0E02);

class LcdPainter extends CustomPainter {
  final Uint8List? frame;
  final Color bg, fg;
  LcdPainter(this.frame, this.bg, this.fg);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final f = frame;
    if (f == null) return;
    final px = size.width / 128, py = size.height / 64;
    final paint = Paint()..color = fg;
    final rows = frameToRows(f);
    for (var y = 0; y < 64; y++) {
      final r = rows[y];
      var x = 0;
      while (x < 128) {
        if (!r[x]) {
          x++;
          continue;
        }
        final start = x;
        while (x < 128 && r[x]) {
          x++;
        }
        canvas.drawRect(Rect.fromLTWH(start * px, y * py, (x - start) * px + .25, py + .25), paint);
      }
    }
  }

  @override
  bool shouldRepaint(LcdPainter old) => old.frame != frame || old.bg != bg || old.fg != fg;
}

class LcdView extends StatelessWidget {
  final ValueListenable<Uint8List?> frame;
  final String? placeholder;
  const LcdView({super.key, required this.frame, this.placeholder});

  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final bg = l.accent;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF111111),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: l.glassBorder),
        boxShadow: [BoxShadow(color: bg.withValues(alpha: .28), blurRadius: 30)],
      ),
      child: AspectRatio(
        aspectRatio: 2,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: ValueListenableBuilder<Uint8List?>(
            valueListenable: frame,
            builder: (_, f, _) => Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: LcdPainter(f, bg, lcdOn)),
                if (f == null && placeholder != null)
                  Center(
                    child: Text(
                      placeholder!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: lcdOn, fontFamily: n8Mono, fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bildschirmfoto als PNG (vergrößert, ohne Glättung).
Future<Uint8List> lcdPng(Uint8List frame, Color bg, {int scale = 4}) async {
  final rec = ui.PictureRecorder();
  final size = Size(128.0 * scale, 64.0 * scale);
  LcdPainter(frame, bg, lcdOn).paint(Canvas(rec), size);
  final img = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}
