import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/trip.dart';
import 'analytics_service.dart';

/// The two traveller definitions of the flow plan (section 5, "What the
/// Hooked checklist still flags"), measured on the phone because neither
/// can be read from single events:
///
/// - **Activated traveller**: the install's first route came in its first
///   app session. Fires `traveller_activated` once per install.
/// - **On-trip traveller**: the app was opened on two or more of one
///   trip's own days, and a stop of that trip was marked done on one of
///   them. Fires `on_trip_traveller` once per trip.
///
/// Every call is best-effort and never throws.
abstract final class TravellerMilestones {
  /// Written by ReviewPromptService.recordSession, once per launch.
  static const _kSessions = 'review_prompt_sessions';
  static const _kFirstRouteSeen = 'traveller_first_route_seen';
  static const _kOpenedPrefix = 'trip_days_opened_';
  static const _kOnTripFired = 'on_trip_traveller_fired';

  /// Whether this install has made a route (any successful Optimize since
  /// the milestone was added).
  static Future<bool> hasMadeRoute() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_kFirstRouteSeen) ?? false;
    } catch (e) {
      debugPrint('TravellerMilestones.hasMadeRoute: $e');
      return false;
    }
  }

  /// Call after every successful Optimize.
  static Future<void> routeMade() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_kFirstRouteSeen) ?? false) return;
      await prefs.setBool(_kFirstRouteSeen, true);
      if ((prefs.getInt(_kSessions) ?? 1) <= 1) {
        AnalyticsService.instance.travellerActivated();
      }
    } catch (e) {
      debugPrint('TravellerMilestones.routeMade: $e');
    }
  }

  /// Call when the app opens or comes back to the front, with the trips
  /// the person can see. Records today for every dated trip running today.
  static Future<void> appOpened(List<Trip> trips, {DateTime? now}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final today = _day(now ?? DateTime.now());
      final key = _dayKey(today);
      for (final trip in trips) {
        final number = tripDayNumber(trip, today);
        if (number == null) continue;
        final opened = prefs.getStringList('$_kOpenedPrefix${trip.id}') ?? [];
        if (opened.contains(key)) continue;
        await prefs
            .setStringList('$_kOpenedPrefix${trip.id}', [...opened, key]);
        AnalyticsService.instance.tripDayOpened(number);
      }
    } catch (e) {
      debugPrint('TravellerMilestones.appOpened: $e');
    }
  }

  /// Call after stops of [trip] were marked done.
  static Future<void> stopDone(Trip? trip, {DateTime? now}) async {
    if (trip == null) return;
    try {
      if (tripDayNumber(trip, _day(now ?? DateTime.now())) == null) return;
      final prefs = await SharedPreferences.getInstance();
      final fired = prefs.getStringList(_kOnTripFired) ?? [];
      if (fired.contains(trip.id)) return;
      final opened = prefs.getStringList('$_kOpenedPrefix${trip.id}') ?? [];
      if (opened.length < 2) return;
      await prefs.setStringList(_kOnTripFired, [...fired, trip.id]);
      AnalyticsService.instance.onTripTraveller();
    } catch (e) {
      debugPrint('TravellerMilestones.stopDone: $e');
    }
  }

  /// 1-based day of [trip] that [day] falls on, or null when the trip has
  /// no real dates or [day] is outside them.
  static int? tripDayNumber(Trip trip, DateTime day) {
    if (trip.isUndated) return null;
    final start = trip.startDate, end = trip.endDate;
    if (start == null || end == null) return null;
    final d = _day(day), s = _day(start), e = _day(end);
    if (d.isBefore(s) || d.isAfter(e)) return null;
    return DateTime.utc(d.year, d.month, d.day)
            .difference(DateTime.utc(s.year, s.month, s.day))
            .inDays +
        1;
  }

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  static String _dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
