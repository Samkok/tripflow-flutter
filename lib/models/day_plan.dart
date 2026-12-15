/// One trip day's saved, shared order (flow plan, build step 2).
///
/// Mirrors a row of the `trip_day_plans` table (migration
/// 20261215090000). Guests keep the same data on the phone. Only our own
/// data lives here: the visit order and the choices it was made with.
/// Google's route lines and travel times are never stored; each phone
/// fetches them when it shows the day.
class DayPlan {
  final String tripId;

  /// Calendar day, local midnight.
  final DateTime day;

  /// Location ids in visit order. Places of the day that are missing here
  /// (added since) join at the end; ids that left the day are ignored.
  final List<String> stopOrder;

  /// True once the day is a route: numbers, the line and travel times.
  final bool routed;

  /// Where the day starts / ends: a location id, 'current_location', or
  /// null (let Optimize decide).
  final String? startRef;
  final String? endRef;

  /// Start time in minutes since midnight; null = the app's default.
  final int? startMinute;

  /// 'auto' | 'walk' | 'drive'; null = auto.
  final String? travelStyle;
  final int? maxWalkM;

  /// Travel mode per leg, keyed "<from id>><to id>".
  final Map<String, String> legModes;

  /// Held stops (build step 4), keyed by location id.
  final Map<String, dynamic> holds;

  /// The order and route state before the last change, for Undo.
  final List<String>? previousOrder;
  final bool? previousRouted;

  /// Who changed the order last; stamped by the server.
  final String? updatedBy;
  final DateTime? updatedAt;

  const DayPlan({
    required this.tripId,
    required this.day,
    this.stopOrder = const [],
    this.routed = false,
    this.startRef,
    this.endRef,
    this.startMinute,
    this.travelStyle,
    this.maxWalkM,
    this.legModes = const {},
    this.holds = const {},
    this.previousOrder,
    this.previousRouted,
    this.updatedBy,
    this.updatedAt,
  });

  String get key => dayPlanKey(day);

  DayPlan copyWith({
    List<String>? stopOrder,
    bool? routed,
    Object? startRef = _keep,
    Object? endRef = _keep,
    Object? startMinute = _keep,
    Object? travelStyle = _keep,
    Object? maxWalkM = _keep,
    Map<String, String>? legModes,
    Map<String, dynamic>? holds,
    Object? previousOrder = _keep,
    Object? previousRouted = _keep,
    DateTime? day,
  }) =>
      DayPlan(
        tripId: tripId,
        day: day ?? this.day,
        stopOrder: stopOrder ?? this.stopOrder,
        routed: routed ?? this.routed,
        startRef: startRef == _keep ? this.startRef : startRef as String?,
        endRef: endRef == _keep ? this.endRef : endRef as String?,
        startMinute:
            startMinute == _keep ? this.startMinute : startMinute as int?,
        travelStyle:
            travelStyle == _keep ? this.travelStyle : travelStyle as String?,
        maxWalkM: maxWalkM == _keep ? this.maxWalkM : maxWalkM as int?,
        legModes: legModes ?? this.legModes,
        holds: holds ?? this.holds,
        previousOrder: previousOrder == _keep
            ? this.previousOrder
            : previousOrder as List<String>?,
        previousRouted: previousRouted == _keep
            ? this.previousRouted
            : previousRouted as bool?,
        updatedBy: updatedBy,
        updatedAt: updatedAt,
      );

  /// A new order for the day. The order it replaces is kept for Undo.
  DayPlan withOrder(List<String> order, {required bool routed}) => copyWith(
        stopOrder: order,
        routed: routed,
        previousOrder: stopOrder,
        previousRouted: this.routed,
      );

  /// The row as the server stores it. updated_by and updated_at are the
  /// server's to set.
  Map<String, dynamic> toRow() => {
        'trip_id': tripId,
        'day': dayPlanKey(day),
        'stop_order': stopOrder,
        'routed': routed,
        'start_ref': startRef,
        'end_ref': endRef,
        'start_minute': startMinute,
        'travel_style': travelStyle,
        'max_walk_m': maxWalkM,
        'leg_modes': legModes,
        'holds': holds,
        'previous_order': previousOrder,
        'previous_routed': previousRouted,
      };

  /// The phone's copy: the row plus who changed it last.
  Map<String, dynamic> toJson() => {
        ...toRow(),
        'updated_by': updatedBy,
        'updated_at': updatedAt?.toUtc().toIso8601String(),
      };

  factory DayPlan.fromJson(Map<String, dynamic> json) {
    List<String>? ids(Object? v) =>
        v is List ? [for (final e in v) e.toString()] : null;
    Map<String, dynamic> map(Object? v) =>
        v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
    final day = parseDayPlanKey(json['day'].toString());
    return DayPlan(
      tripId: json['trip_id'] as String,
      day: day,
      stopOrder: ids(json['stop_order']) ?? const [],
      routed: json['routed'] == true,
      startRef: json['start_ref'] as String?,
      endRef: json['end_ref'] as String?,
      startMinute: (json['start_minute'] as num?)?.toInt(),
      travelStyle: json['travel_style'] as String?,
      maxWalkM: (json['max_walk_m'] as num?)?.toInt(),
      legModes: {
        for (final e in map(json['leg_modes']).entries)
          e.key: e.value.toString(),
      },
      holds: map(json['holds']),
      previousOrder: ids(json['previous_order']),
      previousRouted: json['previous_routed'] as bool?,
      updatedBy: json['updated_by'] as String?,
      updatedAt: json['updated_at'] == null
          ? null
          : DateTime.tryParse(json['updated_at'].toString()),
    );
  }

  /// Same order and choices: what decides whether the day's route has to
  /// be drawn again. Who changed it, when, and Undo do not count.
  String get contentKey => [
        stopOrder.join(','),
        routed,
        startRef ?? '',
        endRef ?? '',
        startMinute ?? '',
        travelStyle ?? '',
        maxWalkM ?? '',
        (legModes.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
            .map((e) => '${e.key}=${e.value}')
            .join(','),
      ].join('|');
}

const Object _keep = Object();

/// 'YYYY-MM-DD' of a calendar day.
String dayPlanKey(DateTime day) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${day.year.toString().padLeft(4, '0')}-${two(day.month)}-'
      '${two(day.day)}';
}

/// Local midnight of a 'YYYY-MM-DD' key (a full timestamp is cut to its
/// date).
DateTime parseDayPlanKey(String key) {
  final parts = key.split('T').first.split('-');
  return DateTime(
      int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
}

/// A day's places in their saved order. Places the plan does not list yet
/// (added since) follow in the order they were added, oldest first; ids
/// the plan lists that are no longer on the day are ignored. Without a
/// plan this is simply the added order, oldest first.
List<T> orderByPlan<T>(
  List<T> items, {
  required String Function(T) id,
  required DateTime Function(T) addedAt,
  DayPlan? plan,
}) {
  final added = List<T>.from(items)
    ..sort((a, b) => addedAt(a).compareTo(addedAt(b)));
  final order = plan?.stopOrder ?? const <String>[];
  if (order.isEmpty) return added;
  final position = <String, int>{
    for (var i = 0; i < order.length; i++) order[i]: i,
  };
  final listed = added.where((t) => position.containsKey(id(t))).toList()
    ..sort((a, b) => position[id(a)]!.compareTo(position[id(b)]!));
  return [
    ...listed,
    ...added.where((t) => !position.containsKey(id(t))),
  ];
}
