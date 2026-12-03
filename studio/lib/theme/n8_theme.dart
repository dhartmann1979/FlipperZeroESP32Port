// N8 Theme 2 für Flutter (aus dem N8 Client übernommen) – Farbprofile, Glas-Optik und Schriften der
// N8schicht-Portale. Zusätzlich das Profil „T-Embed“ in Bernstein wie das Display des Ports (Standard).

import 'package:material_ui/material_ui.dart';

class N8Preset {
  final String key, name;
  final Color accent, accent2, background, glow1, glow2, glow3, text, panel;
  const N8Preset(this.key, this.name, this.accent, this.accent2, this.background, this.glow1, this.glow2, this.glow3,
      this.text, this.panel);
  bool get light => background.computeLuminance() > 0.5;
}

/// Farbprofile aus n8-theme.js, davor „T-Embed“.
const List<N8Preset> n8Presets = [
  N8Preset('tembed', 'T-Embed', Color(0xFFFF8A1F), Color(0xFFFFC46B), Color(0xFF0B0704), Color(0xFFFF7A00),
      Color(0xFFE0441B), Color(0xFFFFB020), Color(0xFFFFF4E8), Color(0xFFFFF1E2)),
  N8Preset('n8', 'N8 Night', Color(0xFF5AC8FA), Color(0xFF9BD8FF), Color(0xFF070B17), Color(0xFF0A84FF),
      Color(0xFFBF5AF2), Color(0xFF30D158), Color(0xFFF5F7FB), Color(0xFFFFFFFF)),
  N8Preset('ocean', 'Ocean', Color(0xFF22D3EE), Color(0xFF99F6E4), Color(0xFF04121C), Color(0xFF0EA5E9),
      Color(0xFF14B8A6), Color(0xFF3B82F6), Color(0xFFEFFBFA), Color(0xFFE6FFFB)),
  N8Preset('aurora', 'Aurora', Color(0xFF34D399), Color(0xFFBEF264), Color(0xFF04130E), Color(0xFF10B981),
      Color(0xFF22D3EE), Color(0xFFA3E635), Color(0xFFF0FDF4), Color(0xFFECFDF5)),
  N8Preset('ember', 'Ember', Color(0xFFFB923C), Color(0xFFFDE68A), Color(0xFF140906), Color(0xFFF97316),
      Color(0xFFEF4444), Color(0xFFFACC15), Color(0xFFFFF7ED), Color(0xFFFFF1E6)),
  N8Preset('violet', 'Violet', Color(0xFFC084FC), Color(0xFFF0ABFC), Color(0xFF0D0918), Color(0xFF8B5CF6),
      Color(0xFFEC4899), Color(0xFF6366F1), Color(0xFFFAF5FF), Color(0xFFF5ECFF)),
  N8Preset('graphite', 'Graphite', Color(0xFFA3B1C6), Color(0xFFE2E8F0), Color(0xFF0B0C0F), Color(0xFF64748B),
      Color(0xFF475569), Color(0xFF94A3B8), Color(0xFFF1F5F9), Color(0xFFFFFFFF)),
  N8Preset('daylight', 'Daylight', Color(0xFF0A6FD6), Color(0xFF5E5CE6), Color(0xFFEEF3F9), Color(0xFF7CC4FF),
      Color(0xFFD6B4FF), Color(0xFF9DE8B6), Color(0xFF152235), Color(0xFFFFFFFF)),
];

N8Preset presetByKey(String k) => n8Presets.firstWhere((p) => p.key == k, orElse: () => n8Presets.first);

class N8Font {
  final String key, name, family, note;
  const N8Font(this.key, this.name, this.family, this.note);
}

/// Schriften (selbst eingebunden, OFL 1.1).
const List<N8Font> n8Fonts = [
  N8Font('plex', 'IBM Plex Sans', 'IBMPlexSans', 'Technisch und sehr gut lesbar – Standard'),
  N8Font('system', 'System', '', 'Schrift des Geräts'),
];

const String n8Mono = 'JetBrainsMono';

/// Statusfarben wie in app.css / n8-header.css.
class N8Colors {
  static const green = Color(0xFF30D158);
  static const amber = Color(0xFFFFD60A);
  static const orange = Color(0xFFFF9F0A);
  static const red = Color(0xFFFF453A);
  static const blue = Color(0xFF0A84FF);
  static const violet = Color(0xFFBF5AF2);
  static const indigo = Color(0xFF5E5CE6);
  static const grey = Color(0xFF8E8E93);
}

/// Aktuelles Erscheinungsbild – wird über [N8Scope] an alle Widgets gereicht.
class N8Look {
  final N8Preset preset;
  final N8Font font;
  final double scale;
  final bool effects; // Glas-Unschärfe (aus: schwache Geräte, PoC)
  const N8Look(this.preset, this.font, {this.scale = 1.0, this.effects = true});

  bool get light => preset.light;
  Color get accent => preset.accent;
  Color get accent2 => preset.accent2;
  Color get text => preset.text;
  Color get textDim => preset.text.withValues(alpha: light ? 0.66 : 0.62);
  Color get textFaint => preset.text.withValues(alpha: 0.42);
  Color get glassBg => light ? Colors.white.withValues(alpha: 0.62) : Colors.white.withValues(alpha: 0.055);
  Color get glassStrong => light ? Colors.white.withValues(alpha: 0.82) : Colors.white.withValues(alpha: 0.09);
  Color get glassBorder => light ? const Color(0x1F0B1730) : Colors.white.withValues(alpha: 0.12);
  Color get glassHighlight => light ? Colors.white.withValues(alpha: 0.7) : Colors.white.withValues(alpha: 0.18);
  Color get headerBg => light ? Colors.white.withValues(alpha: 0.74) : surface(.08).withValues(alpha: 0.62);
  Color get stripBg => light ? Colors.white.withValues(alpha: 0.78) : surface(.04).withValues(alpha: 0.72);
  Color get inputBg => light ? Colors.black.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.28);
  Color get popupBg => light ? Colors.white.withValues(alpha: 0.97) : surface(.07).withValues(alpha: 0.97);
  Color get accentSoft => accent.withValues(alpha: 0.18);
  Color get accentBorder => accent.withValues(alpha: 0.40);
  /// Dunkle Fläche aus dem Profil-Hintergrund (passt zu jedem Farbprofil).
  Color surface(double lift) => Color.lerp(preset.background, Colors.white, lift)!;
  String? get family => font.family.isEmpty ? null : font.family;

  LinearGradient get accentGradient => LinearGradient(colors: [accent, Color.lerp(accent, accent2, 0.65)!]);
  LinearGradient get titleGradient =>
      LinearGradient(colors: [text, light ? Color.lerp(accent2, Colors.black, 0.15)! : Color.lerp(accent2, Colors.white, .25)!]);

  ThemeData materialTheme() {
    final base = light ? ThemeData.light(useMaterial3: true) : ThemeData.dark(useMaterial3: true);
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: light ? Brightness.light : Brightness.dark,
      primary: accent,
      secondary: accent2,
      surface: light ? const Color(0xFFF7FAFE) : surface(.07),
    );
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: preset.background,
      textTheme: base.textTheme.apply(fontFamily: family, bodyColor: text, displayColor: text),
      focusColor: accent.withValues(alpha: .28),
      hoverColor: accent.withValues(alpha: .10),
      iconTheme: IconThemeData(color: text),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: popupBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: glassBorder)),
        textStyle: TextStyle(color: text, fontFamily: family, fontSize: 12.5),
      ),
      dialogTheme: DialogThemeData(backgroundColor: Colors.transparent, elevation: 0),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: popupBg,
        contentTextStyle: TextStyle(color: text, fontFamily: family),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: glassBorder)),
      ),
      sliderTheme: SliderThemeData(activeTrackColor: accent, thumbColor: accent, inactiveTrackColor: glassBorder),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? accent : N8Colors.grey.withValues(alpha: .35)),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      scrollbarTheme: ScrollbarThemeData(thumbColor: WidgetStateProperty.all(text.withValues(alpha: .22))),
      popupMenuTheme: PopupMenuThemeData(
        color: popupBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: glassBorder)),
        textStyle: TextStyle(color: text, fontFamily: family, fontWeight: FontWeight.w600, fontSize: 13),
      ),
    );
  }
}

class N8Scope extends InheritedWidget {
  final N8Look look;
  const N8Scope({super.key, required this.look, required super.child});
  static N8Look of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<N8Scope>()!.look;
  @override
  bool updateShouldNotify(N8Scope old) => old.look != look;
}
