import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'lines.dart';

class AppTheme {
  // Common Colors
  static const Color primaryColor = Color(0xFF00D4FF);
  static const Color secondaryColor = Color(0xFF7C3AED);
  static const Color accentColor = Color(0xFFFF6B6B);

  // Dark Theme Specific Colors
  // Lines look (lib/core/lines.dart): the dark ground and its pale fill.
  static const Color darkBackgroundColor = Color(0xFF0D1622);
  static const Color darkSurfaceColor = Color(0xFF14243A);
  static const Color darkCardColor = Color(0xFF14243A);

  // Light Theme Specific Colors
  static const Color lightBackgroundColor = Color(0xFFFFFFFF);
  static const Color lightSurfaceColor = Colors.white;
  static const Color lightCardColor = Colors.white;

  // ── Glass sheets ───────────────────────────────────────────────────────
  // ONE source of truth for every see-through surface (trip plan, search for
  // location, collaborators, and the cards inside them) so their glass can't
  // drift apart.
  static const double sheetBlurSigma = 12;

  /// Sheet fill opacity.
  ///
  /// Light mode is the tricky one: a white card over a white pane over a pale
  /// map composites to ~73% white at the "readable" alphas, which buries the
  /// blur completely — the glass just looks like flat white. Keeping BOTH
  /// layers thin lets the blurred backdrop actually show, and the 12px blur
  /// still smooths it enough for dark text to sit on top.
  static double sheetFillAlpha(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? 0.25 : 0.32;

  /// Fill for cards sitting INSIDE a glass sheet — translucent enough that
  /// the blurred backdrop reads through, opaque enough to group content.
  /// Card fill inside the (opaque) trip-plan sheet: a faint tint of the
  /// foreground over the sheet's surface, so cards keep their contrast
  /// without the glass they used to sit on. Other sheets keep [sheetCardAlpha].
  static Color planSheetCardColor(BuildContext context) =>
      Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.06);

  static double sheetCardAlpha(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? 0.30 : 0.28;

  /// Hairline edge of a glass pane. White reads as a lit edge on dark; on
  /// light it just disappears, so use a soft dark line instead.
  static Color sheetBorderColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.08);

  /// Scrim behind a glass sheet. Light mode needs a touch more so the pane
  /// separates from the page instead of blending into it.
  static Color sheetBarrierColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Colors.black.withValues(alpha: 0.15)
          : Colors.black.withValues(alpha: 0.25);
  static final ThemeData darkTheme = _lines(Brightness.dark);
  static final ThemeData lightTheme = _lines(Brightness.light);

  /// The Lines look (flow plan, decided 2026-12-15: it replaces the old look
  /// in one go and follows the phone's light or dark setting) in colour B
  /// (2026-12-16). Flat surfaces, rules instead of shadows, square-ish
  /// corners, Barlow throughout; navy text, blue actions.
  ///
  /// [ColorScheme.primary] is the blue TEXT shade, because older screens read
  /// it for text and icons; filled buttons take [LinesPalette.action].
  static ThemeData _lines(Brightness brightness) {
    final p = LinesPalette.forBrightness(brightness);
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.actionText,
      onPrimary: p.surface,
      primaryContainer: p.pale,
      onPrimaryContainer: p.ink,
      secondary: p.ink,
      onSecondary: p.surface,
      secondaryContainer: p.paleStrong,
      onSecondaryContainer: p.ink,
      tertiary: p.days[1],
      onTertiary: p.onDay(p.days[1]),
      error: p.error,
      onError: p.surface,
      surface: p.surface,
      onSurface: p.ink,
      onSurfaceVariant: p.quiet,
      surfaceContainerLowest: p.surface,
      surfaceContainerLow: p.pale,
      surfaceContainer: p.pale,
      surfaceContainerHigh: p.paleStrong,
      surfaceContainerHighest: p.paleStrong,
      outline: p.rule,
      outlineVariant: p.rule,
      inverseSurface: p.ink,
      onInverseSurface: p.surface,
      inversePrimary: p.surface,
      shadow: Colors.black,
      scrim: Colors.black,
      surfaceTint: Colors.transparent,
    );
    const corner = BorderRadius.all(Radius.circular(4));
    final buttonText = LinesType.button(p.ink);
    const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 12);

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: LinesType.text,
      colorScheme: scheme,
      extensions: [p],
    );
    TextStyle? cond(TextStyle? s, double size,
            [FontWeight w = FontWeight.w700]) =>
        s?.copyWith(
          fontFamily: LinesType.display,
          fontWeight: w,
          fontSize: size,
          color: p.ink,
          height: 1.1,
        );
    final text = base.textTheme.apply(bodyColor: p.ink, displayColor: p.ink);

    return base.copyWith(
      primaryColor: p.action,
      scaffoldBackgroundColor: p.surface,
      canvasColor: p.surface,
      dividerColor: p.rule,
      // Headers are COMPLETELY transparent app-wide: no fill, no shadow, and
      // no Material-3 scrolled-under surface tint (that tint is what made
      // "transparent" app bars regain a background once content scrolled).
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: p.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: LinesType.heading(p.ink, size: 22),
        // A transparent bar reads as dark to Flutter, which then draws white
        // status bar icons: invisible on the white Lines screens. The
        // navigation bar takes the tab bar's colour (older Android only;
        // Android 15 draws the app behind it).
        systemOverlayStyle:
            (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
          systemNavigationBarColor: p.tabBar,
          systemNavigationBarDividerColor: p.rule,
          systemNavigationBarIconBrightness:
              dark ? Brightness.light : Brightness.dark,
        ),
      ),
      textTheme: text.copyWith(
        displayLarge: cond(text.displayLarge, 52),
        displayMedium: cond(text.displayMedium, 44),
        displaySmall: cond(text.displaySmall, 36),
        headlineLarge: cond(text.headlineLarge, 30),
        headlineMedium: cond(text.headlineMedium, 26),
        headlineSmall: cond(text.headlineSmall, 22),
        titleLarge: text.titleLarge
            ?.copyWith(fontWeight: FontWeight.w600, fontSize: 20),
        titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        titleSmall: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        bodyLarge: text.bodyLarge?.copyWith(fontSize: 16),
        bodyMedium: text.bodyMedium?.copyWith(fontSize: 14, color: p.quiet),
        bodySmall: text.bodySmall?.copyWith(color: p.quiet),
        labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      iconTheme: IconThemeData(color: p.ink),
      dividerTheme: DividerThemeData(color: p.rule, thickness: 1, space: 1),
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(6)),
          side: BorderSide(color: p.rule),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: p.action,
          foregroundColor: p.onAction,
          disabledBackgroundColor: p.paleStrong,
          disabledForegroundColor: p.quiet,
          elevation: 0,
          shape: const RoundedRectangleBorder(borderRadius: corner),
          padding: buttonPadding,
          textStyle: buttonText,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.action,
          foregroundColor: p.onAction,
          disabledBackgroundColor: p.paleStrong,
          disabledForegroundColor: p.quiet,
          shape: const RoundedRectangleBorder(borderRadius: corner),
          padding: buttonPadding,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          side: BorderSide(color: p.ink, width: 2),
          shape: const RoundedRectangleBorder(borderRadius: corner),
          padding: buttonPadding,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.ink,
          shape: const RoundedRectangleBorder(borderRadius: corner),
          textStyle: buttonText,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.action,
        foregroundColor: p.onAction,
        elevation: 0,
        highlightElevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: corner),
        extendedTextStyle: buttonText,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        hintStyle: LinesType.body(p.quiet, size: 15),
        border: OutlineInputBorder(
          borderRadius: corner,
          borderSide: BorderSide(color: p.ink, width: 2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: corner,
          borderSide: BorderSide(color: p.ink, width: 2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: corner,
          borderSide: BorderSide(color: p.actionLine, width: 2.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: corner,
          borderSide: BorderSide(color: p.error, width: 2),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: p.surface,
        selectedColor: p.action,
        secondarySelectedColor: p.action,
        labelStyle: LinesType.body(p.ink, size: 13, weight: FontWeight.w500),
        secondaryLabelStyle: LinesType.body(p.onAction, size: 13),
        side: BorderSide(color: p.rule),
        shape: const RoundedRectangleBorder(borderRadius: corner),
        checkmarkColor: p.onAction,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.onAction : p.quiet),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.action : p.pale),
        trackOutlineColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.action : p.rule),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? p.action : Colors.transparent),
        checkColor: WidgetStatePropertyAll(p.onAction),
        side: BorderSide(color: p.ink, width: 2),
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(3))),
      ),
      radioTheme: RadioThemeData(
          fillColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected) ? p.action : p.ink)),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.action,
        linearTrackColor: p.paleStrong,
        circularTrackColor: Colors.transparent,
      ),
      sliderTheme: base.sliderTheme.copyWith(
        activeTrackColor: p.action,
        inactiveTrackColor: p.paleStrong,
        thumbColor: p.action,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: p.surface,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(8))),
        titleTextStyle: LinesType.heading(p.ink, size: 22),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.ink,
        contentTextStyle: LinesType.body(p.surface, size: 14),
        actionTextColor: p.surface,
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(borderRadius: corner),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: corner,
          side: BorderSide(color: dark ? p.rule : p.ink),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: p.ink,
        textColor: p.ink,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: p.ink,
        unselectedLabelColor: p.quiet,
        indicatorColor: p.actionLine,
        dividerColor: p.rule,
        labelStyle: LinesType.button(p.ink, size: 15),
        unselectedLabelStyle: LinesType.button(p.quiet, size: 15),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: p.actionLine,
        selectionColor: p.action.withValues(alpha: 0.3),
        selectionHandleColor: p.actionLine,
      ),
    );
  }
}
