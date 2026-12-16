import 'package:flutter/material.dart';

/// The Lines look (docs/redesign/looks/README.md, "Look 2 (Lines) as a whole
/// app") in colour B, "Sky + day colours" (Sam's pick, 2026-12-16): white or
/// deep-navy ground, navy text and rules, VoyZa blue for actions, cyan for
/// small highlights, one colour per day, Barlow Condensed for headings and
/// buttons, Barlow for text. Boards: build/looks/kit/make_colour.py.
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
    required this.action,
    required this.onAction,
    required this.actionLine,
    required this.actionText,
    required this.accent,
    required this.onAccent,
    required this.closingFill,
    required this.closingText,
    required this.error,
    required this.days,
    required this.dayTints,
  });

  /// Screens, sheets and cards.
  final Color surface;

  /// Text, outlines and rules that carry meaning.
  final Color ink;

  /// Second-line text: "Shrine · 2 h 30", "5 places · in order".
  final Color quiet;

  /// Hairlines between rows and around fields.
  final Color rule;

  /// Pale fills: the "To sort" band, an area band, a quiet chip.
  final Color pale;

  /// A step stronger than [pale]: a pressed chip, the empty part of a bar.
  final Color paleStrong;

  /// The bottom tab bar (white, or the dark ground), with a [rule] on top.
  final Color tabBar;

  /// Filled buttons, switches, selected chips, done marks: VoyZa blue.
  final Color action;

  /// Text and icons on [action] (white in both modes, 4.8 to 1).
  final Color onAction;

  /// Blue borders and heading rules ("All days on the map", the line under
  /// a screen title); brighter in dark mode.
  final Color actionLine;

  /// Blue text: links, the active tab, "OTHER TRIPS".
  final Color actionText;

  /// Cyan highlight chips: "2 OF 4 DAYS IN ORDER", "RECAP", "PRO".
  final Color accent;
  final Color onAccent;

  /// "Closes 16:30" badges.
  final Color closingFill;
  final Color closingText;

  final Color error;

  /// One colour per day, in day order; long trips repeat from the start.
  final List<Color> days;

  /// A pale band in each day's colour (the open day's header), same order.
  final List<Color> dayTints;

  static const light = LinesPalette(
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF0F1F33),
    quiet: Color(0xFF526075),
    rule: Color(0xFFD3DDE8),
    pale: Color(0xFFEAF4FD),
    paleStrong: Color(0xFFD5E7FA),
    tabBar: Color(0xFFFFFFFF),
    action: Color(0xFF1A6FDC),
    onAction: Color(0xFFFFFFFF),
    actionLine: Color(0xFF1A6FDC),
    // A shade deeper than [action] so it passes 4.5 to 1 on the pale fills
    // and day tints too.
    actionText: Color(0xFF1662C4),
    accent: Color(0xFF00B8E6),
    onAccent: Color(0xFF0F1F33),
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
    dayTints: [
      Color(0xFFFBE9EB),
      Color(0xFFE5EEF8),
      Color(0xFFE4F2EB),
      Color(0xFFFEF5DE),
      Color(0xFFEFE9F6),
      Color(0xFFE5F1F3),
      Color(0xFFF9ECE7),
      Color(0xFFF7E9F0),
      Color(0xFFEFF0E7),
      Color(0xFFF3EEE5),
    ],
  );

  static const dark = LinesPalette(
    surface: Color(0xFF0D1622),
    ink: Color(0xFFE6EDF6),
    quiet: Color(0xFF9AA9BD),
    rule: Color(0xFF26344A),
    pale: Color(0xFF14243A),
    paleStrong: Color(0xFF1C3150),
    tabBar: Color(0xFF0D1622),
    action: Color(0xFF1A6FDC),
    onAction: Color(0xFFFFFFFF),
    actionLine: Color(0xFF4C9BFF),
    actionText: Color(0xFF6FAEFF),
    accent: Color(0xFF00B8E6),
    onAccent: Color(0xFF0F1F33),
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
    dayTints: [
      Color(0xFF2E1419),
      Color(0xFF12233B),
      Color(0xFF0F2A22),
      Color(0xFF2E2708),
      Color(0xFF211833),
      Color(0xFF102F3C),
      Color(0xFF2F2628),
      Color(0xFF2F2236),
      Color(0xFF232E25),
      Color(0xFF2A292C),
    ],
  );

  static LinesPalette of(BuildContext context) =>
      Theme.of(context).extension<LinesPalette>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  static LinesPalette forBrightness(Brightness b) =>
      b == Brightness.dark ? dark : light;

  /// The colour of the day at [index] (0 = the trip's first day).
  Color day(int index) => days[index % days.length];

  /// The pale band of the day at [index].
  Color dayTint(int index) => dayTints[index % dayTints.length];

  /// Text and icons drawn on a day colour: white on the darker light-mode
  /// colours, deep navy on amber and on every dark-mode colour.
  Color onDay(Color dayColor) => dayColor.computeLuminance() > 0.3
      ? const Color(0xFF0D1622)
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
    Color? action,
    Color? onAction,
    Color? actionLine,
    Color? actionText,
    Color? accent,
    Color? onAccent,
    Color? closingFill,
    Color? closingText,
    Color? error,
    List<Color>? days,
    List<Color>? dayTints,
  }) =>
      LinesPalette(
        surface: surface ?? this.surface,
        ink: ink ?? this.ink,
        quiet: quiet ?? this.quiet,
        rule: rule ?? this.rule,
        pale: pale ?? this.pale,
        paleStrong: paleStrong ?? this.paleStrong,
        tabBar: tabBar ?? this.tabBar,
        action: action ?? this.action,
        onAction: onAction ?? this.onAction,
        actionLine: actionLine ?? this.actionLine,
        actionText: actionText ?? this.actionText,
        accent: accent ?? this.accent,
        onAccent: onAccent ?? this.onAccent,
        closingFill: closingFill ?? this.closingFill,
        closingText: closingText ?? this.closingText,
        error: error ?? this.error,
        days: days ?? this.days,
        dayTints: dayTints ?? this.dayTints,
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
      action: l(action, other.action),
      onAction: l(onAction, other.onAction),
      actionLine: l(actionLine, other.actionLine),
      actionText: l(actionText, other.actionText),
      accent: l(accent, other.accent),
      onAccent: l(onAccent, other.onAccent),
      closingFill: l(closingFill, other.closingFill),
      closingText: l(closingText, other.closingText),
      error: l(error, other.error),
      days: t < 0.5 ? days : other.days,
      dayTints: t < 0.5 ? dayTints : other.dayTints,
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
