import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The You tab's "Celebrations" switch (flow plan, section 5: "A switch for
/// celebrations stays in settings"). On by default. Off, the stamp on a
/// stop becomes a short toast and the trip-ready moment stays quiet; the
/// record itself (passport, recap) is never switched off.
abstract final class CelebrationsPrefs {
  static const _key = 'celebrations_on_v1';

  static Future<bool> isOn() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_key) ?? true;
    } catch (e) {
      debugPrint('CelebrationsPrefs.isOn: $e');
      return true;
    }
  }

  static Future<void> setOn(bool on) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, on);
    } catch (e) {
      debugPrint('CelebrationsPrefs.setOn: $e');
    }
  }
}
