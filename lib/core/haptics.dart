import 'package:flutter/services.dart';

/// The four feels of the haptics sheet (redesign, Lines kit "Haptics:
/// where the phone taps back"): one feel per kind of action, the same on
/// every screen, and only when something changes or is confirmed — never
/// on scrolling, Back, or just opening a screen.
///
/// Built-in calls only, so the phone's own setting wins: with system
/// haptics or touch vibration off, nothing buzzes. A haptic never breaks
/// the action it decorates, so every call swallows its own errors (no
/// engine in a plain unit test, a platform without a vibrator).
abstract final class AppHaptics {
  /// Switching tabs, picking a day, choosing in a segment, a stepper, a
  /// switch, a travel option.
  static Future<void> tick() => _safe(HapticFeedback.selectionClick);

  /// Adding a place, Undo, Keep my order, New trip, Put on Day N.
  static Future<void> light() => _safe(HapticFeedback.lightImpact);

  /// Optimize, Keep this route, Sort into days, I'm here, holding the map,
  /// picking up a stop to drag it.
  static Future<void> medium() => _safe(HapticFeedback.mediumImpact);

  /// The moment it worked: a new route appears, a trip is created. A
  /// medium tap, then a light one 0.1 s later.
  static Future<void> success() => _safe(() async {
        await HapticFeedback.mediumImpact();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await HapticFeedback.lightImpact();
      });

  static Future<void> _safe(Future<void> Function() feel) async {
    try {
      await feel();
    } catch (_) {
      // A missing haptic is not worth a failed action.
    }
  }
}
