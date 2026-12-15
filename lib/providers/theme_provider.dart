import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/main.dart' show Bootstrap, SharedPrefsCache;

/// The You tab's Appearance choice (added 2026-12-16 after Sam's phone test:
/// "I don't see light and dark mode"). Automatic follows the phone, as the
/// app did from step 3 on; Light and Dark hold the look whatever the phone
/// is set to.
enum Appearance { automatic, light, dark }

/// The saved [Appearance]. Created during the very first frame (MyApp.build
/// watches [themeProvider], which reads this), before SharedPreferences is
/// ready, so it starts as Automatic and reads the saved choice once
/// bootstrap is done (see the first-frame note in main.dart).
final appearanceProvider =
    StateNotifierProvider<AppearanceNotifier, Appearance>((ref) {
  return AppearanceNotifier();
});

class AppearanceNotifier extends StateNotifier<Appearance> {
  /// [initial] skips reading the saved choice (tests).
  AppearanceNotifier({Appearance? initial})
      : super(initial ?? Appearance.automatic) {
    if (initial == null) _load();
  }

  static const prefsKey = 'appearance_v1';

  void _load() {
    final prefs = SharedPrefsCache.maybeInstance;
    if (prefs == null) {
      Bootstrap.future.then((_) => _apply(), onError: (_) => _apply());
      return;
    }
    _apply(prefs);
  }

  void _apply([SharedPreferences? prefs]) {
    prefs ??= SharedPrefsCache.maybeInstance;
    if (prefs == null || !mounted) return;
    state = parse(prefs.getString(prefsKey));
  }

  static Appearance parse(String? saved) => Appearance.values.firstWhere(
        (a) => a.name == saved,
        orElse: () => Appearance.automatic,
      );

  Future<void> choose(Appearance appearance) async {
    state = appearance;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, appearance.name);
    } catch (e) {
      debugPrint('AppearanceNotifier.choose: $e');
    }
  }
}

/// Light or dark, as the app is showing it right now: the phone's setting
/// under Automatic, otherwise the user's choice. Always [ThemeMode.light] or
/// [ThemeMode.dark], never [ThemeMode.system], so the map style and the map
/// overlays that compare against [ThemeMode.dark] keep working and change
/// the moment the phone or the choice does. The old in-app switch (prefs key
/// 'themeMode', removed in step 3) is not read.
final themeProvider = StateNotifierProvider<ThemeNotifier, ThemeMode>((ref) {
  final notifier = ThemeNotifier()..appearance = ref.read(appearanceProvider);
  ref.listen<Appearance>(appearanceProvider, (_, a) => notifier.appearance = a);
  return notifier;
});

class ThemeNotifier extends StateNotifier<ThemeMode>
    with WidgetsBindingObserver {
  ThemeNotifier({Brightness Function()? brightness})
      : _brightness = brightness ??
            (() => PlatformDispatcher.instance.platformBrightness),
        super(ThemeMode.light) {
    _update();
    // No binding in plain unit tests: the phone's setting then never changes.
    try {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    } catch (_) {}
  }

  final Brightness Function() _brightness;
  bool _observing = false;
  Appearance _appearance = Appearance.automatic;

  Appearance get appearance => _appearance;

  set appearance(Appearance value) {
    _appearance = value;
    _update();
  }

  void _update() {
    if (!mounted) return;
    state = switch (_appearance) {
      Appearance.light => ThemeMode.light,
      Appearance.dark => ThemeMode.dark,
      Appearance.automatic =>
        _brightness() == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    };
  }

  @override
  void didChangePlatformBrightness() => _update();

  @override
  void dispose() {
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
