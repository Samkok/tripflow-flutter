import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/main.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/saved_location.dart' show SavedLocation, OpeningPeriod;
import '../services/supabase_service.dart';
import '../services/anonymous_user_service.dart';
import '../utils/fingerprint_utils.dart';
import '../utils/postgrest_errors.dart';
import '../utils/trip_dates.dart';

class SyncResult {
  int uploadedCount = 0;
  int skippedCount = 0;
  List<String> errors = [];

  bool get isSuccess => errors.isEmpty;

  @override
  String toString() =>
      'Uploaded: $uploadedCount, Skipped: $skippedCount, Errors: ${errors.length}';
}

class LocationRepository {
  static const String _boxName = 'locations';
  static const String _migrationKey = 'location_schema_v2_migrated';
  static const String _needsDataSyncKey = 'location_needs_data_sync';
  static const String _syncFlagRepairKey = 'location_sync_flag_repair_v1';
  Box<SavedLocation>? _box; // Changed from late to nullable
  final SupabaseClient _supabase = SupabaseService.instance.client;
  RealtimeChannel? _subscription;

  Future<void> init() async {
    await _ensureInitialized();
  }

  Future<void> _ensureInitialized() async {
    if (_box != null && _box!.isOpen) return;

    try {
      if (!Hive.isBoxOpen(_boxName)) {
        _box = await Hive.openBox<SavedLocation>(_boxName);
      } else {
        _box = Hive.box<SavedLocation>(_boxName);
      }
    } catch (e) {
      // If there's a HiveError (corrupted data or unknown typeId), delete and recreate
      if (e.toString().contains('HiveError') ||
          e.toString().contains('unknown typeId')) {
        debugPrint(
            'Corrupted Hive cache detected: $e. Clearing and recreating...');

        // Close the box if it's open
        if (Hive.isBoxOpen(_boxName)) {
          await Hive.box(_boxName).clear();
          await Hive.box(_boxName).close();
        }

        // Delete the corrupted box
        try {
          await Hive.deleteBoxFromDisk(_boxName);
        } catch (deleteError) {
          debugPrint('Could not delete corrupted box from disk: $deleteError');
        }

        // Recreate the box
        _box = await Hive.openBox<SavedLocation>(_boxName);
        debugPrint('Hive cache cleared and recreated successfully');
      } else {
        rethrow;
      }
    }

    // PERFORMANCE: Non-blocking migration with lazy data sync
    // Check if migration has already been done to avoid repeated checks
    final prefs = SharedPrefsCache.instance;
    final migrationDone = prefs.getBool(_migrationKey) ?? false;

    if (!migrationDone && _box!.isNotEmpty) {
      final needsMigration = _box!.values
          .any((loc) => loc.tripId == null && loc.source == 'synced');

      if (needsMigration) {
        debugPrint(
            'Clearing Hive cache due to schema update (added tripId/scheduledDate fields)');
        await _box!.clear();

        // Set flag to sync data later instead of blocking startup
        final user = _supabase.auth.currentUser;
        if (user != null) {
          await prefs.setBool(_needsDataSyncKey, true);
          debugPrint('Migration complete. Data will sync in background.');
        }
      }

      // Mark migration as done
      await prefs.setBool(_migrationKey, true);
    }

    await _repairLegacySyncFlags(prefs);
    await _backfillUnscheduledDates(prefs);
    await _storeDaysAsCalendarDays(prefs);
  }

  static const String _calendarDaysKey = 'place_days_as_calendar_days_v1';

  /// ONE-TIME rewrite of every row that has a day, so Hive keeps it as a
  /// calendar day (`SavedLocationHiveAdapter`) instead of the local-midnight
  /// moment older builds wrote. Reading already corrects a moved day (see
  /// `placeCalendarDay`); writing it back pins that day for good, so later
  /// timezone changes, however large, can't move it again. The values don't
  /// change, so nothing is marked for upload.
  Future<void> _storeDaysAsCalendarDays(SharedPreferences prefs) async {
    if (prefs.getBool(_calendarDaysKey) ?? false) return;
    final box = _box;
    if (box == null || !box.isOpen) return;

    final rows = <String, SavedLocation>{
      for (final loc in box.values)
        if (loc.scheduledDate != null || loc.scheduledEndDate != null)
          loc.id: loc.copyWith(),
    };
    if (rows.isNotEmpty) {
      await box.putAll(rows);
      debugPrint('LocationRepository: stored ${rows.length} place days as '
          'calendar days');
    }
    await prefs.setBool(_calendarDaysKey, true);
  }

  static const String _unscheduledBackfillKey = 'unscheduled_backfill_v1';

  /// ONE-TIME backfill for the Unscheduled-bucket semantics flip.
  ///
  /// Until the flip, a row with no [SavedLocation.scheduledDate] PHANTOM-
  /// rendered: trip details showed it on its `createdAt` day, map surfaces
  /// on whatever day was selected. `isActiveOnDate` now returns false for
  /// null (the row lives in the Unscheduled bucket instead), so without
  /// this stamp every legacy undated row would silently jump from the day
  /// the user has been seeing it on into the bucket. Stamping
  /// `scheduledDate = local day of createdAt` reproduces the trip-details
  /// phantom exactly — zero visual change on upgrade day.
  ///
  /// Stamped rows are marked dirty (`isSynced: false`): the dirty-guard in
  /// [fetchRemoteLocations] then protects the stamp from being overwritten
  /// by the server's (still-null) copy, and the normal sync passes push it
  /// out opportunistically. Devices that re-run this on the same row stamp
  /// the same local day (createdAt is immutable), so collaborators
  /// converge. Rows null-dated AFTER this flip are deliberate bucket rows
  /// written through the normal paths — this one-shot never sees them.
  Future<void> _backfillUnscheduledDates(SharedPreferences prefs) async {
    if (prefs.getBool(_unscheduledBackfillKey) ?? false) return;
    final box = _box;
    if (box == null || !box.isOpen) return;

    final stamped = <String, SavedLocation>{
      for (final loc in box.values)
        if (loc.scheduledDate == null)
          loc.id: loc.copyWith(
            isSynced: false,
            scheduledDate: DateTime(
              loc.createdAt.year,
              loc.createdAt.month,
              loc.createdAt.day,
            ),
          ),
    };
    if (stamped.isNotEmpty) {
      await box.putAll(stamped);
      debugPrint(
          'LocationRepository: backfilled ${stamped.length} undated rows to '
          'their created-day (unscheduled-bucket flip)');
    }
    await prefs.setBool(_unscheduledBackfillKey, true);
  }

  /// ONE-TIME repair of the `isSynced` flag on already-cached rows.
  ///
  /// Until [SavedLocation.fromJson] stopped trusting the server's `is_synced`
  /// column, EVERY row fetched from Supabase landed in Hive marked dirty (the
  /// column is a device-local flag that writes push as `false`). Two things
  /// then went wrong on every launch:
  ///   • [fetchRemoteLocations] treats a dirty local row as an unsaved edit
  ///     and skips the remote version — so changes made by a collaborator
  ///     never reached this device through the fetch path, and
  ///   • [syncUnsyncedLocations] re-uploaded those stale rows, overwriting
  ///     the OTHER person's newer edits on the server (the "my move went
  ///     back to day 1" bug in shared trips).
  /// The reader fix stops new rows from arriving dirty; this clears the ones
  /// already sitting in the box, so the first launch after the update doesn't
  /// fire one last round of stale uploads. Rows that came from a real offline
  /// edit are indistinguishable here and lose that edit — an acceptable
  /// trade against re-stomping a shared trip, since the server copy is the
  /// one every other device already agrees on.
  Future<void> _repairLegacySyncFlags(SharedPreferences prefs) async {
    if (prefs.getBool(_syncFlagRepairKey) ?? false) return;
    final box = _box;
    if (box == null || !box.isOpen) return;

    final repaired = <String, SavedLocation>{
      for (final loc in box.values)
        if (!loc.isSynced && loc.source == 'synced')
          loc.id: loc.copyWith(isSynced: true),
    };
    if (repaired.isNotEmpty) {
      await box.putAll(repaired);
      debugPrint(
          'LocationRepository: repaired ${repaired.length} stale isSynced flags');
    }
    await prefs.setBool(_syncFlagRepairKey, true);
  }

  /// Adds a location. Handles anonymous vs authenticated logic.
  Future<void> addLocation(SavedLocation location) async {
    await _ensureInitialized();
    final user = _supabase.auth.currentUser;

    String userId;
    String source;

    if (user != null) {
      userId = user.id;
      source = 'synced';
    } else {
      userId = await AnonymousUserService.id;
      source = 'local';
    }

    // Generate fingerprint if empty (though model requires it, let's ensure consistency)
    final fingerprint = location.fingerprint.isNotEmpty
        ? location.fingerprint
        : FingerprintUtils.generateFingerprint(
            name: location.name, lat: location.lat, lng: location.lng);

    final newLocation = location.copyWith(
      userId: userId,
      source: source,
      fingerprint: fingerprint,
      isSynced: false,
    );

    // Save locally first
    await _box!.put(newLocation.id, newLocation);

    // If authenticated, try to sync immediately
    if (user != null) {
      await syncLocation(newLocation);
    }
  }

  /// Adds many rows at once (trip duplication): the same owner/fingerprint
  /// stamping as [addLocation], ONE Hive putAll, then chunked upserts when
  /// signed in. A chunk that fails stays dirty for the next sync pass.
  Future<void> addLocationsBatch(List<SavedLocation> locations) async {
    if (locations.isEmpty) return;
    await _ensureInitialized();
    final user = _supabase.auth.currentUser;
    final userId = user?.id ?? await AnonymousUserService.id;
    final source = user != null ? 'synced' : 'local';

    final rows = <String, SavedLocation>{
      for (final l in locations)
        l.id: l.copyWith(
          userId: userId,
          source: source,
          isSynced: false,
          fingerprint: l.fingerprint.isNotEmpty
              ? l.fingerprint
              : FingerprintUtils.generateFingerprint(
                  name: l.name, lat: l.lat, lng: l.lng),
        ),
    };
    await _box!.putAll(rows);
    if (user == null) return;

    final list = rows.values.toList();
    for (var i = 0; i < list.length; i += 100) {
      final end = i + 100 > list.length ? list.length : i + 100;
      final chunk = list.sublist(i, end);
      try {
        await _upsertRows([for (final l in chunk) l.toJson()]);
        final now = DateTime.now();
        await _box!.putAll({
          for (final l in chunk)
            l.id: l.copyWith(isSynced: true, lastSyncedAt: now),
        });
      } catch (e) {
        debugPrint('addLocationsBatch: chunk $i-$end failed ($e) — '
            'rows stay dirty for the next sync pass');
      }
    }
  }

  /// Guest-only: moves every dated row of [tripId] by [days] in the local
  /// store — a trip planned without dates getting its real ones. Signed-in
  /// accounts use the set_trip_dates server function instead, which does
  /// the same shift atomically under the accommodation constraint. Returns
  /// how many rows moved.
  Future<int> shiftTripDaysLocally(String tripId, int days) async {
    await _ensureInitialized();
    if (days == 0) return 0;
    final shifted = <String, SavedLocation>{};
    for (final l in _box!.values) {
      if (l.tripId != tripId) continue;
      final start = l.scheduledDate;
      if (start == null) continue;
      final end = l.scheduledEndDate;
      shifted[l.id] = end == null
          ? l.copyWith(scheduledDate: shiftTripDay(start, days))
          : l.copyWith(
              scheduledDate: shiftTripDay(start, days),
              scheduledEndDate: shiftTripDay(end, days),
            );
    }
    if (shifted.isNotEmpty) await _box!.putAll(shifted);
    return shifted.length;
  }

  Future<void> deleteLocation(String id) async {
    await _ensureInitialized();
    final location = _box!.get(id);
    await _box!.delete(id);

    // Also delete from remote if authenticated and location was synced
    final user = _supabase.auth.currentUser;
    if (user != null && location != null) {
      try {
        await _supabase.from('locations').delete().eq('id', id);
      } catch (e) {
        debugPrint('Error deleting remote location: $e');
      }
    }
  }

  /// Updates specific fields of a location in both local and remote storage.
  Future<void> updateLocation(String id, Map<String, dynamic> updates) async {
    await _ensureInitialized();
    final localLocation = _box!.get(id);
    if (localLocation == null) return;

    // Mark as not synced since we made local changes
    final updatedLocation =
        _applyWhitelisted(localLocation, updates).copyWith(isSynced: false);

    // Save updated location locally
    await _box!.put(id, updatedLocation);

    // Sync update to remote if authenticated
    final user = _supabase.auth.currentUser;
    if (user != null) {
      await syncLocation(updatedLocation);
    }
  }

  /// Applies [updates] to the local row only — the dirty flag is left as it
  /// is and nothing is uploaded. For rows the user cannot write on the
  /// server (a read-only collaborator) where a renewed photo list should
  /// still render on this device; the next server echo may overwrite it.
  Future<void> patchLocationLocally(
      String id, Map<String, dynamic> updates) async {
    await _ensureInitialized();
    final localLocation = _box!.get(id);
    if (localLocation == null) return;
    await _box!.put(id, _applyWhitelisted(localLocation, updates));
  }

  /// Applies a whitelisted update map to [localLocation] via type-safe
  /// copyWith calls (no JSON round-trip). Shared by [updateLocation] and
  /// [updateLocationsBatch] so single and bulk writes can never drift.
  /// Unknown keys are silently ignored — add new columns HERE.
  SavedLocation _applyWhitelisted(
      SavedLocation localLocation, Map<String, dynamic> updates) {
    var updatedLocation = localLocation;

    // Apply updates using copyWith for type-safe updates
    if (updates.containsKey('trip_id')) {
      updatedLocation =
          updatedLocation.copyWith(tripId: updates['trip_id'] as String?);
    }
    if (updates.containsKey('is_skipped')) {
      updatedLocation =
          updatedLocation.copyWith(isSkipped: updates['is_skipped'] as bool);
    }
    if (updates.containsKey('is_done')) {
      // The visit time rides with the tick: stamped when a stop turns
      // visited (an explicit 'done_at' wins, e.g. a time picked by hand),
      // kept when it already was, cleared on un-marking.
      final done = updates['is_done'] as bool;
      final DateTime? at = !done
          ? null
          : updates['done_at'] as DateTime? ??
              (updatedLocation.isDone ? updatedLocation.doneAt : null) ??
              DateTime.now();
      updatedLocation = updatedLocation.copyWith(isDone: done, doneAt: at);
    }
    if (updates.containsKey('is_accommodation')) {
      updatedLocation = updatedLocation.copyWith(
          isAccommodation: updates['is_accommodation'] as bool);
    }
    if (updates.containsKey('tag')) {
      // Sentinel-aware in copyWith: null really clears the tag.
      updatedLocation =
          updatedLocation.copyWith(tag: updates['tag'] as String?);
    }
    if (updates.containsKey('photo_references')) {
      // Photo renewals (PlacePhotoRefreshService) replace the whole gallery
      // list with Google's current one; an empty list clears it.
      final raw = updates['photo_references'];
      if (raw is List) {
        updatedLocation = updatedLocation
            .copyWith(photoReferences: [for (final r in raw) r.toString()]);
      }
    }
    if (updates.containsKey('photo_reference')) {
      // Cover photo; '' clears it (copyWith has no sentinel for this field,
      // and effectivePhotoReferences already treats '' as absent).
      final raw = updates['photo_reference'];
      if (raw is String) {
        updatedLocation = updatedLocation.copyWith(photoReference: raw);
      }
    }
    if (updates.containsKey('photo_attributions')) {
      final raw = updates['photo_attributions'];
      if (raw is List) {
        updatedLocation = updatedLocation
            .copyWith(photoAttributions: [for (final a in raw) a.toString()]);
      }
    }
    if (updates.containsKey('floor')) {
      // Floor / unit from Place Details; '' = looked up, none.
      final raw = updates['floor'];
      if (raw is String) {
        updatedLocation = updatedLocation.copyWith(floor: raw);
      }
    }
    if (updates.containsKey('place_types')) {
      // Google's type list — backfilled by the photo renewal for rows saved
      // before it was stored, and carrying the hand-picked transport mode
      // (see place_tags.dart). Replaced whole; an empty list clears it.
      final raw = updates['place_types'];
      if (raw is List) {
        updatedLocation = updatedLocation
            .copyWith(placeTypes: [for (final t in raw) t.toString()]);
      }
    }
    if (updates.containsKey('scheduled_date')) {
      final dateStr = updates['scheduled_date'];
      final parsedDate =
          dateStr is String ? DateTime.parse(dateStr) : dateStr as DateTime?;
      // Sentinel-aware in copyWith: null really clears the date — the row
      // moves to the Unscheduled bucket. An unscheduled row must never
      // keep a span end (DB CHECK end >= start assumes a start), so the
      // range is cleared with it.
      updatedLocation = parsedDate == null
          ? updatedLocation.copyWith(
              scheduledDate: null, scheduledEndDate: null)
          : updatedLocation.copyWith(scheduledDate: parsedDate);
    }
    if (updates.containsKey('stay_duration')) {
      updatedLocation = updatedLocation.copyWith(
          stayDuration: updates['stay_duration'] as int);
    }
    if (updates.containsKey('name')) {
      updatedLocation =
          updatedLocation.copyWith(name: updates['name'] as String);
    }
    if (updates.containsKey('google_opening_hours')) {
      // Accept either an in-memory typed list (from the refresh path) or a
      // JSON list (from a Supabase write that came through this method).
      final raw = updates['google_opening_hours'];
      List<OpeningPeriod>? periods;
      if (raw is List<OpeningPeriod>) {
        periods = raw;
      } else if (raw is List) {
        periods = raw
            .map((e) => OpeningPeriod.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      // Note: googleOpeningHours uses simple `?? this.x` in copyWith — we
      // never need to clear it (a refetch either returns new periods or we
      // keep the old ones), so passing null here would be a no-op. Skip the
      // copyWith call entirely on null to match that semantic.
      if (periods != null) {
        updatedLocation = updatedLocation.copyWith(googleOpeningHours: periods);
      }
    }
    if (updates.containsKey('user_closing_minute_override')) {
      // copyWith uses a sentinel for this field, so passing null clears it
      // (this is "Reset to Google" from the UI).
      updatedLocation = updatedLocation.copyWith(
        userClosingMinuteOverride:
            updates['user_closing_minute_override'] as int?,
      );
    }
    if (updates.containsKey('hours_last_refreshed_at')) {
      final raw = updates['hours_last_refreshed_at'];
      final dt =
          raw is DateTime ? raw : (raw is String ? DateTime.parse(raw) : null);
      if (dt != null) {
        updatedLocation = updatedLocation.copyWith(hoursLastRefreshedAt: dt);
      }
    }
    if (updates.containsKey('scheduled_end_date')) {
      // Sentinel-aware in copyWith — passing null clears the range
      // (revert to single-day stay).
      final raw = updates['scheduled_end_date'];
      final parsed = raw is String ? DateTime.parse(raw) : raw as DateTime?;
      updatedLocation = updatedLocation.copyWith(scheduledEndDate: parsed);
    }

    return updatedLocation;
  }

  /// Bulk sibling of [updateLocation]: applies each row's whitelisted
  /// update map (see [_applyWhitelisted] — identical semantics, so single
  /// and batch writes can never drift), commits ONE Hive `putAll`, then —
  /// when authenticated — upserts to Supabase in chunks of 100.
  ///
  /// UPDATE-only by design: the collaborator push-notification trigger
  /// fires on INSERT, so a distribution applied through here sends ZERO
  /// pushes (a copy/insert-based apply would ping every member per row).
  /// Ownership rule matches [syncLocation]: only anonymous-origin rows are
  /// stamped with the current user's id — rows that already have an owner
  /// keep it (the documented ownership-flip trap in shared trips).
  /// A failed chunk stays dirty locally and is retried by the normal
  /// [syncUnsyncedLocations] passes.
  Future<void> updateLocationsBatch(
      Map<String, Map<String, dynamic>> updatesById) async {
    await _ensureInitialized();

    final dirty = <String, SavedLocation>{};
    for (final entry in updatesById.entries) {
      final local = _box!.get(entry.key);
      if (local == null) continue;
      dirty[entry.key] =
          _applyWhitelisted(local, entry.value).copyWith(isSynced: false);
    }
    if (dirty.isEmpty) return;
    await _box!.putAll(dirty);

    final user = _supabase.auth.currentUser;
    if (user == null) return; // guest: local-only, syncs on login

    final toSync = [
      for (final loc in dirty.values)
        loc.source == 'local'
            ? loc.copyWith(userId: user.id, source: 'synced')
            : loc
    ];
    for (var i = 0; i < toSync.length; i += 100) {
      final end = i + 100 > toSync.length ? toSync.length : i + 100;
      final chunk = toSync.sublist(i, end);
      try {
        await _upsertRows([for (final l in chunk) l.toJson()]);
        final now = DateTime.now();
        await _box!.putAll({
          for (final l in chunk)
            l.id:
                l.copyWith(isSynced: true, lastSyncedAt: now, source: 'synced')
        });
      } catch (e) {
        debugPrint('updateLocationsBatch: chunk $i-$end failed ($e) — '
            'rows stay dirty for the next sync pass');
      }
    }
  }

  /// Upserts [rows] into `locations`. When the server rejects a column it
  /// doesn't have yet (PostgREST PGRST204: this build is ahead of its
  /// migration), that column is dropped from every row and the write is
  /// retried, so everything else still syncs. Without this, one missing
  /// column silently kept EVERY edit and every new place on the device:
  /// members added stops that never reached the database, and tag changes
  /// never reached other members. The log line names the column so the
  /// missing migration is obvious.
  Future<void> _upsertRows(List<Map<String, dynamic>> rows) async {
    var pending = rows;
    for (var attempt = 0; attempt < 8; attempt++) {
      try {
        await _supabase.from('locations').upsert(pending);
        return;
      } on PostgrestException catch (e) {
        final column = e.code == postgrestUnknownColumnCode
            ? unknownColumnFromPostgrestMessage(e.message)
            : null;
        if (column == null || !pending.first.containsKey(column)) rethrow;
        debugPrint('locations upsert: the server has no "$column" column yet; '
            'retrying without it. The pending migration must be applied, '
            'until then this field is not saved to the cloud.');
        pending = [
          for (final row in pending) {...row}..remove(column),
        ];
      }
    }
  }

  /// Pushes a single location to Supabase.
  Future<void> syncLocation(SavedLocation location) async {
    // Assuming calling method ensures initialization, but safer to check if box is needed
    // However, this is usually called from addLocation/syncOnLogin which await init.
    // We only access _box at the end.

    final user = _supabase.auth.currentUser;
    if (user == null) return;

    // Only anonymous-origin rows ('local') get stamped with the current
    // user's id. Rows that already have an owner keep it — unconditionally
    // overwriting user_id here used to flip ownership of the OWNER's rows to
    // whichever collaborator last edited them in a shared trip.
    final locationToSync = location.source == 'local'
        ? location.copyWith(userId: user.id, source: 'synced')
        : location;

    try {
      await _upsertRows([locationToSync.toJson()]);

      // Update local state to synced
      final syncedLoc = locationToSync.copyWith(
          isSynced: true, lastSyncedAt: DateTime.now(), source: 'synced');

      // We need to ensure box is ready before writing
      if (_box == null || !_box!.isOpen) await _ensureInitialized();
      await _box!.put(syncedLoc.id, syncedLoc);
    } on PostgrestException catch (e) {
      debugPrint('Sync failed for ${location.name}: $e');
      // The server REFUSED the write (RLS / permission), not a blip: the
      // row would otherwise sit "pending" forever — and a pending row
      // ignores every realtime update and survives every ghost sweep, so
      // this device would stop seeing other members' edits and deletes for
      // it. Fall back to the server's copy of the row instead.
      if (e.code == '42501' || e.code == '403') {
        await _revertToRemoteCopy(location.id);
      }
    } catch (e) {
      debugPrint('Sync failed for ${location.name}: $e');
    }
  }

  /// Replaces the local row with the server's version (or drops it when
  /// the server no longer has it). Best-effort — a network failure leaves
  /// the pending row for the next sync pass.
  Future<void> _revertToRemoteCopy(String id) async {
    try {
      final row =
          await _supabase.from('locations').select().eq('id', id).maybeSingle();
      if (_box == null || !_box!.isOpen) await _ensureInitialized();
      if (row == null) {
        await _box!.delete(id);
      } else {
        await _box!.put(id, SavedLocation.fromJson(row));
      }
      debugPrint('syncLocation: local edit to $id discarded (server refused)');
    } catch (e) {
      debugPrint('syncLocation: could not revert $id to the server copy: $e');
    }
  }

  /// The main sync process to be called after login.
  /// Merges anonymous local data with remote user data.
  Future<void> syncOnLogin() async {
    await _ensureInitialized();
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    // Step 1: Fetch all remote locations (including from collaborative trips)
    // RLS policies handle access control automatically
    List<SavedLocation> remoteLocations = [];
    try {
      // Don't filter by user_id - let RLS handle it
      final response = await _supabase.from('locations').select();

      remoteLocations = (response as List)
          .map((data) => SavedLocation.fromJson(data))
          .toList();

      debugPrint(
          'syncOnLogin: Fetched ${remoteLocations.length} locations (including collaborative trips)');
    } catch (e) {
      debugPrint('Error syncing fetch remote: $e');
      return; // Stop if we can't get remote state
    }

    // Map remote locations by fingerprint for O(1) lookup
    final remoteMap = {for (var loc in remoteLocations) loc.fingerprint: loc};

    // Step 2: Load all anonymous local locations
    final localAnonymous =
        _box!.values.where((loc) => loc.source == 'local').toList();

    // Step 3: Search for conflicts and upload missing
    for (final localLoc in localAnonymous) {
      if (remoteMap.containsKey(localLoc.fingerprint)) {
        // CONFLICT: Fingerprint exists in remote DB.
        final remoteVersion = remoteMap[localLoc.fingerprint]!;

        if (remoteVersion.userId == user.id) {
          // The remote location belongs to us — merge local-only changes and sync.
          final mergedLocation = remoteVersion.copyWith(
            isSkipped: localLoc.isSkipped,
            stayDuration: localLoc.stayDuration,
            scheduledDate: localLoc.scheduledDate,
            scheduledEndDate: localLoc.scheduledEndDate,
            isSynced: false,
          );
          await _box!.put(remoteVersion.id, mergedLocation);
          await _box!.delete(localLoc.id);
          await syncLocation(mergedLocation);
        } else {
          // The remote location belongs to another user (e.g. a collaborative trip).
          // We cannot write to their row — just adopt the remote version locally
          // and discard the anonymous local copy.
          if (_box!.get(remoteVersion.id) == null) {
            await _box!.put(remoteVersion.id, remoteVersion);
          }
          await _box!.delete(localLoc.id);
        }
      } else {
        // Rule: If local fingerprint does not exist in remote DB, upload it.
        // We must update the fields to match the authenticated user.
        final toUpload = localLoc.copyWith(
            userId: user.id,
            source: 'synced',
            isSynced: false // Set false initially until upload succeeds
            );

        // This effectively replaces the anonymous key with the new authenticated one locally
        // (if ID stays same, it overwrites; if ID changes, we delete old)
        // Usually UUIDs are generated locally.

        await _box!.put(toUpload.id, toUpload); // Save updated version

        try {
          await syncLocation(toUpload); // Try to sync
        } catch (e) {
          debugPrint('Failed to sync previously anonymous location: $e');
          // It remains isSynced=false, source=synced to be picked up by background sync later
        }
      }
    }

    // Step 4: Store remote locations locally for offline access (and replace any remaining anonymous)
    for (final remoteLoc in remoteLocations) {
      // Only add if it doesn't exist to avoid overwriting a just-merged location.
      final existing = _box!.get(remoteLoc.id);
      if (existing == null) {
        await _box!.put(remoteLoc.id, remoteLoc);
      }
    }
  }

  /// Syncs any local items marked as 'synced' source but isSynced = false.
  Future<void> syncUnsyncedLocations() async {
    await _ensureInitialized();
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    // NOT filtered by userId: in a shared trip a collaborator edits rows the
    // OWNER created, so scoping the retry to own-rows meant a collaborator's
    // failed edit (offline, token refresh) was dropped forever. RLS is the
    // real gate — a push the server won't accept simply fails again.
    final unsynced = _box!.values
        .where((loc) => !loc.isSynced && loc.source == 'synced')
        .toList();

    if (unsynced.isEmpty) return;
    debugPrint('Syncing ${unsynced.length} pending locations...');

    for (final loc in unsynced) {
      await syncLocation(loc);
    }
  }

  /// Fetches remote locations and updates local cache.
  /// Typically called on app start or refresh.
  /// Fetches ALL locations the user has access to (owned + collaborative trips).
  /// RLS policies handle access control automatically.
  ///
  /// Returns true when the cache now mirrors the server, false when the
  /// server couldn't be reached (nothing was changed locally). Callers that
  /// promise the user "up to date" must check it — a swallowed failure here
  /// used to leave the refresh button reporting success while a member's
  /// deletion stayed on screen.
  Future<bool> fetchRemoteLocations() async {
    await _ensureInitialized();
    final user = _supabase.auth.currentUser;
    if (user == null) return true; // Anonymous user only sees local

    try {
      // Don't filter by user_id - let RLS policies handle access control
      // This will return locations the user owns AND locations from trips they collaborate on
      final List<dynamic> data = await _selectAllVisibleLocations();
      debugPrint(
          'fetchRemoteLocations: Fetched ${data.length} locations (including collaborative trips)');

      // Batch-write all locations in a single putAll call instead of N individual
      // put() calls. Each individual put fires its own Hive watch event, so N puts
      // would trigger N stream emissions → N marker redraws → N map blinks.
      //
      // Preserve local rows that still have pending changes (isSynced == false).
      // Without this guard a refresh runs right after a local edit can overwrite
      // the edit with the older remote version — e.g. when an upsert is still
      // in-flight, or when a new column hasn't been migrated yet so the upsert
      // failed silently. syncUnsyncedLocations() retries the push later.
      if (data.isNotEmpty) {
        final Map<String, SavedLocation> batch = {};
        int skipped = 0;
        int unchanged = 0;
        for (final item in data) {
          final remoteLoc = SavedLocation.fromJson(item);
          final existing = _box!.get(remoteLoc.id);
          if (existing != null && !existing.isSynced) {
            skipped++;
            continue;
          }
          // IDENTICAL rows are not rewritten. Every put fires a Hive watch
          // event and re-emits the full list to every watcher (map markers,
          // trip-detail list, home derivations) — so blindly rewriting all
          // N rows on each refresh caused a rebuild storm right in the
          // middle of the home → trip-details push transition, growing
          // with the account's location count. Steady-state refreshes now
          // write nothing and stay silent.
          //
          // contentSignature, NOT toJson equality: rows created on THIS
          // device hold a local-time createdAt and a fresher lastSyncedAt
          // than their server copy, so JSON never matched for them and they
          // were rewritten on every refresh — the storm survived for exactly
          // the user's own places.
          if (existing != null &&
              existing.contentSignature() == remoteLoc.contentSignature()) {
            unchanged++;
            continue;
          }
          batch[remoteLoc.id] = remoteLoc;
        }
        if (batch.isNotEmpty) {
          await _box!.putAll(batch);
        }
        if (skipped > 0 || batch.isNotEmpty) {
          debugPrint('fetchRemoteLocations: wrote ${batch.length}, '
              '$unchanged unchanged, $skipped pending-local skipped');
        }
      }

      // GHOST SWEEP. The response above is the COMPLETE set this account may
      // see (no filters — RLS scopes it), so any local row that claims to be
      // synced yet is absent remotely was deleted remotely (or its trip
      // access was revoked) — and without this pass it lingered forever:
      // the merge only ever added and updated, which is exactly how a
      // collaborator's device ends up with a different location count than
      // the owner's (Hong Kong trip incident, Aug 2026). Pending local rows
      // (isSynced == false) are unpushed creates/edits, not ghosts — kept.
      final remoteIds = <String>{
        for (final item in data) item['id'] as String,
      };
      final ghosts = <dynamic>[
        for (final loc in _box!.values)
          if (loc.isSynced && !remoteIds.contains(loc.id)) loc.id,
      ];
      if (ghosts.isNotEmpty) {
        await _box!.deleteAll(ghosts);
        debugPrint(
            'fetchRemoteLocations: removed ${ghosts.length} remotely-deleted rows');
      }
      return true;
    } catch (e) {
      debugPrint('Error fetching remote locations: $e');
      return false;
    }
  }

  /// The one select behind [fetchRemoteLocations], retried once behind an
  /// explicit session refresh when the token has expired: after a long
  /// suspension the first request often races the SDK's own refresh and
  /// fails with an expired JWT — a silent failure that made "refresh" a
  /// no-op exactly when the user needed it most.
  Future<List<dynamic>> _selectAllVisibleLocations() async {
    Future<List<dynamic>> select() async => await _supabase
        .from('locations')
        .select()
        .order('created_at', ascending: false) as List<dynamic>;
    try {
      return await select();
    } on PostgrestException catch (e) {
      final expired = e.code == 'PGRST301' ||
          e.code == '401' ||
          e.message.toLowerCase().contains('jwt');
      if (!expired) rethrow;
      debugPrint(
          'fetchRemoteLocations: token expired — refreshing session, retrying');
      await _supabase.auth.refreshSession();
      return await select();
    }
  }

  /// Get locations for a specific user ID
  Future<List<SavedLocation>> getLocationsByUserId(String userId) async {
    await _ensureInitialized();
    try {
      final response = await _supabase
          .from('locations')
          .select()
          .eq('user_id', userId)
          .order('created_at', ascending: false);

      return (response as List)
          .map((data) => SavedLocation.fromJson(data))
          .toList();
    } catch (e) {
      debugPrint('Error getting locations by user ID: $e');
      return [];
    }
  }

  /// Sync local locations to remote with conflict resolution by fingerprint
  Future<SyncResult> syncLocalLocations({
    required List<SavedLocation> localLocations,
    required List<SavedLocation> remoteLocations,
  }) async {
    await _ensureInitialized();
    final result = SyncResult();

    // Build fingerprint map of remote locations
    final remoteByFingerprint = {
      for (var loc in remoteLocations)
        if (loc.fingerprint.isNotEmpty) loc.fingerprint: loc
    };

    for (final localLoc in localLocations) {
      try {
        final localFp = localLoc.fingerprint;

        // Skip if fingerprint already exists in remote
        if (remoteByFingerprint.containsKey(localFp)) {
          result.skippedCount++;
          continue;
        }

        // Upload unique location
        await syncLocation(localLoc);
        result.uploadedCount++;
      } catch (e) {
        debugPrint('Error syncing location ${localLoc.name}: $e');
        result.errors.add('${localLoc.name}: ${e.toString()}');
      }
    }

    return result;
  }

  Stream<List<SavedLocation>> watchLocations() async* {
    // Content dedupe at the source: sync loops and realtime re-puts rewrite
    // unchanged rows, and every debounced Hive burst then emitted a fresh —
    // but content-identical — snapshot. Each of those rebuilt every watcher
    // in the app (home trip cards, trip details, the map pipeline). Swallow
    // no-op emissions here so every consumer inherits the fix.
    // Order-sensitive by design: a genuine reorder still emits.
    // contentSignature (not toJson): sync-metadata-only rewrites — the
    // isSynced/lastSyncedAt flip after a push, a server echo's UTC
    // created_at — change nothing the UI shows, so they must not emit.
    String? lastFingerprint;
    await for (final locations in _createWatchStream()) {
      final buffer = StringBuffer();
      for (final location in locations) {
        buffer
          ..write(location.contentSignature())
          ..write('');
      }
      final fingerprint = buffer.toString();
      if (fingerprint == lastFingerprint) continue;
      lastFingerprint = fingerprint;
      yield locations;
    }
  }

  /// Creates a stream that properly initializes the Hive box before watching.
  /// This returns a stream that first emits current contents, then watches for changes.
  ///
  /// The watch portion is DEBOUNCED (100 ms) so that bulk writes — e.g.
  /// fetchRemoteLocations() writing N locations via putAll, or syncOnLogin()
  /// writing N individual entries — collapse into a single stream emission.
  /// Without debouncing, each individual Hive write fires its own watch event,
  /// causing the marker-bitmap FutureProvider to re-run N times → N map blinks.
  Stream<List<SavedLocation>> _createWatchStream() async* {
    try {
      await _ensureInitialized();
      debugPrint('watchLocations: Box initialized, has ${_box!.length} items');

      // PERFORMANCE: Trigger lazy background sync if migration set the flag
      _syncDataInBackgroundIfNeeded();

      // Emit current contents immediately (no debounce for the initial snapshot)
      final initialData = _box!.values.toList();
      debugPrint(
          'watchLocations: Emitting initial data with ${initialData.length} items');
      yield initialData;

      // Watch for future changes — debounced so rapid consecutive Hive writes
      // (bulk fetch, sync loops, realtime bursts) only trigger ONE emission.
      Timer? debounceTimer;
      final controller = StreamController<void>();

      final sub = _box!.watch().listen(
        (_) {
          debounceTimer?.cancel();
          debounceTimer = Timer(const Duration(milliseconds: 100), () {
            if (!controller.isClosed) controller.add(null);
          });
        },
        onError: controller.addError,
        onDone: controller.close,
      );

      try {
        await for (final _ in controller.stream) {
          final data = _box!.values.toList();
          debugPrint(
              'watchLocations: Box changed (debounced), now has ${data.length} items');
          yield data;
        }
      } finally {
        await sub.cancel();
        debounceTimer?.cancel();
        if (!controller.isClosed) await controller.close();
      }
    } catch (e) {
      debugPrint('watchLocations error: $e');
      yield const <SavedLocation>[];
    }
  }

  /// PERFORMANCE: Non-blocking background data sync triggered after migration
  void _syncDataInBackgroundIfNeeded() {
    Future(() async {
      try {
        final prefs = SharedPrefsCache.instance;
        final needsSync = prefs.getBool(_needsDataSyncKey) ?? false;

        if (needsSync) {
          debugPrint('Starting background data sync after migration...');
          await fetchRemoteLocations();
          await prefs.setBool(_needsDataSyncKey, false);
          debugPrint('Background data sync completed.');
        }
      } catch (e) {
        debugPrint('Error in background data sync: $e');
      }
    });
  }

  /// Deletes all locations belonging to [tripId] that are owned by the current user.
  /// Removes from both Supabase and the local Hive cache.
  /// Called before deleting a trip when the user chooses to discard locations too.
  Future<void> deleteLocationsByTripId(String tripId) async {
    await _ensureInitialized();
    final user = _supabase.auth.currentUser;

    // Signed in: delete from Supabase (filter by user_id so RLS is respected
    // and other collaborators' locations are not touched). A guest's places
    // live only on this device: there is no server row to delete, and an
    // empty user_id filter is rejected by the server (uuid column).
    if (user != null) {
      await _supabase
          .from('locations')
          .delete()
          .eq('trip_id', tripId)
          .eq('user_id', user.id);
    }

    // Delete matching entries from the local Hive cache immediately so the map
    // updates without waiting for the realtime subscription.
    final keysToDelete = _box!.values
        .where((loc) =>
            loc.tripId == tripId && (user == null || loc.userId == user.id))
        .map((loc) => loc.id)
        .toList();
    if (keysToDelete.isNotEmpty) {
      await _box!.deleteAll(keysToDelete);
    }
  }

  /// A trip was deleted and its places kept: the places on this device lose
  /// their trip link, as the server's ON DELETE SET NULL does for synced
  /// rows. For a guest this is the only copy, and a link to a trip that no
  /// longer exists would fail the trip_id foreign key when the places upload
  /// at sign-in. The dirty flag is left as it is: nothing is uploaded here.
  Future<void> detachLocationsFromTrip(String tripId) async {
    await _ensureInitialized();
    final detached = {
      for (final loc in _box!.values)
        if (loc.tripId == tripId)
          loc.id: _applyWhitelisted(loc, {'trip_id': null}),
    };
    if (detached.isNotEmpty) await _box!.putAll(detached);
  }

  /// Get the count of local (anonymous) locations
  Future<int> getLocalLocationCount() async {
    await _ensureInitialized();
    return _box!.values.where((loc) => loc.source == 'local').length;
  }

  Future<void> cleanUpAnonymousData() async {
    await _ensureInitialized();
    // Remove any remaining locations with source='local' if we are logged in.
    // This is a safety cleanup, though syncOnLogin should handle it.
    if (_supabase.auth.currentUser != null) {
      final anonKeys = _box!.values
          .where((loc) => loc.source == 'local')
          .map((loc) => loc.id)
          .toList();
      await _box!.deleteAll(anonKeys);
    }
  }

  /// Clears all locations from the local Hive cache.
  /// Called on sign-out so the next user who logs in on the same device starts
  /// with an empty box and cannot see the previous user's locations.
  Future<void> clearUserData() async {
    await _ensureInitialized();
    await _box!.clear();
  }

  // ---------------------------------------------------------------------
  // Realtime subscription (unfiltered — RLS scopes events per subscriber,
  // which is what lets collaborators receive changes to shared-trip rows).
  //
  // Reliability model: the old implementation called `.subscribe()` with no
  // status callback and guarded re-entry with `_subscription != null`. One
  // failed join (socket race on cold start, token refresh mid-join, network
  // blip) left a permanently errored channel that the guard then pinned for
  // the whole app session — devices connected the websocket but never held a
  // postgres_changes registration, so no edits/deletes ever streamed. Now:
  //   • subscribe() is a no-op only while the channel is healthy for the
  //     CURRENT user (re-subscribes if the signed-in user changed);
  //   • join failures (channelError / timedOut / unexpected close) schedule
  //     an exponential-backoff retry that rebuilds the channel from scratch;
  //   • teardown is tracked so an intentional unsubscribe() doesn't retry.
  // Network drops need no handling here — realtime_client reconnects the
  // socket and rejoins healthy channels on its own.
  // ---------------------------------------------------------------------

  String? _subscribedUserId;
  Timer? _retryTimer;
  int _retryAttempt = 0;
  bool _teardownInProgress = false;
  bool _everSubscribed = false;
  DateTime? _lastCatchUpAt;

  /// Channel health as reported by the subscribe callback (the channel's own
  /// state getters are package-internal). `_channelLive` is true between a
  /// 'subscribed' and the next error/close; `_joinInFlight` while a join is
  /// pending its first status.
  bool _channelLive = false;
  bool _joinInFlight = false;

  void subscribeToRealtimeChanges() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    if (_subscription != null && _subscribedUserId == user.id) {
      // Healthy (or join in flight) for this user — nothing to do. A channel
      // that is errored/closed with NO retry pending (the backoff timer can
      // be lost across an app suspension) is rebuilt right here, so a
      // resume / manual refresh always ends with a live registration.
      if (_channelLive || _joinInFlight || (_retryTimer?.isActive ?? false)) {
        return;
      }
      debugPrint(
          'LocationRealtime: channel dead with no retry pending — rebuilding');
      _resetChannel();
    } else if (_subscription != null) {
      // Different user than the active channel (logout → login): rebuild.
      _resetChannel();
    }

    _retryTimer?.cancel();
    _subscribedUserId = user.id;
    _joinInFlight = true;
    _channelLive = false;
    debugPrint('LocationRealtime: subscribing for user ${user.id}');

    _subscription = _supabase
        .channel('public:locations')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'locations',
          callback: _handleRealtimePayload,
        )
        .subscribe((status, error) {
      switch (status) {
        case RealtimeSubscribeStatus.subscribed:
          _retryAttempt = 0;
          _joinInFlight = false;
          _channelLive = true;
          debugPrint('LocationRealtime: ✅ subscribed');
          // A REJOIN (socket drop, app suspension, token refresh, retry)
          // means events were missed: postgres_changes are never replayed,
          // so the only way to converge is one diff fetch. The very first
          // join skips it — the launch sync is already fetching.
          if (_everSubscribed) _scheduleCatchUp('rejoin');
          _everSubscribed = true;
        case RealtimeSubscribeStatus.channelError:
        case RealtimeSubscribeStatus.timedOut:
          _joinInFlight = false;
          _channelLive = false;
          debugPrint(
              'LocationRealtime: ❌ $status${error != null ? ' ($error)' : ''} — will retry');
          _scheduleRetry();
        case RealtimeSubscribeStatus.closed:
          _joinInFlight = false;
          _channelLive = false;
          // Fires for our own teardown too — only retry server closes.
          if (!_teardownInProgress) {
            debugPrint('LocationRealtime: channel closed — will retry');
            _scheduleRetry();
          }
      }
    });
  }

  void _handleRealtimePayload(PostgresChangePayload payload) {
    // Ensure box is ready before handling changes
    if (_box == null || !_box!.isOpen) {
      if (Hive.isBoxOpen(_boxName)) {
        _box = Hive.box<SavedLocation>(_boxName);
      } else {
        return; // Cannot handle update if box is closed
      }
    }

    debugPrint('Realtime location change: ${payload.eventType}');

    try {
      if (payload.eventType == PostgresChangeEvent.insert ||
          payload.eventType == PostgresChangeEvent.update) {
        final newLoc = SavedLocation.fromJson(payload.newRecord);
        final existing = _box!.get(newLoc.id);
        if (existing != null) {
          // A pending local edit wins until it has pushed — an echo of an
          // OLDER version must not clobber it (the push's own echo follows
          // and converges). Same guard as fetchRemoteLocations.
          if (!existing.isSynced) return;
          // Own-write echo / no-op update: identical content → no rewrite.
          // Each put re-emits the full list to every watcher; a batch of N
          // edits used to come back as N full-app rebuild storms.
          if (existing.contentSignature() == newLoc.contentSignature()) {
            return;
          }
        }
        _box!.put(newLoc.id, newLoc);
      } else if (payload.eventType == PostgresChangeEvent.delete) {
        final oldRecord = payload.oldRecord;
        if (oldRecord.containsKey('id')) {
          _box!.delete(oldRecord['id']);
        }
      }
    } catch (e) {
      debugPrint('Realtime callback error for ${payload.eventType}: $e');
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    // 2s, 4s, 8s … capped at 60s.
    final delay = Duration(seconds: (2 << _retryAttempt).clamp(2, 60));
    _retryAttempt = (_retryAttempt + 1).clamp(0, 6);
    _retryTimer = Timer(delay, () {
      if (_supabase.auth.currentUser == null) return;
      debugPrint(
          'LocationRealtime: retrying subscription (attempt $_retryAttempt)');
      _resetChannel();
      subscribeToRealtimeChanges();
    });
  }

  /// Detaches and asynchronously removes the current channel. Safe to call
  /// when the socket is already dead — removal errors are swallowed.
  void _resetChannel() {
    final channel = _subscription;
    _subscription = null;
    _subscribedUserId = null;
    if (channel == null) return;
    _teardownInProgress = true;
    unawaited(() async {
      try {
        await _supabase.removeChannel(channel);
      } catch (_) {
        // Socket already gone — nothing to clean up server-side.
      } finally {
        _teardownInProgress = false;
      }
    }());
  }

  void unsubscribe() {
    _retryTimer?.cancel();
    _retryAttempt = 0;
    _resetChannel();
  }

  /// Diff-fetch + pending-push pass, debounced so a flapping channel can't
  /// storm the server. Fire-and-forget; see [catchUp] for the awaitable form.
  void _scheduleCatchUp(String reason) {
    final now = DateTime.now();
    final last = _lastCatchUpAt;
    if (last != null && now.difference(last) < const Duration(seconds: 8)) {
      return;
    }
    unawaited(catchUp(reason));
  }

  /// Converges the local cache with the server: pulls everything this
  /// account can see (adds, edits, and — via the ghost sweep — deletes made
  /// while no live channel was listening), then re-pushes any local edit
  /// whose upload failed earlier. Returns false when the server couldn't be
  /// reached (the cache is left as it was).
  Future<bool> catchUp(String reason) async {
    _lastCatchUpAt = DateTime.now();
    debugPrint('LocationRealtime: catch-up ($reason)');
    final ok = await fetchRemoteLocations();
    if (ok) {
      try {
        await syncUnsyncedLocations();
      } catch (e) {
        debugPrint('LocationRealtime: pending push after catch-up failed: $e');
      }
    }
    return ok;
  }

  /// App came back to the foreground. Two things went stale while it was
  /// suspended: the realtime channel (the OS drops the socket, and every
  /// change other members made meanwhile is gone for good — postgres_changes
  /// don't replay) and therefore the local cache. Make sure a live channel
  /// exists for the signed-in user, then diff-fetch so their edits and
  /// deletes land NOW instead of at the next cold start. Anonymous users
  /// have nothing remote to reconcile.
  Future<void> reconcileAfterResume() async {
    if (_supabase.auth.currentUser == null) return;
    subscribeToRealtimeChanges(); // no-op while the channel is healthy
    await catchUp('resume');
  }
}
