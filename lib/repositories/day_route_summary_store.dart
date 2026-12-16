import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/day_plan.dart';
import '../models/day_route_summary.dart';

/// The travel numbers of each day the map has drawn, on this phone only
/// (SharedPreferences, one JSON map per trip, keyed 'YYYY-MM-DD').
///
/// Not shared: the plan already shares what the numbers come from (order,
/// start, travel style, modes), so every phone that draws the day gets the
/// same ones. A phone that has not drawn a day shows its place count only.
class DayRouteSummaryStore {
  static String _prefsKey(String tripId) => 'day_route_summaries_v1_$tripId';

  final Map<String, Map<String, DayRouteSummary>> _summaries = {};
  final Map<String, StreamController<Map<String, DayRouteSummary>>>
      _controllers = {};
  final Map<String, Future<void>> _loading = {};

  /// The trip's summaries: the saved ones first, then every change.
  Stream<Map<String, DayRouteSummary>> watch(String tripId) {
    final controller =
        _controllers.putIfAbsent(tripId, () => StreamController.broadcast());
    Future<void>.microtask(() async {
      try {
        await _ensureLoaded(tripId);
        _emit(tripId);
      } catch (e) {
        debugPrint('DayRouteSummaryStore.watch($tripId): $e');
      }
    });
    return controller.stream;
  }

  /// Keeps [summary] as [day]'s numbers. Unchanged numbers are not written.
  Future<void> save(
      String tripId, DateTime day, DayRouteSummary summary) async {
    await _ensureLoaded(tripId);
    final days = _summaries[tripId] ??= {};
    final dayKey = dayPlanKey(day);
    final old = days[dayKey];
    // Every number counts: a route asked for at another time can keep its
    // travel but catch other buses.
    if (old != null &&
        jsonEncode(old.toJson()) == jsonEncode(summary.toJson())) {
      return;
    }
    days[dayKey] = summary;
    _emit(tripId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey(tripId),
          jsonEncode({for (final e in days.entries) e.key: e.value.toJson()}));
    } catch (e) {
      debugPrint('DayRouteSummaryStore.save: $e');
    }
  }

  Future<void> _ensureLoaded(String tripId) =>
      _loading[tripId] ??= _load(tripId);

  Future<void> _load(String tripId) async {
    final days = <String, DayRouteSummary>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey(tripId));
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final e in decoded.entries) {
            final s = DayRouteSummary.fromJson(e.value);
            if (s != null) days[e.key.toString()] = s;
          }
        }
      }
    } catch (e) {
      debugPrint('DayRouteSummaryStore._load($tripId): $e');
    }
    // A save that landed while loading wins over the stored copy.
    _summaries[tripId] = {...days, ...?_summaries[tripId]};
  }

  void _emit(String tripId) {
    final c = _controllers[tripId];
    if (c != null && !c.isClosed) {
      c.add(Map.unmodifiable(_summaries[tripId] ?? const {}));
    }
  }
}

final dayRouteSummaryStoreProvider =
    Provider<DayRouteSummaryStore>((ref) => DayRouteSummaryStore());

/// A trip's drawn-day numbers by day key; empty until loaded.
final dayRouteSummariesProvider = StreamProvider.autoDispose
    .family<Map<String, DayRouteSummary>, String>((ref, tripId) {
  return ref.watch(dayRouteSummaryStoreProvider).watch(tripId);
});
