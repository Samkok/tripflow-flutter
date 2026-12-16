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
    Object? updatedBy = _keep,
    DateTime? updatedAt,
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
        updatedBy: updatedBy == _keep ? this.updatedBy : updatedBy as String?,
        updatedAt: updatedAt ?? this.updatedAt,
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

/// Places of a routed day that its saved order does not list: added to the
/// day, or moved in from another, since it was last optimized, reordered
/// or kept as it was. They wait at the end of the route, and the day's
/// "Re-optimize" chip counts them (flow plan, step 3). [activeIds] are the
/// day's places still to visit. Empty for a day that is not a route.
List<String> joinedSinceRouted(DayPlan? plan, Iterable<String> activeIds) {
  if (plan == null || !plan.routed) return const [];
  final listed = plan.stopOrder.toSet();
  return [
    for (final id in activeIds)
      if (!listed.contains(id)) id
  ];
}

/// [order] with [id] moved next to [targetId]: just after it when
/// [after], else just before. Unknown ids leave it as it is.
List<String> moveNextTo(List<String> order, String id, String targetId,
    {required bool after}) {
  if (id == targetId || !order.contains(id) || !order.contains(targetId)) {
    return List<String>.from(order);
  }
  final next = List<String>.from(order)..remove(id);
  final at = next.indexOf(targetId) + (after ? 1 : 0);
  return next..insert(at, id);
}

/// The plan after a stop was dragged inside its day (flow plan, step 3).
/// [shown] is the day's order as the person saw it and [next] the order
/// they made; [shown] is kept for Undo. A routed day stays routed: its
/// numbers and line follow the new order. The start needs no change: a day
/// that starts at one of its own stops starts at the first one still to
/// visit, so a stop dragged to the top becomes the start.
DayPlan reorderedPlan({
  DayPlan? old,
  required String tripId,
  required DateTime day,
  required List<String> shown,
  required List<String> next,
}) =>
    (old ?? DayPlan(tripId: tripId, day: day))
        .withOrder(next, routed: old?.routed ?? false)
        .copyWith(previousOrder: shown);

/// Undo: the previous order and route state come back, and the order they
/// replace becomes the one Undo restores next. Null when there is nothing
/// to undo.
DayPlan? undonePlan(DayPlan plan) {
  final previous = plan.previousOrder;
  if (previous == null) return null;
  return plan.copyWith(
    stopOrder: previous,
    routed: plan.previousRouted ?? plan.routed,
    previousOrder: plan.stopOrder,
    previousRouted: plan.routed,
  );
}

/// The numbers a routed day's stops carry on the map. [remaining] are the
/// stops still to visit, in order. A day that starts at one of them starts
/// at the first (0, drawn as the start flag), then 1, 2, …; a day that
/// starts from the person's location or from a stop already visited
/// numbers every remaining stop from 1.
Map<String, int> routeNumbers(List<String> remaining, String? startRef) {
  final fromElsewhere = startRef == 'current_location' ||
      (startRef != null && !remaining.contains(startRef));
  return {
    for (var i = 0; i < remaining.length; i++)
      remaining[i]: fromElsewhere ? i + 1 : i,
  };
}
