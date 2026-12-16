import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/day_plan.dart';
import '../services/supabase_service.dart';

/// Saved day orders (flow plan, build step 2).
///
/// Every plan is kept on the phone (SharedPreferences, one JSON map per
/// trip), so guests have it and a signed-in phone shows the last order at
/// once. Signed in, the server table `trip_day_plans` is the shared truth:
/// fetched when a trip is watched, kept live with realtime, and written on
/// every change. Until the migration is applied the table is missing; the
/// phone copy then carries on alone, so a build that ships first still
/// saves orders on the device.
class DayPlanRepository {
  DayPlanRepository({
    SupabaseClient? Function()? client,
    String? Function()? currentUserId,
  })  : _client = client ?? _defaultClient,
        _userId = currentUserId ??
            (() => (client ?? _defaultClient)()?.auth.currentUser?.id);

  static SupabaseClient? _defaultClient() {
    try {
      return SupabaseService.instance.client;
    } catch (_) {
      return null;
    }
  }

  final SupabaseClient? Function() _client;
  final String? Function() _userId;

  static const _table = 'trip_day_plans';
  static String _prefsKey(String tripId) => 'day_plans_v1_$tripId';

  final Map<String, Map<String, DayPlan>> _plans = {};
  final Map<String, StreamController<Map<String, DayPlan>>> _controllers = {};
  final Map<String, RealtimeChannel> _channels = {};
  final Map<String, Future<void>> _loading = {};

  /// Set once the server says the table does not exist (migration not
  /// applied): no more server calls this session.
  bool _remoteMissing = false;

  bool get _signedIn => _userId() != null;
  bool get _useRemote => _signedIn && !_remoteMissing && _client() != null;

  /// The trip's plans by day key ('YYYY-MM-DD'): the phone copy first, then
  /// the server's, then every change.
  Stream<Map<String, DayPlan>> watch(String tripId) {
    final controller = _controllers.putIfAbsent(
      tripId,
      () => StreamController<Map<String, DayPlan>>.broadcast(
        onCancel: () => _stopRealtime(tripId),
      ),
    );
    // A microtask, not Future(): no timer left behind when a test (or a
    // screen) is torn down at once.
    Future<void>.microtask(() async {
      try {
        await _ensureLoaded(tripId);
        _emit(tripId);
        if (_useRemote) {
          await refresh(tripId);
          _startRealtime(tripId);
        }
      } catch (e) {
        // No saved orders is a working state: days show the added order.
        debugPrint('DayPlanRepository.watch($tripId): $e');
      }
    });
    return controller.stream;
  }

  /// The plans held right now (empty until loaded).
  Map<String, DayPlan> current(String tripId) =>
      Map.unmodifiable(_plans[tripId] ?? const {});

  Future<DayPlan?> get(String tripId, DateTime day) async {
    await _ensureLoaded(tripId);
    return _plans[tripId]?[dayPlanKey(day)];
  }

  /// Saves [plan] on the phone and, signed in, for everyone on the trip.
  Future<void> save(DayPlan plan) async {
    // Who changed it, on this phone at once; the server signs it again.
    plan = plan.copyWith(updatedBy: _userId(), updatedAt: DateTime.now());
    await _ensureLoaded(plan.tripId);
    (_plans[plan.tripId] ??= {})[plan.key] = plan;
    _emit(plan.tripId);
    await _persistLocal(plan.tripId);
    if (!_useRemote) return;
    try {
      await _client()!
          .from(_table)
          .upsert(plan.toRow(), onConflict: 'trip_id,day');
    } catch (e) {
      _noteRemoteError(e);
      debugPrint('DayPlanRepository.save: kept on the phone only ($e)');
    }
  }

  /// Fetches the trip's plans from the server; they replace the phone's
  /// copies day by day. Days only the phone has (saved while the server was
  /// out of reach) are sent up.
  Future<void> refresh(String tripId) async {
    if (!_useRemote) return;
    await _ensureLoaded(tripId);
    try {
      final rows = await _client()!.from(_table).select().eq('trip_id', tripId);
      final remote = <String, DayPlan>{
        for (final r in (rows as List))
          dayPlanKey(parseDayPlanKey(r['day'].toString())):
              DayPlan.fromJson(Map<String, dynamic>.from(r as Map)),
      };
      final local = _plans[tripId] ?? {};
      final onlyLocal = [
        for (final e in local.entries)
          if (!remote.containsKey(e.key)) e.value,
      ];
      _plans[tripId] = {...local, ...remote};
      _emit(tripId);
      await _persistLocal(tripId);
      for (final p in onlyLocal) {
        try {
          await _client()!
              .from(_table)
              .upsert(p.toRow(), onConflict: 'trip_id,day');
        } catch (_) {
          // A view-only member's leftovers stay on their phone.
        }
      }
    } catch (e) {
      _noteRemoteError(e);
      debugPrint('DayPlanRepository.refresh: $e');
    }
  }

  /// Guests' and the phone copy's half of setting or clearing trip dates:
  /// every day moves by [days] (the server moves its own rows in
  /// set_trip_dates).
  Future<void> shiftDays(String tripId, int days) async {
    if (days == 0) return;
    await _ensureLoaded(tripId);
    final plans = _plans[tripId];
    if (plans == null || plans.isEmpty) return;
    _plans[tripId] = {
      for (final p in plans.values)
        dayPlanKey(DateTime(p.day.year, p.day.month, p.day.day + days)): p
            .copyWith(day: DateTime(p.day.year, p.day.month, p.day.day + days)),
    };
    _emit(tripId);
    await _persistLocal(tripId);
  }

  /// Moving a trip's days on the phone (the trip card's Reschedule, Edit →
  /// Move): every saved order moves by [days], on the phone and, signed in,
  /// on the server (old rows out, moved rows in). If the server write fails
  /// halfway, the phone keeps the moved orders and the next refresh sends
  /// them up.
  Future<void> moveDays(String tripId, int days) async {
    if (days == 0) return;
    await shiftDays(tripId, days);
    if (!_useRemote) return;
    final moved = (_plans[tripId] ?? const <String, DayPlan>{}).values;
    try {
      await _client()!.from(_table).delete().eq('trip_id', tripId);
      if (moved.isNotEmpty) {
        await _client()!.from(_table).upsert(
          [for (final p in moved) p.toRow()],
          onConflict: 'trip_id,day',
        );
      }
    } catch (e) {
      _noteRemoteError(e);
      debugPrint('DayPlanRepository.moveDays: kept on the phone only ($e)');
    }
  }

  // ── Phone copy ────────────────────────────────────────────────────────

  Future<void> _ensureLoaded(String tripId) {
    if (_plans.containsKey(tripId)) return Future.value();
    return _loading[tripId] ??= () async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey(tripId));
      final plans = <String, DayPlan>{};
      if (raw != null) {
        try {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          for (final e in map.entries) {
            final p =
                DayPlan.fromJson(Map<String, dynamic>.from(e.value as Map));
            plans[p.key] = p;
          }
        } catch (e) {
          debugPrint('DayPlanRepository: unreadable phone copy ($e)');
        }
      }
      // A save may have landed while this was loading.
      _plans[tripId] = {...plans, ...?_plans[tripId]};
      _loading.remove(tripId);
    }();
  }

  Future<void> _persistLocal(String tripId) async {
    final prefs = await SharedPreferences.getInstance();
    final plans = _plans[tripId] ?? const {};
    await prefs.setString(_prefsKey(tripId),
        jsonEncode({for (final e in plans.entries) e.key: e.value.toJson()}));
  }

  void _emit(String tripId) {
    final c = _controllers[tripId];
    if (c != null && !c.isClosed) c.add(current(tripId));
  }

  // ── Server ────────────────────────────────────────────────────────────

  void _noteRemoteError(Object e) {
    if (e is PostgrestException &&
        (e.code == 'PGRST205' || e.code == '42P01')) {
      _remoteMissing = true;
      debugPrint('DayPlanRepository: $_table is not on the server yet; '
          'orders stay on this phone');
    }
  }

  void _startRealtime(String tripId) {
    if (_channels.containsKey(tripId) || !_useRemote) return;
    try {
      final channel = _client()!
          .channel('day_plans_$tripId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: _table,
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'trip_id',
              value: tripId,
            ),
            callback: (payload) {
              final row = payload.newRecord;
              if (payload.eventType == PostgresChangeEvent.delete ||
                  row.isEmpty) {
                unawaited(refresh(tripId));
                return;
              }
              final plan = DayPlan.fromJson(Map<String, dynamic>.from(row));
              (_plans[tripId] ??= {})[plan.key] = plan;
              _emit(tripId);
              unawaited(_persistLocal(tripId));
            },
          )
          .subscribe((status, error) {
        if (status == RealtimeSubscribeStatus.channelError ||
            status == RealtimeSubscribeStatus.timedOut) {
          // Dropped: the next watch() or app resume subscribes again and
          // refresh() catches up on what was missed.
          _channels.remove(tripId);
        }
      });
      _channels[tripId] = channel;
    } catch (e) {
      debugPrint('DayPlanRepository: realtime for $tripId failed ($e)');
    }
  }

  void _stopRealtime(String tripId) {
    final channel = _channels.remove(tripId);
    final client = _client();
    if (channel == null || client == null) return;
    unawaited(() async {
      try {
        await client.removeChannel(channel);
      } catch (_) {
        // Already gone.
      }
    }());
  }
}
