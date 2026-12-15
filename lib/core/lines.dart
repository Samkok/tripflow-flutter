import 'package:flutter/material.dart';

/// The Lines look (docs/redesign/looks/README.md, "Look 2 (Lines) as a whole
/// app"): white or near-black ground, black or light rules, one colour per
/// day, Barlow Condensed for headings and buttons, Barlow for text.
///
/// Every colour here was checked against what sits behind it: text at least
/// 4.5 to 1, big type and lines at least 3 to 1.
@immutable
class LinesPalette extends ThemeExtension<LinesPalette> {
  const LinesPalette({
    required this.surface,
    required this.ink,
    required this.quiet,
    required this.rule,
    required this.pale,
    required this.paleStrong,
    required this.tabBar,
    required this.closingFill,
    required this.closingText,
    required this.error,
    required this.days,
  });

  /// Screens, sheets and cards.
  final Color surface;

  /// Text, rules that carry meaning, black buttons (light buttons when dark).
  final Color ink;

  /// Second-line text: "Shrine · 2 h 30", "5 places · in order".
  final Color quiet;

  /// Hairlines between rows and around fields.
  final Color rule;

  /// Pale fills: the "To sort" band, an area band, a quiet chip.
  final Color pale;

  /// A step stronger than [pale]: a pressed chip, the empty part of a bar.
  final Color paleStrong;

  /// The bottom tab bar, a shade darker than the screens.
  final Color tabBar;

  /// "Closes 16:30" badges.
  final Color closingFill;
  final Color closingText;

  final Color error;

  /// One colour per day, in day order; long trips repeat from the start.
  final List<Color> days;

  static const light = LinesPalette(
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF111111),
    quiet: Color(0xFF5E5E59),
    rule: Color(0xFFD9D9D4),
    pale: Color(0xFFF3F3EF),
    paleStrong: Color(0xFFE4E4DF),
    tabBar: Color(0xFF111111),
    closingFill: Color(0xFFFFE08A),
    closingText: Color(0xFF5A3B00),
    error: Color(0xFFB01E31),
    days: [
      Color(0xFFD7263D), // 1 red
      Color(0xFF0057B8), // 2 blue
      Color(0xFF007A53), // 3 green
      Color(0xFFF2A900), // 4 amber (dark text on it)
      Color(0xFF6B3FA0), // 5 purple
      Color(0xFF00788A), // 6 teal
      Color(0xFFC2410C), // 7 orange
      Color(0xFFB0246E), // 8 magenta
      Color(0xFF5C6B12), // 9 olive
      Color(0xFF8A5A00), // 10 brown
    ],
  );

  static const dark = LinesPalette(
    surface: Color(0xFF121211),
    ink: Color(0xFFEDEDE8),
    quiet: Color(0xFFA3A39C),
    rule: Color(0xFF383834),
    pale: Color(0xFF1D1D1B),
    paleStrong: Color(0xFF2A2A27),
    tabBar: Color(0xFF050505),
    closingFill: Color(0xFF4A3A06),
    closingText: Color(0xFFFFD978),
    error: Color(0xFFFF7A8A),
    days: [
      Color(0xFFFF5C70),
      Color(0xFF4C9AFF),
      Color(0xFF2EBD86),
      Color(0xFFF2B21F),
      Color(0xFFB48CFF),
      Color(0xFF22C7D9),
      Color(0xFFFF8A4C),
      Color(0xFFFF6EB4),
      Color(0xFFA8C43A),
      Color(0xFFD9A066),
    ],
  );

  static LinesPalette of(BuildContext context) =>
      Theme.of(context).extension<LinesPalette>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  static LinesPalette forBrightness(Brightness b) =>
      b == Brightness.dark ? dark : light;

  /// The colour of the day at [index] (0 = the trip's first day).
  Color day(int index) => days[index % days.length];

  /// Text and icons drawn on a day colour: white on the darker light-mode
  /// colours, near-black on amber and on every dark-mode colour.
  Color onDay(Color dayColor) => dayColor.computeLuminance() > 0.3
      ? const Color(0xFF121211)
      : Colors.white;

  @override
  LinesPalette copyWith({
    Color? surface,
    Color? ink,
    Color? quiet,
    Color? rule,
    Color? pale,
    Color? paleStrong,
    Color? tabBar,
    Color? closingFill,
    Color? closingText,
    Color? error,
    List<Color>? days,
  }) =>
      LinesPalette(
        surface: surface ?? this.surface,
        ink: ink ?? this.ink,
        quiet: quiet ?? this.quiet,
        rule: rule ?? this.rule,
        pale: pale ?? this.pale,
        paleStrong: paleStrong ?? this.paleStrong,
        tabBar: tabBar ?? this.tabBar,
        closingFill: closingFill ?? this.closingFill,
        closingText: closingText ?? this.closingText,
        error: error ?? this.error,
        days: days ?? this.days,
      );

  @override
  LinesPalette lerp(ThemeExtension<LinesPalette>? other, double t) {
    if (other is! LinesPalette) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return LinesPalette(
      surface: l(surface, other.surface),
      ink: l(ink, other.ink),
      quiet: l(quiet, other.quiet),
      rule: l(rule, other.rule),
      pale: l(pale, other.pale),
      paleStrong: l(paleStrong, other.paleStrong),
      tabBar: l(tabBar, other.tabBar),
      closingFill: l(closingFill, other.closingFill),
      closingText: l(closingText, other.closingText),
      error: l(error, other.error),
      days: t < 0.5 ? days : other.days,
    );
  }
}

/// Type of the Lines look. Headings and buttons are Barlow Condensed in
/// capitals (the caller writes `.toUpperCase()`: capitals are a choice per
/// label, never applied to place names a traveller typed in another script).
abstract final class LinesType {
  static const display = 'Barlow Condensed';
  static const text = 'Barlow';

  /// Screen titles: "KYOTO".
  static TextStyle title(Color color, {double size = 34}) => TextStyle(
        fontFamily: display,
        fontWeight: FontWeight.w700,
        fontSize: size,
        height: 1.0,
        color: color,
      );

  /// Day and section headings: "TUE 16 APR", "TO SORT".
  static TextStyle heading(Color color, {double size = 20}) => TextStyle(
        fontFamily: display,
        fontWeight: FontWeight.w700,
        fontSize: size,
        height: 1.1,
        letterSpacing: 0.2,
        color: color,
      );

  /// Small capitals: "START", "YOUR ORDER", "DOWNTOWN · 2 STOPS".
  static TextStyle eyebrow(Color color, {double size = 12}) => TextStyle(
        fontFamily: display,
        fontWeight: FontWeight.w600,
        fontSize: size,
        letterSpacing: 0.7,
        color: color,
      );

  /// Button labels: "OPTIMIZE DAY 3", "KEEP THIS ROUTE".
  static TextStyle button(Color color, {double size = 16}) => TextStyle(
        fontFamily: display,
        fontWeight: FontWeight.w700,
        fontSize: size,
        letterSpacing: 0.5,
        color: color,
      );

  /// Running text and second lines.
  static TextStyle body(Color color,
          {double size = 14, FontWeight weight = FontWeight.w400}) =>
      TextStyle(
        fontFamily: text,
        fontWeight: weight,
        fontSize: size,
        height: 1.3,
        color: color,
      );
}
