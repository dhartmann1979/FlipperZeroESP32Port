// Bausteine im Die-N8schicht-Design: Glas-Karten, Kopfzeile mit Statusleiste, Chips, Knöpfe, Tabs,
// Baum-Menü, Eingabefelder, Pegelanzeige – Gegenstücke zu app.css, n8-header.css und n8-kit.css.

import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../theme/n8_theme.dart';

/// Seitenhintergrund mit den drei farbigen Lichthöfen.
class N8Background extends StatelessWidget {
  final Widget child;
  const N8Background({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final p = l.preset;
    final a = l.light ? 0.30 : 0.35;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [p.background, Color.lerp(p.background, l.light ? Colors.white : const Color(0xFF0B1224), .6)!],
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.85, -1.2),
                  radius: 1.15,
                  colors: [
                    p.glow1.withValues(alpha: a),
                    p.glow1.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(1.0, -1.0),
                  radius: 1.0,
                  colors: [
                    p.glow2.withValues(alpha: a * .8),
                    p.glow2.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, 1.25),
                  radius: 1.0,
                  colors: [
                    p.glow3.withValues(alpha: a * .5),
                    p.glow3.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(child: child),
        ],
      ),
    );
  }
}

/// Glas-Fläche (.glass / .card).
class Glass extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final Gradient? gradient;
  final Color? borderColor;
  final List<BoxShadow>? glow;
  final bool blur;
  const Glass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 14),
    this.radius = 22,
    this.color,
    this.gradient,
    this.borderColor,
    this.glow,
    this.blur = true,
  });
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: gradient == null ? (color ?? l.glassBg) : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? l.glassBorder),
        boxShadow:
            glow ??
            [
              BoxShadow(
                color: Colors.black.withValues(alpha: l.light ? .08 : .35),
                blurRadius: 40,
                offset: const Offset(0, 10),
              ),
            ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .02, .03],
          colors: [l.glassHighlight, l.glassHighlight.withValues(alpha: 0), Colors.transparent],
        ),
      ),
      child: child,
    );
    if (!blur || !l.effects || MediaQuery.sizeOf(context).shortestSide < 360) return box;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22), child: box),
    );
  }
}

/// Text mit Farbverlauf (Titel wie .brand h1).
class GradientText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final Gradient gradient;
  const GradientText(this.text, {super.key, required this.style, required this.gradient});
  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.srcIn,
    shaderCallback: (r) => gradient.createShader(Offset.zero & r.size),
    child: Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}

class N8Logo extends StatelessWidget {
  final double size;
  const N8Logo({super.key, this.size = 56});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size / 4),
        boxShadow: [BoxShadow(color: l.accent.withValues(alpha: .35), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: SvgPicture.asset('assets/brand/port-studio-icon.svg', width: size, height: size),
    );
  }
}

enum N8Tone { ok, warn, bad, info, idle, plain }

Color toneColor(N8Tone t) => switch (t) {
  N8Tone.ok => N8Colors.green,
  N8Tone.warn => N8Colors.amber,
  N8Tone.bad => N8Colors.red,
  N8Tone.info => N8Colors.blue,
  _ => N8Colors.grey,
};

/// Statuspunkt mit Glühen.
class StatusDot extends StatefulWidget {
  final N8Tone tone;
  final double size;
  const StatusDot(this.tone, {super.key, this.size = 7});
  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 2));
  @override
  void initState() {
    super.initState();
    if (widget.tone == N8Tone.bad) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(StatusDot old) {
    super.didUpdateWidget(old);
    if (widget.tone == N8Tone.bad && !_c.isAnimating) _c.repeat(reverse: true);
    if (widget.tone != N8Tone.bad && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = toneColor(widget.tone);
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Opacity(
        opacity: widget.tone == N8Tone.bad ? 1 - _c.value * .55 : 1,
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: c,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: c.withValues(alpha: .8), blurRadius: 6)],
          ),
        ),
      ),
    );
  }
}

/// Eintrag der Statusleiste unter der Kopfzeile (.n8-ss).
class StripItem {
  final N8Tone tone;
  final String label;
  final String? value;
  final VoidCallback? onTap;
  final bool long;
  const StripItem(this.tone, this.label, {this.value, this.onTap, this.long = false});
}

/// Kopfzeile + Statusleiste (N8 Header 2).
class N8TopBar extends StatelessWidget {
  final Widget brand;
  final Widget menu;
  final List<Widget> actions;
  final List<StripItem> strip;
  final List<StripItem> stripRight;
  final bool compact;
  final bool tiny;
  const N8TopBar({
    super.key,
    required this.brand,
    required this.menu,
    required this.actions,
    required this.strip,
    this.stripRight = const [],
    this.compact = false,
    this.tiny = false,
  });

  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    // Abstand zwischen den Knöpfen rechts (z. B. „Anordnung bearbeiten“ und „Trennen“)
    final gap = tiny ? 6.0 : (compact ? 8.0 : 12.0);
    final acts = <Widget>[
      for (var i = 0; i < actions.length; i++) ...[if (i > 0) SizedBox(width: gap), actions[i]],
    ];
    final header = Glass(
      radius: tiny ? 14 : 22,
      color: l.headerBg,
      padding: EdgeInsets.symmetric(horizontal: tiny ? 6 : (compact ? 10 : 16), vertical: tiny ? 4 : (compact ? 8 : 10)),
      child: tiny
          ? Row(
              children: [
                brand,
                const SizedBox(width: 6),
                Expanded(child: Center(child: menu)),
                ...acts,
              ],
            )
          : compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: brand),
                    ...acts,
                  ],
                ),
                SizedBox(height: tiny ? 4 : 8),
                Center(child: menu),
              ],
            )
          // Menü genau in der Mitte der Kopfzeile: links Marke, rechts Aktionen, beide Seiten gleich breit
          : LayoutBuilder(
              builder: (_, c) => Row(
                children: [
                  Expanded(
                    child: Align(alignment: Alignment.centerLeft, child: brand),
                  ),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: c.maxWidth * .56),
                    child: menu,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Row(mainAxisSize: MainAxisSize.min, children: acts),
                    ),
                  ),
                ],
              ),
            ),
    );
    Widget item(StripItem s) {
      final t = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (s.tone != N8Tone.plain) ...[StatusDot(s.tone), const SizedBox(width: 6)],
          Text(
            s.label,
            style: TextStyle(
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w600,
              color: s.tone == N8Tone.ok || s.tone == N8Tone.bad ? l.text : l.textDim,
            ),
          ),
          if (s.value != null) ...[
            const SizedBox(width: 4),
            Text(
              s.value!,
              style: TextStyle(fontSize: compact ? 10.5 : 11.5, fontWeight: FontWeight.w700, color: l.accent),
            ),
          ],
        ],
      );
      return s.onTap == null ? t : InkWell(onTap: s.onTap, child: t);
    }

    final strips = Container(
      height: compact ? 20 : 22,
      margin: EdgeInsets.symmetric(horizontal: compact ? 12 : 24),
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
      decoration: BoxDecoration(
        color: l.stripBg,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(14)),
        border: Border(
          left: BorderSide(color: l.glassBorder),
          right: BorderSide(color: l.glassBorder),
          bottom: BorderSide(color: l.glassBorder),
        ),
      ),
      child: Row(
        children: [
          // nur Punkte, die ganz hineinpassen (wichtigste zuerst) – nichts wird am Rand abgeschnitten
          Expanded(
            child: FitRow(
              height: compact ? 20 : 22,
              spacing: compact ? 12 : 16,
              children: [for (final s in strip.where((s) => !(compact && s.long))) item(s)],
            ),
          ),
          for (final s in stripRight.where((s) => !(compact && s.long))) ...[SizedBox(width: compact ? 10 : 16), item(s)],
        ],
      ),
    );
    if (tiny) {
      // Kleine Displays: Statusleiste nur mit den wichtigsten Punkten
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Container(
            height: 18,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: l.stripBg,
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(10)),
              border: Border(
                left: BorderSide(color: l.glassBorder),
                right: BorderSide(color: l.glassBorder),
                bottom: BorderSide(color: l.glassBorder),
              ),
            ),
            child: FitRow(height: 18, spacing: 10, children: [for (final s in strip.where((s) => !s.long)) item(s)]),
          ),
        ],
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, strips]);
  }
}

/// Menüpunkt der Kopfzeile (Pille).
class N8MenuItem {
  final String key, label;
  final IconData icon;
  final int badge;
  final bool admin;
  const N8MenuItem(this.key, this.label, this.icon, {this.badge = 0, this.admin = false});
}

class N8Menu extends StatelessWidget {
  final List<N8MenuItem> items;
  final String active;
  final ValueChanged<String> onSelect;
  final bool compact;
  final bool tiny;
  const N8Menu({
    super.key,
    required this.items,
    required this.active,
    required this.onSelect,
    this.compact = false,
    this.tiny = false,
  });
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    Widget pill(N8MenuItem m) {
      final on = m.key == active;
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: tiny ? 1 : 3),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => onSelect(m.key),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: tiny ? 7 : (compact ? 11 : 15), vertical: tiny ? 5 : (compact ? 7 : 8)),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: on ? l.accentSoft : Colors.transparent,
                border: m.admin
                    ? Border.all(color: l.accent.withValues(alpha: .45), width: 1)
                    : Border.all(color: on ? l.accentBorder : Colors.transparent),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(m.icon, size: compact ? 16 : 17, color: on ? l.text : l.textDim),
                  if (!tiny && (!compact || on) && m.label.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      m.label,
                      style: TextStyle(fontSize: compact ? 13 : 14, fontWeight: FontWeight.w600, color: on ? l.text : l.textDim),
                    ),
                  ],
                  if (m.badge > 0) ...[const SizedBox(width: 6), CountBadge(m.badge)],
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Passt die Beschriftung des aktiven Reiters nicht mehr in die Breite, zeigt das Menü nur Symbole (mit Tooltip) –
    // statt den Text am Rand abzuschneiden.
    return LayoutBuilder(
      builder: (context, c) {
        double textW(String t) => (TextPainter(
          text: TextSpan(
            text: t,
            style: TextStyle(fontSize: compact ? 13 : 14, fontWeight: FontWeight.w600, fontFamily: l.family),
          ),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout()).width;
        final padH = tiny ? 7.0 : (compact ? 11.0 : 15.0), gap = tiny ? 2.0 : 6.0;
        // Stufe 2 = alle Beschriftungen (bzw. kompakt: die des aktiven Reiters), 1 = nur der aktive Reiter, 0 = nur Symbole
        double need(int level) => items.fold(0.0, (sum, m) {
          final showLabel = !tiny && (level == 2 ? (!compact || m.key == active) : (level == 1 && m.key == active));
          return sum + 2 * padH + (compact ? 16 : 17) + gap + 2 + (showLabel ? 6 + textW(m.label) : 0) + (m.badge > 0 ? 30 : 0);
        });
        final level = !c.maxWidth.isFinite || need(2) <= c.maxWidth ? 2 : (need(1) <= c.maxWidth ? 1 : 0);
        Widget p(N8MenuItem m) =>
            Tooltip(message: m.label, child: level == 2 || (level == 1 && m.key == active) ? pill(m) : _iconOnly(pill, m));
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: [for (final m in items) p(m)]),
        );
      },
    );
  }
}

/// Eine Zeile, die nur Einträge zeigt, die ganz hineinpassen (in der gegebenen Reihenfolge, wichtigste zuerst) –
/// statt den letzten am Rand abzuschneiden oder seitlich blättern zu lassen.
class FitRow extends StatelessWidget {
  final List<Widget> children;
  final double height, spacing;
  const FitRow({super.key, required this.children, required this.height, this.spacing = 12});
  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minHeight: 0,
        maxHeight: double.infinity,
        child: Wrap(
          spacing: spacing,
          runSpacing: height,
          children: [
            for (final c in children)
              SizedBox(
                height: height,
                child: Row(mainAxisSize: MainAxisSize.min, children: [c]),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Reiter ohne Beschriftung (wenn die Breite nicht reicht).
Widget _iconOnly(Widget Function(N8MenuItem) pill, N8MenuItem m) =>
    pill(N8MenuItem(m.key, '', m.icon, badge: m.badge, admin: m.admin));

class CountBadge extends StatelessWidget {
  final int n;
  const CountBadge(this.n, {super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(color: N8Colors.red, borderRadius: BorderRadius.circular(999)),
    child: Text(
      n > 99 ? '99+' : '$n',
      style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
    ),
  );
}

/// Chip (.chip ok/warn/bad/info).
class N8Chip extends StatelessWidget {
  final String text;
  final N8Tone tone;
  final IconData? icon;
  final bool small;
  const N8Chip(this.text, {super.key, this.tone = N8Tone.plain, this.icon, this.small = false});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final (bg, fg, bd) = switch (tone) {
      N8Tone.ok => (
        N8Colors.green.withValues(alpha: .22),
        l.light ? const Color(0xFF16803A) : const Color(0xFF7EF0A0),
        N8Colors.green.withValues(alpha: .45),
      ),
      N8Tone.warn => (
        N8Colors.amber.withValues(alpha: .18),
        l.light ? const Color(0xFF8A6A00) : const Color(0xFFFFE36A),
        N8Colors.amber.withValues(alpha: .4),
      ),
      N8Tone.bad => (
        N8Colors.red.withValues(alpha: .22),
        l.light ? const Color(0xFFB3261E) : const Color(0xFFFF8A80),
        N8Colors.red.withValues(alpha: .45),
      ),
      N8Tone.info => (
        N8Colors.blue.withValues(alpha: .22),
        l.light ? const Color(0xFF0A5BB8) : const Color(0xFF9BD0FF),
        N8Colors.blue.withValues(alpha: .45),
      ),
      _ => (l.glassBg, l.text, l.glassBorder),
    };
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 9 : 13, vertical: small ? 3 : 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: bd),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: small ? 12 : 14, color: fg), const SizedBox(width: 5)],
          // lieber umbrechen als abschneiden
          Flexible(
            child: Text(
              text,
              softWrap: true,
              maxLines: 3,
              style: TextStyle(color: fg, fontSize: small ? 11 : 13, fontWeight: FontWeight.w600, height: 1.2),
            ),
          ),
        ],
      ),
    );
  }
}

enum N8BtnKind { normal, primary, danger, good }

/// Knopf (.btn / .btn.primary / .btn.danger / .btn.good).
class N8Button extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final N8BtnKind kind;
  final bool small;
  final bool expand;
  const N8Button(
    this.label, {
    super.key,
    this.icon,
    this.onPressed,
    this.kind = N8BtnKind.normal,
    this.small = false,
    this.expand = false,
  });
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final (Gradient? g, Color bg, Color fg, Color bd) = switch (kind) {
      N8BtnKind.primary => (l.accentGradient, Colors.transparent, Colors.white, Colors.white.withValues(alpha: .25)),
      N8BtnKind.danger => (
        null,
        N8Colors.red.withValues(alpha: .25),
        l.light ? const Color(0xFFB3261E) : const Color(0xFFFFB3AD),
        N8Colors.red.withValues(alpha: .5),
      ),
      N8BtnKind.good => (
        null,
        N8Colors.green.withValues(alpha: .25),
        l.light ? const Color(0xFF16803A) : const Color(0xFF9FF5B8),
        N8Colors.green.withValues(alpha: .5),
      ),
      _ => (null, l.glassStrong, l.text, l.glassBorder),
    };
    final disabled = onPressed == null;
    // nur Symbol: runder, symmetrischer Knopf (gleiche Abstände auf allen Seiten)
    if (label.isEmpty && icon != null) {
      final d = small ? 34.0 : 38.0;
      return Opacity(
        opacity: disabled ? .45 : 1,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: Container(
              width: d,
              height: d,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: g,
                color: g == null ? bg : null,
                shape: BoxShape.circle,
                border: Border.all(color: bd),
              ),
              child: Icon(icon, size: small ? 17 : 19, color: fg),
            ),
          ),
        ),
      );
    }
    final child = Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 11 : 15, vertical: small ? 5 : 8),
      decoration: BoxDecoration(
        gradient: g,
        color: g == null ? bg : null,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: bd),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[Icon(icon, size: small ? 14 : 16, color: fg), const SizedBox(width: 6)],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: small ? 12 : 13.5),
            ),
          ),
        ],
      ),
    );
    return Opacity(
      opacity: disabled ? .45 : 1,
      child: Material(
        color: Colors.transparent,
        child: InkWell(borderRadius: BorderRadius.circular(999), onTap: onPressed, child: child),
      ),
    );
  }
}

/// Segment-Umschalter (.seg / .tabs).
class N8Seg<T> extends StatelessWidget {
  final List<(T, String)> items;
  final T value;
  final ValueChanged<T> onChanged;
  const N8Seg({super.key, required this.items, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: l.light ? Colors.black.withValues(alpha: .04) : Colors.white.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: l.glassBorder),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (v, label) in items)
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => onChanged(v),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: v == value ? l.accentSoft : Colors.transparent,
                    border: Border.all(color: v == value ? l.accentBorder : Colors.transparent),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: v == value ? l.text : l.textDim),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Abschnittsüberschrift (.section-header).
class SectionHeader extends StatelessWidget {
  final String text;
  final String? count;
  final Widget? trailing;
  final IconData? icon;
  const SectionHeader(this.text, {super.key, this.count, this.trailing, this.icon});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Row(
        children: [
          if (icon != null) ...[Icon(icon, size: 15, color: l.textDim), const SizedBox(width: 7)],
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    text.toUpperCase(),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: l.textDim, fontSize: 12.5, letterSpacing: 1.0, fontWeight: FontWeight.w600),
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    count!,
                    style: TextStyle(color: l.accent, fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class N8Field extends StatefulWidget {
  final String label;
  final String? hint;
  final String? help;
  final String value;
  final ValueChanged<String> onChanged;
  final IconData? icon;
  final bool password;
  final TextInputType? keyboard;
  final List<TextInputFormatter>? formatters;
  final bool mono;
  const N8Field({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    this.help,
    this.icon,
    this.password = false,
    this.keyboard,
    this.formatters,
    this.mono = false,
  });
  @override
  State<N8Field> createState() => _N8FieldState();
}

class _N8FieldState extends State<N8Field> {
  late final TextEditingController _c = TextEditingController(text: widget.value);
  bool _show = false;
  @override
  void didUpdateWidget(N8Field old) {
    super.didUpdateWidget(old);
    if (widget.value != _c.text &&
        !(FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<_N8FieldState>() == this)) {
      _c.text = widget.value;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: l.textDim),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _c,
          onChanged: widget.onChanged,
          obscureText: widget.password && !_show,
          keyboardType: widget.keyboard,
          inputFormatters: widget.formatters,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: l.text, fontFamily: widget.mono ? n8Mono : l.family),
          cursorColor: l.accent,
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            hintStyle: TextStyle(color: l.textFaint),
            filled: true,
            fillColor: l.inputBg,
            prefixIcon: widget.icon == null ? null : Icon(widget.icon, size: 18, color: l.textDim),
            suffixIcon: widget.password
                ? IconButton(
                    icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18, color: l.textDim),
                    onPressed: () => setState(() => _show = !_show),
                  )
                : null,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide(color: l.glassBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide(color: l.accent, width: 1.4),
            ),
          ),
        ),
        if (widget.help != null) ...[
          const SizedBox(height: 5),
          Text(widget.help!, style: TextStyle(fontSize: 11.5, color: l.textDim, height: 1.35)),
        ],
      ],
    );
  }
}

/// Schalter mit Beschriftung (.n8t-switch).
class N8Switch extends StatelessWidget {
  final String label;
  final String? help;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const N8Switch({super.key, required this.label, required this.value, required this.onChanged, this.help});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Transform.scale(
              scale: .82,
              child: Switch(value: value, onChanged: onChanged),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: l.text),
                  ),
                  if (help != null) Text(help!, style: TextStyle(fontSize: 11.5, color: l.textDim, height: 1.3)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Schieberegler mit Wertanzeige (.n8t-slider).
class N8Slider extends StatelessWidget {
  final String label;
  final String valueText;
  final double value, min, max;
  final int? divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final String? help;
  const N8Slider({
    super.key,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.onChangeEnd,
    this.help,
  });
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 12.5, color: l.text, fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              valueText,
              style: TextStyle(fontSize: 12.5, color: l.accent, fontWeight: FontWeight.w700, fontFamily: n8Mono),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(trackHeight: 4, overlayShape: SliderComponentShape.noOverlay),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
        ),
        if (help != null) Text(help!, style: TextStyle(fontSize: 11, color: l.textDim)),
      ],
    );
  }
}

/// Eintrag einer Auswahlliste: erste Zeile Titel, optional zweite Zeile (nach „\n“) als Untertitel – umbricht statt
/// abzuschneiden.
class _SelectLabel extends StatelessWidget {
  final String text;
  final N8Look l;
  final bool selected;
  const _SelectLabel(this.text, this.l, {this.selected = false});
  @override
  Widget build(BuildContext context) {
    final i = text.indexOf('\n');
    final title = i < 0 ? text : text.substring(0, i), sub = i < 0 ? '' : text.substring(i + 1);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            softWrap: true,
            maxLines: selected ? 2 : 3,
            overflow: selected ? TextOverflow.ellipsis : TextOverflow.visible,
            style: TextStyle(color: l.text, fontSize: 14, fontWeight: FontWeight.w600, height: 1.25),
          ),
          if (sub.isNotEmpty)
            Text(
              sub,
              softWrap: true,
              maxLines: selected ? 2 : 4,
              overflow: selected ? TextOverflow.ellipsis : TextOverflow.visible,
              style: TextStyle(color: l.textDim, fontSize: 12, height: 1.3),
            ),
        ],
      ),
    );
  }
}

/// Auswahlliste im Glas-Stil.
class N8Select<T> extends StatelessWidget {
  final String label;
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T?> onChanged;
  final String? help;
  const N8Select({super.key, required this.label, required this.value, required this.items, required this.onChanged, this.help});
  @override
  Widget build(BuildContext context) {
    final l = N8Scope.of(context);
    final has = items.any((e) => e.$1 == value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: l.textDim),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: l.inputBg,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: l.glassBorder),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              isExpanded: true,
              value: has ? value : null,
              dropdownColor: l.popupBg,
              borderRadius: BorderRadius.circular(14),
              iconEnabledColor: l.textDim,
              style: TextStyle(color: l.text, fontSize: 14, fontFamily: l.family, fontWeight: FontWeight.w500),
              // Einträge mit „Titel\nUntertitel“: zweizeilig, nichts wird abgeschnitten; die Höhe passt sich an
              itemHeight: null,
              isDense: false,
              items: [for (final (v, t) in items) DropdownMenuItem<T>(value: v, child: _SelectLabel(t, l))],
              selectedItemBuilder: (_) => [
                for (final (_, t) in items) Align(alignment: Alignment.centerLeft, child: _SelectLabel(t, l, selected: true)),
              ],
              onChanged: onChanged,
            ),
          ),
        ),
        if (help != null) ...[const SizedBox(height: 5), Text(help!, style: TextStyle(fontSize: 11.5, color: l.textDim))],
      ],
    );
  }
}

/// Baum-Menü für Einstellungen (.n8-tree): Gruppen standardmäßig zugeklappt.

/// Modales Fenster im Stil des N8-Login-Fensters (.n8-login).
Future<T?> showN8Dialog<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required Widget Function(BuildContext) body,
  List<Widget> Function(BuildContext)? actions,
  double width = 440,
}) {
  return showDialog<T>(
    context: context,
    barrierColor: const Color(0xFF050812).withValues(alpha: .55),
    builder: (ctx) {
      final l = N8Scope.of(context);
      return N8Scope(
        look: l,
        child: Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: l.light
                      ? [Colors.white, const Color(0xFFF1F5FB)]
                      : [l.surface(.12).withValues(alpha: .97), l.surface(.04).withValues(alpha: .98)],
                ),
                border: Border.all(color: l.glassBorder),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .55), blurRadius: 90, offset: const Offset(0, 30))],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      height: 3,
                      decoration: BoxDecoration(gradient: LinearGradient(colors: [l.accent, l.accent2])),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(26, 22, 26, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              title,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: l.text),
                            ),
                            if (subtitle != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                subtitle,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 13, color: l.textDim, height: 1.45),
                              ),
                            ],
                            const SizedBox(height: 14),
                            body(ctx),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: actions?.call(ctx) ?? [N8Button('Schließen', onPressed: () => Navigator.pop(ctx))],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
