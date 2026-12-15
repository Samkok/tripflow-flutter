import 'dart:ui' show Brightness, PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Light or dark, as the phone is set (flow plan, decided 2026-12-15: the
/// Lines look follows the phone's setting and the app has no switch of its
/// own). Always [ThemeMode.light] or [ThemeMode.dark], never
/// [ThemeMode.system], so the map style and the map overlays that compare
/// against [ThemeMode.dark] keep working and change the moment the phone
/// does. The old in-app choice (prefs key 'themeMode') is no longer read.
final themeProvider = StateNotifierProvider<ThemeNotifier, ThemeMode>((ref) {
  return ThemeNotifier();
});

class ThemeNotifier extends StateNotifier<ThemeMode>
    with WidgetsBindingObserver {
  ThemeNotifier({Brightness Function()? brightness})
      : _brightness = brightness ??
            (() => PlatformDispatcher.instance.platformBrightness),
        super(ThemeMode.light) {
    state = _modeFor(_brightness());
    // No binding in plain unit tests: the phone's setting then never changes.
    try {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    } catch (_) {}
  }

  final Brightness Function() _brightness;
  bool _observing = false;

  static ThemeMode _modeFor(Brightness b) =>
      b == Brightness.dark ? ThemeMode.dark : ThemeMode.light;

  @override
  void didChangePlatformBrightness() {
    if (mounted) state = _modeFor(_brightness());
  }

  @override
  void dispose() {
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
