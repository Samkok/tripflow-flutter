import 'package:hive/hive.dart';

part 'saved_location.g.dart';

/// One contiguous open→close interval for a place, mirroring a single entry
/// in Google Places `regular_opening_hours.periods`. Days follow Google's
/// convention: 0 = Sunday … 6 = Saturday (NOT Dart's `DateTime.weekday`).
/// Times are stored as minutes since midnight on [openDay] / [closeDay] so
/// comparisons and arithmetic don't need TimeOfDay around.
///
/// A 24/7 place is represented by a single period with [closeDay] and
/// [closeMinutes] both null. After-midnight closes (bar closes 02:00) are
/// represented by [closeDay] = openDay + 1 (mod 7).
@HiveType(typeId: 2)
class OpeningPeriod {
  @HiveField(0)
  final int openDay;
  @HiveField(1)
  final int openMinutes;
  @HiveField(2)
  final int? closeDay;
  @HiveField(3)
  final int? closeMinutes;

  const OpeningPeriod({
    required this.openDay,
    required this.openMinutes,
    this.closeDay,
    this.closeMinutes,
  });

  bool get isAlwaysOpen => closeDay == null && closeMinutes == null;

  Map<String, dynamic> toJson() => {
        'open_day': openDay,
        'open_minutes': openMinutes,
        'close_day': closeDay,
        'close_minutes': closeMinutes,
      };

  factory OpeningPeriod.fromJson(Map<String, dynamic> json) => OpeningPeriod(
        openDay: json['open_day'] as int,
        openMinutes: json['open_minutes'] as int,
        closeDay: json['close_day'] as int?,
        closeMinutes: json['close_minutes'] as int?,
      );
}

@HiveType(typeId: 1)
class SavedLocation extends HiveObject {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final String userId;

  @HiveField(2)
  final String name;

  @HiveField(3)
  final double lat;

  @HiveField(4)
  final double lng;

  @HiveField(5)
  final DateTime createdAt;

  @HiveField(6)
  final DateTime? lastSyncedAt;

  @HiveField(7)
  final bool isSynced;

  @HiveField(8)
  final String source; // 'local' or 'synced'

  @HiveField(9)
  final String fingerprint;

  @HiveField(10)
  final bool isSkipped;

  @HiveField(11)
  final int stayDuration; // in seconds

  @HiveField(12)
  final DateTime? scheduledDate;

  @HiveField(13)
  final String? tripId; // UUID of associated trip

  @HiveField(14)
  final String? photoReference;

  @HiveField(15)
  final List<String>? photoAttributions;

  @HiveField(16)
  final bool isDone;

  /// Up to 5 photo references for the in-card gallery. The first item is
  /// also stored in [photoReference] for back-compat with older clients.
  @HiveField(17)
  final List<String>? photoReferences;

  /// Google Places `place_id` for this location, captured at add time when
  /// the place came from a Places API result (search, nearby, reverse
  /// geocode). Null for older rows and for the manual-coord add path.
  /// When present, used to anchor external-app handoff (Google Maps, Grab)
  /// to the exact place rather than a coordinate, which avoids name-search
  /// ambiguity for renamed entries.
  @HiveField(18)
  final String? placeId;

  /// The Google place name as returned by the Places API at add time. We
  /// keep this separate from [name] so that even after a user edits the
  /// in-app label, we still have the canonical name to send to external
  /// apps. Null for older rows and rows that never had a Places result.
  @HiveField(19)
  final String? originalName;

  /// Per-day opening periods captured from Google Places at add time (or
  /// last refresh). Null for places with no hours data and for older rows
  /// captured before this column existed. Read-only — never overwritten by
  /// user edits; the user-facing override lives in [userClosingMinuteOverride].
  @HiveField(20)
  final List<OpeningPeriod>? googleOpeningHours;

  /// User-supplied closing time, in minutes since midnight (0–1439). When
  /// set, the optimizer's timing simulation treats this as the effective
  /// closing time regardless of what Google says — useful when the user
  /// knows local hours better, or wants a self-imposed cutoff. Null means
  /// "use Google's hours."
  @HiveField(21)
  final int? userClosingMinuteOverride;

  /// When [googleOpeningHours] was last fetched. Surfaced in the UI as
  /// "last refreshed N days ago" so users know whether to refresh before
  /// trusting the warnings.
  @HiveField(22)
  final DateTime? hoursLastRefreshedAt;

  /// Last day this location is "active" on the trip — inclusive, paired with
  /// [scheduledDate] as the start. Lets the user mark a hotel/accommodation
  /// as spanning multiple days so it appears on every day in `[start..end]`.
  /// Null means single-day (legacy behavior). When non-null, must be
  /// on-or-after [scheduledDate].
  @HiveField(23)
  final DateTime? scheduledEndDate;

  /// True when this location is the accommodation (hotel/stay) for the
  /// day(s) it spans. Business rule: at most ONE accommodation per trip-day —
  /// enforced client-side with a replace flow and by the DB exclusion
  /// constraint `locations_one_accommodation_per_day`.
  @HiveField(24, defaultValue: false)
  final bool isAccommodation;

  /// Fixed-set place tag key (see PlaceTag in utils/place_tags.dart); the
  /// single-day map paints the pin in the tag's colour. Null = untagged.
  @HiveField(25)
  final String? tag;

  /// Google place types captured when the stop was added, so a tag can be
  /// suggested again later. Null for rows written before tags existed.
  @HiveField(26)
  final List<String>? placeTypes;

  /// True when this place was HANDED OVER to the trip owner: a member who
  /// added it left the trip, was removed, or deleted their account (server
  /// column `handed_over_from`, set by the hand-over functions only). The
  /// owner keeps the place, and it does not count as one of their own
  /// places — they never added it. Read-only here: never sent back.
  @HiveField(27, defaultValue: false)
  final bool handedOver;

  /// Floor / unit inside the building as Google lists it, composed for
  /// display ("23/F · Shop 2301"). Null = never looked up (rows saved
  /// before this field, or added without Place Details); '' = looked up,
  /// Google lists nothing. Server column `floor`.
  @HiveField(28)
  final String? floor;

  /// When the stop was marked visited ("Visited 09:34"). Set by this
  /// device at the tap, so a tap made offline keeps its own moment; the
  /// server trigger stamps rows from builds that only send `is_done`.
  /// Null while not done, and for stops ticked before the column existed.
  /// Server column `done_at`.
  @HiveField(29)
  final DateTime? doneAt;

  SavedLocation({
    required this.id,
    required this.userId,
    required this.name,
    required this.lat,
    required this.lng,
    required this.createdAt,
    this.lastSyncedAt,
    this.isSynced = false,
    this.source = 'local',
    required this.fingerprint,
    this.isSkipped = false,
    this.isDone = false,
    this.stayDuration = 0,
    this.scheduledDate,
    this.tripId,
    this.photoReference,
    this.photoReferences,
    this.photoAttributions,
    this.placeId,
    this.originalName,
    this.googleOpeningHours,
    this.userClosingMinuteOverride,
    this.hoursLastRefreshedAt,
    this.scheduledEndDate,
    this.isAccommodation = false,
    this.tag,
    this.placeTypes,
    this.handedOver = false,
    this.floor,
    this.doneAt,
  });

  /// Effective gallery list: prefers [photoReferences]; falls back to a
  /// single-item list built from [photoReference] for rows written by older
  /// clients.
  List<String> get effectivePhotoReferences {
    if (photoReferences != null && photoReferences!.isNotEmpty) {
      return photoReferences!;
    }
    if (photoReference != null && photoReference!.isNotEmpty) {
      return [photoReference!];
    }
    return const [];
  }

  // Sentinel used to distinguish "caller passed null" from "caller omitted the param".
  // Required because `param ?? this.field` silently ignores an explicit null.
  static const _unset = Object();

  SavedLocation copyWith({
    String? id,
    String? userId,
    String? name,
    double? lat,
    double? lng,
    DateTime? createdAt,
    DateTime? lastSyncedAt,
    bool? isSynced,
    String? source,
    String? fingerprint,
    bool? isSkipped,
    bool? isDone,
    int? stayDuration,
    // Sentinel-nullable: `copyWith(scheduledDate: null)` really CLEARS the
    // date (→ the Unscheduled bucket); omitting the param keeps it.
    Object? scheduledDate = _unset,
    Object? tripId = _unset,
    String? photoReference,
    List<String>? photoReferences,
    List<String>? photoAttributions,
    String? placeId,
    String? originalName,
    List<OpeningPeriod>? googleOpeningHours,
    Object? userClosingMinuteOverride = _unset,
    DateTime? hoursLastRefreshedAt,
    Object? scheduledEndDate = _unset,
    bool? isAccommodation,
    // Sentinel-nullable: `copyWith(tag: null)` really CLEARS the tag.
    Object? tag = _unset,
    List<String>? placeTypes,
    bool? handedOver,
    String? floor,
    // Sentinel-nullable: `copyWith(doneAt: null)` really clears the time.
    Object? doneAt = _unset,
  }) {
    return SavedLocation(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      name: name ?? this.name,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      createdAt: createdAt ?? this.createdAt,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      isSynced: isSynced ?? this.isSynced,
      source: source ?? this.source,
      fingerprint: fingerprint ?? this.fingerprint,
      isSkipped: isSkipped ?? this.isSkipped,
      isDone: isDone ?? this.isDone,
      stayDuration: stayDuration ?? this.stayDuration,
      scheduledDate: identical(scheduledDate, _unset)
          ? this.scheduledDate
          : scheduledDate as DateTime?,
      tripId: identical(tripId, _unset) ? this.tripId : tripId as String?,
      photoReference: photoReference ?? this.photoReference,
      photoReferences: photoReferences ?? this.photoReferences,
      photoAttributions: photoAttributions ?? this.photoAttributions,
      placeId: placeId ?? this.placeId,
      originalName: originalName ?? this.originalName,
      googleOpeningHours: googleOpeningHours ?? this.googleOpeningHours,
      userClosingMinuteOverride: identical(userClosingMinuteOverride, _unset)
          ? this.userClosingMinuteOverride
          : userClosingMinuteOverride as int?,
      hoursLastRefreshedAt: hoursLastRefreshedAt ?? this.hoursLastRefreshedAt,
      scheduledEndDate: identical(scheduledEndDate, _unset)
          ? this.scheduledEndDate
          : scheduledEndDate as DateTime?,
      isAccommodation: isAccommodation ?? this.isAccommodation,
      tag: identical(tag, _unset) ? this.tag : tag as String?,
      placeTypes: placeTypes ?? this.placeTypes,
      handedOver: handedOver ?? this.handedOver,
      floor: floor ?? this.floor,
      doneAt: identical(doneAt, _unset) ? this.doneAt : doneAt as DateTime?,
    );
  }

  factory SavedLocation.fromJson(Map<String, dynamic> json) {
    final refs = json['photo_references'];
    return SavedLocation(
      id: json['id'],
      userId: json['user_id'] ?? '',
      name: json['name'],
      lat: (json['lat'] as num).toDouble(),
      lng: (json['lng'] as num).toDouble(),
      createdAt: DateTime.parse(json['created_at']),
      lastSyncedAt: json['last_synced_at'] != null
          ? DateTime.parse(json['last_synced_at'])
          : null,
      // A row read from the server IS synced, by definition — this factory
      // is only ever fed Supabase JSON (fetch, realtime payload, login
      // merge). The `is_synced` COLUMN is a device-local dirty flag that
      // toJson unfortunately ships along, so it's almost always `false` on
      // the server (writes push the pre-sync snapshot). Trusting it made
      // every fetched row arrive "dirty", which then (a) made
      // fetchRemoteLocations skip it as a "pending local edit" — so remote
      // changes never landed — and (b) made syncUnsyncedLocations re-upload
      // the stale local copy, stomping a collaborator's edits back to their
      // old values. Ignore the column; it stays only for schema compat.
      isSynced: true,
      source: json['source'] ?? 'synced',
      fingerprint: json['fingerprint'] ?? '',
      isSkipped: json['is_skipped'] ?? false,
      isDone: json['is_done'] ?? false,
      stayDuration: json['stay_duration'] ?? 0,
      scheduledDate: json['scheduled_date'] != null
          ? DateTime.parse(json['scheduled_date'])
          : null,
      tripId: json['trip_id'],
      photoReference: json['photo_reference'],
      photoReferences: refs is List ? List<String>.from(refs) : null,
      photoAttributions: json['photo_attributions'] != null
          ? List<String>.from(json['photo_attributions'])
          : null,
      placeId: json['place_id'] as String?,
      originalName: json['original_name'] as String?,
      googleOpeningHours: (json['google_opening_hours'] as List?)
          ?.map((e) => OpeningPeriod.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      userClosingMinuteOverride: json['user_closing_minute_override'] as int?,
      hoursLastRefreshedAt: json['hours_last_refreshed_at'] != null
          ? DateTime.parse(json['hours_last_refreshed_at'])
          : null,
      scheduledEndDate: json['scheduled_end_date'] != null
          ? DateTime.parse(json['scheduled_end_date'])
          : null,
      isAccommodation: json['is_accommodation'] ?? false,
      tag: json['tag'] as String?,
      handedOver: json['handed_over_from'] != null,
      placeTypes:
          (json['place_types'] as List?)?.map((e) => e.toString()).toList(),
      floor: json['floor'] as String?,
      doneAt: json['done_at'] != null
          ? DateTime.parse(json['done_at'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'trip_id': tripId,
      'name': name,
      'lat': lat,
      'lng': lng,
      'created_at': createdAt.toIso8601String(),
      'last_synced_at': lastSyncedAt?.toIso8601String(),
      'is_synced': isSynced,
      'source': source,
      'fingerprint': fingerprint,
      'is_skipped': isSkipped,
      'is_done': isDone,
      'stay_duration': stayDuration,
      // Calendar day, never a timestamp: a raw now() slipping in here once
      // stranded rows under phantom dates (Hong Kong trip, Jul 2026).
      'scheduled_date': scheduledDate == null
          ? null
          : placeCalendarDay(scheduledDate!).toIso8601String(),
      'photo_reference': photoReference,
      'photo_references': photoReferences,
      'photo_attributions': photoAttributions,
      'place_id': placeId,
      'original_name': originalName,
      'google_opening_hours':
          googleOpeningHours?.map((p) => p.toJson()).toList(),
      'user_closing_minute_override': userClosingMinuteOverride,
      'hours_last_refreshed_at': hoursLastRefreshedAt?.toIso8601String(),
      'scheduled_end_date': scheduledEndDate == null
          ? null
          : placeCalendarDay(scheduledEndDate!).toIso8601String(),
      'is_accommodation': isAccommodation,
      'tag': tag,
      'place_types': placeTypes,
      'floor': floor,
      // Only when known: the upload is an upsert of the whole row, and a
      // device that never saw the time (a stop ticked before 9k, or on
      // another phone and not echoed yet) must not erase the server's.
      // Un-marking needs no null either: the trigger clears done_at
      // whenever is_done is false.
      if (doneAt != null) 'done_at': doneAt!.toUtc().toIso8601String(),
    };
  }

  /// Identity of what the USER sees. Excludes device-local sync metadata
  /// (`isSynced`, `lastSyncedAt`) and normalizes timestamps to UTC instants
  /// and calendar dates to y-m-d, so a server echo of this device's own
  /// write (UTC `created_at`, older `last_synced_at`) compares EQUAL to the
  /// local row. `toJson()` equality could never do that — every echo looked
  /// like a change, and each needless Hive rewrite re-emitted the full list
  /// to every watcher in the app (home cards, map pipeline, trip details).
  /// Used by the realtime handler, the remote fetch, and the watch stream.
  String contentSignature() {
    String day(DateTime? d) => d == null ? '' : '${d.year}-${d.month}-${d.day}';
    return [
      id,
      userId,
      tripId ?? '',
      name,
      lat,
      lng,
      createdAt.toUtc().millisecondsSinceEpoch,
      source,
      fingerprint,
      isSkipped,
      isDone,
      stayDuration,
      day(scheduledDate),
      day(scheduledEndDate),
      photoReference ?? '',
      photoReferences?.join('|') ?? '',
      photoAttributions?.join('|') ?? '',
      placeId ?? '',
      originalName ?? '',
      googleOpeningHours?.map((p) => p.toJson().toString()).join('|') ?? '',
      userClosingMinuteOverride ?? '',
      hoursLastRefreshedAt?.toUtc().millisecondsSinceEpoch ?? '',
      isAccommodation,
      tag ?? '',
      placeTypes?.join('|') ?? '',
      floor ?? '',
      doneAt?.toUtc().millisecondsSinceEpoch ?? '',
    ].join('');
  }

  /// True when [day] falls within this location's active range, inclusive
  /// on both ends. For single-day rows (no [scheduledEndDate]) returns true
  /// only on the matching day. A row with no [scheduledDate] is UNSCHEDULED
  /// — it lives in the trip's Unscheduled bucket and is active on NO day.
  /// (The old createdAt fallback made undated rows phantom-occupy their
  /// creation day; a one-time client migration stamped those rows so this
  /// flip changes nothing visible for existing data.)
  bool isActiveOnDate(DateTime day) {
    final startRaw = scheduledDate;
    if (startRaw == null) return false;
    final start = DateTime(startRaw.year, startRaw.month, startRaw.day);
    final endRaw = scheduledEndDate ?? startRaw;
    final end = DateTime(endRaw.year, endRaw.month, endRaw.day);
    final target = DateTime(day.year, day.month, day.day);
    return !target.isBefore(start) && !target.isAfter(end);
  }

  /// True iff the location explicitly spans more than one day.
  bool get isMultiDay {
    if (scheduledEndDate == null || scheduledDate == null) return false;
    final s =
        DateTime(scheduledDate!.year, scheduledDate!.month, scheduledDate!.day);
    final e = DateTime(
        scheduledEndDate!.year, scheduledEndDate!.month, scheduledEndDate!.day);
    return e.isAfter(s);
  }
}

/// The calendar day a place's [SavedLocation.scheduledDate] or
/// [SavedLocation.scheduledEndDate] means, as local midnight.
///
/// These fields are days, not moments, but Hive used to keep them as a
/// moment: local midnight on the phone that wrote them. After the phone's
/// timezone moves west, that moment reads back as the evening before
/// (midnight in Hong Kong is 23:00 in Phnom Penh), and the place slides a
/// day earlier: an undated trip showed "Day 0". So:
///   - a UTC value is a stored calendar day (what [SavedLocationHiveAdapter]
///     writes now): its own year, month and day;
///   - a local value sitting exactly on a quarter hour but not at midnight is
///     a midnight from another timezone (or a day stepped across a summer
///     time change): rounded to the nearest midnight, so 23:00 is the next
///     day and 05:00 the same day. Shifts of more than 12 hours can't be told
///     apart from the day before; only rows written before this fix can
///     carry one, and the one-time rewrite runs before most phones move;
///   - anything else carries a real clock time (a raw now()): its own day.
DateTime placeCalendarDay(DateTime d) {
  if (d.isUtc) return DateTime(d.year, d.month, d.day);
  final onQuarterHour = d.second == 0 &&
      d.millisecond == 0 &&
      d.microsecond == 0 &&
      d.minute % 15 == 0;
  if (onQuarterHour && d.hour >= 12) {
    return DateTime(d.year, d.month, d.day + 1);
  }
  return DateTime(d.year, d.month, d.day);
}

DateTime? _storedDay(DateTime? d) {
  if (d == null) return null;
  final day = placeCalendarDay(d);
  return DateTime.utc(day.year, day.month, day.day);
}

DateTime? _readDay(DateTime? d) => d == null ? null : placeCalendarDay(d);

/// The Hive adapter the app registers for [SavedLocation]. It keeps the two
/// day fields as UTC calendar days, which no timezone change can move, and
/// hands them to the app as local midnight (see [placeCalendarDay]). Every
/// other field is stored exactly as the generated adapter stores it; the
/// subclass survives `build_runner` regenerating that adapter.
class SavedLocationHiveAdapter extends SavedLocationAdapter {
  @override
  SavedLocation read(BinaryReader reader) {
    final row = super.read(reader);
    if (row.scheduledDate == null && row.scheduledEndDate == null) return row;
    return row.copyWith(
      scheduledDate: _readDay(row.scheduledDate),
      scheduledEndDate: _readDay(row.scheduledEndDate),
    );
  }

  @override
  void write(BinaryWriter writer, SavedLocation obj) {
    if (obj.scheduledDate == null && obj.scheduledEndDate == null) {
      super.write(writer, obj);
      return;
    }
    super.write(
      writer,
      obj.copyWith(
        scheduledDate: _storedDay(obj.scheduledDate),
        scheduledEndDate: _storedDay(obj.scheduledEndDate),
      ),
    );
  }
}
