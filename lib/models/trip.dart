import '../utils/trip_dates.dart';

class Trip {
  final String id;
  final String userId;
  final String name;
  final String? description;
  final String status; // 'planning', 'active', 'completed', 'archived'
  final bool isActive;
  final DateTime? startDate;
  final DateTime? endDate;
  final double totalDistance;
  final int totalDurationMinutes;
  final String? countryCode; // ISO 3166-1 alpha-2, e.g. 'JP', 'KH'

  /// More countries the trip goes to, added when a place in another
  /// country was added anyway (flow plan 4.3). [countryCode] stays the
  /// trip's main country (its flag, the country searches lean to).
  final List<String> extraCountryCodes;

  /// Public sharing: anyone with [shareCode] can COPY (not join) this trip
  /// while [isPublic] is true. The code survives unpublish (re-publishing
  /// restores the same code); toggling private makes it inert server-side.
  final bool isPublic;
  final String? shareCode; // bare 6-char; displayed as TRIP-XXXXXX

  /// Unique people who copied this trip (one credit per person per trip,
  /// maintained server-side). The owner's endorsement number.
  final int copyCount;

  /// Owner setting: while the trip is ongoing, stops left active (not done,
  /// not skipped) on a day that has passed are moved to today by the
  /// owner's app. See TripRolloverService. Off by default.
  final bool autoRollUnvisited;

  /// True while the trip has no real dates yet. Its days are "Day 1, Day 2,
  /// …": [startDate] sits on [tripDatesTbdAnchor] (2100-01-01), [endDate]
  /// on anchor + days - 1, and every stop's scheduled day on anchor + N - 1,
  /// so all the date-keyed machinery works unchanged. Surfaces print day
  /// numbers instead of dates and hide weekday-dependent hints. Setting the
  /// real start date shifts the whole plan (set_trip_dates on the server)
  /// and clears this.
  final bool datesTbd;

  /// The undated test every surface uses: the flag, OR a start on the
  /// reserved anchor year — so a trip saved while the server lacked the
  /// `dates_tbd` column still reads "Day 1, Day 2…" instead of 2100.
  bool get isUndated =>
      datesTbd || (startDate != null && isOnTbdAnchor(startDate!));

  /// When the traveller arrives on the trip's FIRST day, in minutes after
  /// midnight (0–1439); null = not set, the first day is a full day. A time
  /// of day only — it belongs to Day 1 wherever the dates move, and works
  /// the same on a trip with no dates yet. Auto-plan starts the first day
  /// after it (see day_distribution/day_window.dart).
  final int? arrivalMinute;

  /// When the traveller leaves on the trip's LAST day, same unit; null =
  /// not set, the last day is a full day. Auto-plan ends the last day well
  /// before it.
  final int? departureMinute;

  final DateTime createdAt;
  final DateTime updatedAt;

  /// Every country the trip goes to, upper-case: the main one first. Empty
  /// for a trip without a country (any place fits it).
  List<String> get countryCodes => {
        if (countryCode != null) countryCode!.toUpperCase(),
        for (final c in extraCountryCodes) c.toUpperCase(),
      }.toList();

  Trip({
    required this.id,
    required this.userId,
    required this.name,
    this.description,
    this.status = 'planning',
    this.isActive = false,
    this.startDate,
    this.endDate,
    this.totalDistance = 0,
    this.totalDurationMinutes = 0,
    this.countryCode,
    this.extraCountryCodes = const [],
    this.isPublic = false,
    this.shareCode,
    this.copyCount = 0,
    this.autoRollUnvisited = false,
    this.datesTbd = false,
    this.arrivalMinute,
    this.departureMinute,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Trip.fromJson(Map<String, dynamic> json) {
    return Trip(
      id: json['id'] as String,
      userId: json['user_id'] as String,
      name: json['name'] as String,
      description: json['description'] as String?,
      status: json['status'] as String? ?? 'planning',
      isActive: json['is_active'] as bool? ?? false,
      startDate: json['start_date'] != null
          ? DateTime.parse(json['start_date'] as String)
          : null,
      endDate: json['end_date'] != null
          ? DateTime.parse(json['end_date'] as String)
          : null,
      totalDistance: (json['total_distance'] as num?)?.toDouble() ?? 0,
      totalDurationMinutes: json['total_duration_minutes'] as int? ?? 0,
      countryCode: (json['country_code'] as String?)?.toUpperCase(),
      extraCountryCodes: [
        if (json['extra_country_codes'] case final List codes)
          for (final c in codes)
            if (c is String && c.isNotEmpty) c.toUpperCase(),
      ],
      isPublic: json['is_public'] as bool? ?? false,
      shareCode: json['share_code'] as String?,
      copyCount: json['copy_count'] as int? ?? 0,
      autoRollUnvisited: json['auto_roll_unvisited'] as bool? ?? false,
      datesTbd: json['dates_tbd'] as bool? ?? false,
      arrivalMinute: _minuteOfDay(json['arrival_minute']),
      departureMinute: _minuteOfDay(json['departure_minute']),
      createdAt: DateTime.parse(json['created_at'] as String),
      updatedAt: DateTime.parse(json['updated_at'] as String),
    );
  }

  /// A stored time of day, or null for anything that is not one (missing,
  /// out of range) — a bad value must read as "not set", never crash a
  /// trip list.
  static int? _minuteOfDay(Object? raw) {
    if (raw is! num) return null;
    final m = raw.toInt();
    return m >= 0 && m < 1440 ? m : null;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'name': name,
      'description': description,
      'status': status,
      'is_active': isActive,
      'start_date': startDate?.toIso8601String(),
      'end_date': endDate?.toIso8601String(),
      'total_distance': totalDistance,
      'total_duration_minutes': totalDurationMinutes,
      'country_code': countryCode,
      'extra_country_codes': extraCountryCodes,
      'is_public': isPublic,
      'share_code': shareCode,
      'copy_count': copyCount,
      'auto_roll_unvisited': autoRollUnvisited,
      'dates_tbd': datesTbd,
      'arrival_minute': arrivalMinute,
      'departure_minute': departureMinute,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  /// Factory constructor for creating a new trip
  factory Trip.create({
    required String userId,
    required String name,
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    String? countryCode,
    bool datesTbd = false,
  }) {
    final now = DateTime.now();
    return Trip(
      id: '', // Will be generated by server
      userId: userId,
      name: name,
      description: description,
      status: 'planning',
      isActive: false,
      startDate: startDate,
      endDate: endDate,
      totalDistance: 0,
      totalDurationMinutes: 0,
      countryCode: countryCode,
      datesTbd: datesTbd,
      createdAt: now,
      updatedAt: now,
    );
  }

  // Tells "left out" from "passed null" for the fields a copy can CLEAR.
  static const _unset = Object();

  /// Create a copy with modified fields. [arrivalMinute] and
  /// [departureMinute] can be cleared: passing null removes the time,
  /// leaving the argument out keeps it.
  Trip copyWith({
    String? id,
    String? userId,
    String? name,
    String? description,
    String? status,
    bool? isActive,
    DateTime? startDate,
    DateTime? endDate,
    double? totalDistance,
    int? totalDurationMinutes,
    String? countryCode,
    List<String>? extraCountryCodes,
    bool? isPublic,
    String? shareCode,
    int? copyCount,
    bool? autoRollUnvisited,
    bool? datesTbd,
    Object? arrivalMinute = _unset,
    Object? departureMinute = _unset,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Trip(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      name: name ?? this.name,
      description: description ?? this.description,
      status: status ?? this.status,
      isActive: isActive ?? this.isActive,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      totalDistance: totalDistance ?? this.totalDistance,
      totalDurationMinutes: totalDurationMinutes ?? this.totalDurationMinutes,
      countryCode: countryCode ?? this.countryCode,
      extraCountryCodes: extraCountryCodes ?? this.extraCountryCodes,
      isPublic: isPublic ?? this.isPublic,
      shareCode: shareCode ?? this.shareCode,
      copyCount: copyCount ?? this.copyCount,
      autoRollUnvisited: autoRollUnvisited ?? this.autoRollUnvisited,
      datesTbd: datesTbd ?? this.datesTbd,
      arrivalMinute: identical(arrivalMinute, _unset)
          ? this.arrivalMinute
          : arrivalMinute as int?,
      departureMinute: identical(departureMinute, _unset)
          ? this.departureMinute
          : departureMinute as int?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
