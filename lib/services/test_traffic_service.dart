import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'abuse_check_device_id.dart' show deviceChannel;

/// Marks this device's analytics as test traffic, so Google Analytics can
/// leave it out of the reports (its "Internal Traffic" data filter drops
/// events whose `traffic_type` parameter is `internal`).
///
/// A device counts as a test device when any of these is true:
///  * a debug or profile build;
///  * iOS: a sandbox receipt (TestFlight, App Review, Xcode installs);
///  * Android: a Firebase Test Lab device (Google Play's pre-launch reports);
///  * the store says a purchase or entitlement is from its test environment
///    (licence testers, sandbox accounts);
///  * someone switched it on by hand (long-press the version line in
///    Settings).
///
/// Detection is sticky: once a device was seen as a test device it stays
/// one, so a tester's later sessions do not leak back into the reports.
/// The parameter rides on every event, the automatic ones included
/// (Firebase's default event parameters), and persists across launches.
class TestTrafficService {
  TestTrafficService._();
  static final instance = TestTrafficService._();

  static const _kManual = 'analytics_tester_manual_v1';
  static const _kDetected = 'analytics_test_env_v1';

  /// The parameter Google Analytics' internal-traffic filter matches on.
  static const param = 'traffic_type';
  static const value = 'internal';

  bool _manual = false;
  bool _detected = false;

  /// True when this device's events are test traffic.
  bool get isInternal => _manual || _detected;

  /// The hand-set switch alone (what Settings shows).
  bool get isManualTester => _manual;

  @visibleForTesting
  void debugSet({bool manual = false, bool detected = false}) {
    _manual = manual;
    _detected = detected;
  }

  /// Startup, after Firebase is ready. Never throws.
  Future<void> init({MethodChannel channel = deviceChannel}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _manual = prefs.getBool(_kManual) ?? false;
      _detected = prefs.getBool(_kDetected) ?? false;
      if (!_detected &&
          (kDebugMode || kProfileMode || await _nativeTestInstall(channel))) {
        _detected = true;
        await prefs.setBool(_kDetected, true);
      }
    } catch (e) {
      debugPrint('TestTrafficService.init: $e');
    }
    await _apply();
  }

  /// The store reported a sandbox (test) entitlement on this device.
  Future<void> noteSandboxEntitlement() async {
    if (_detected) return;
    _detected = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kDetected, true);
    } catch (e) {
      debugPrint('TestTrafficService.noteSandboxEntitlement: $e');
    }
    await _apply();
  }

  /// The hand-set switch. Turning it off leaves an automatic detection in
  /// place.
  Future<void> setManualTester(bool on) async {
    _manual = on;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kManual, on);
    } catch (e) {
      debugPrint('TestTrafficService.setManualTester: $e');
    }
    await _apply();
  }

  Future<bool> _nativeTestInstall(MethodChannel channel) async {
    try {
      return await channel.invokeMethod<bool>('isTestEnvironment') ?? false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('TestTrafficService: native check failed: $e');
      return false;
    }
  }

  Future<void> _apply() async {
    if (Firebase.apps.isEmpty) return;
    try {
      // A null value clears the parameter.
      await FirebaseAnalytics.instance
          .setDefaultEventParameters({param: isInternal ? value : null});
    } catch (e) {
      debugPrint('TestTrafficService: could not set the parameter: $e');
    }
  }
}
