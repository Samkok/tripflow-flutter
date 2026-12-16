/// What Optimize found for a day, set against the order the day already had
/// (flow plan, step 3): the card that follows Optimize shows both, and
/// "Keep my order" puts the day back in [yourOrder] as a route.
///
/// Both routes start at the same place, use the same travel style and end
/// the same way (the ride back to the hotel included), so the difference
/// is the order alone.
class OptimizeResult {
  final String tripId;
  final DateTime day;

  /// Where Optimize was pressed, 'map' or 'trip': the card shows there.
  final String screen;

  /// The day's whole order as Optimize saved it. The card stays only while
  /// the day still has it.
  final List<String> savedOrder;

  /// [dayRouteKey] of the route Optimize drew: its plan and the stops it
  /// covered. The card stays only while the day's latest route on this
  /// phone is still that one, so a place ticked off, un-ticked or added
  /// since takes it away (its numbers would be out of date).
  final String routeKey;

  /// The order the day had, its start first: what "Keep my order" saves.
  final List<String> yourOrder;

  final Duration travel;
  final int distanceMeters;

  /// The same stops in [yourOrder]. Null when that route could not be
  /// worked out (offline, a timeout): the card then shows the new route
  /// alone.
  final Duration? yourTravel;
  final int? yourDistanceMeters;

  /// Optimize kept the stops in the order they already had.
  final bool sameOrder;

  /// Optimize worked around stops held in place (flow plan, step 4). When
  /// the order the day had breaks a hold, it is not set against the new
  /// route ([yourTravel] is then null): it is not the same day.
  final bool aroundHolds;

  /// The day's holds when Optimize ran ([holdsKeyOf]): holding or letting
  /// go of a stop since makes the card out of date.
  final String holdsKey;

  const OptimizeResult({
    required this.tripId,
    required this.day,
    required this.screen,
    required this.savedOrder,
    required this.routeKey,
    required this.yourOrder,
    required this.travel,
    required this.distanceMeters,
    this.yourTravel,
    this.yourDistanceMeters,
    required this.sameOrder,
    this.aroundHolds = false,
    this.holdsKey = '',
  });

  bool get hasComparison =>
      !sameOrder && yourTravel != null && yourDistanceMeters != null;

  /// Travel time the new route saves; zero when it saves none or the
  /// comparison is missing. In whole minutes, as the card shows the two
  /// travel times, so the saving is their difference to the reader.
  Duration get saved {
    final yours = yourTravel;
    if (yours == null || sameOrder) return Duration.zero;
    final minutes = yours.inMinutes - travel.inMinutes;
    return minutes > 0 ? Duration(minutes: minutes) : Duration.zero;
  }

  /// The traveller's own order is quicker than the new one, as the card
  /// shows them (the optimizer can lose to a good hand-made order).
  bool get yoursIsQuicker =>
      hasComparison && yourTravel!.inMinutes < travel.inMinutes;

  /// The card's first line.
  String get headline {
    if (sameOrder) {
      return aroundHolds
          ? 'Your order already fits your held stops'
          : 'Your order is already the best route';
    }
    if (!hasComparison) {
      return aroundHolds ? 'Planned around your held stops' : 'New route ready';
    }
    if (yoursIsQuicker) return 'Your order is quicker';
    if (saved >= const Duration(minutes: 1)) {
      return 'Saves ${_inWords(saved)} compared with your order';
    }
    return 'About the same as your order';
  }
}

/// A duration inside a sentence: "18 min", "1 h 5 min", "2 h".
String _inWords(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

/// Distance as the route card says it: "850 m", "18.6 km".
String formatRouteDistance(int meters) =>
    meters < 1000 ? '$meters m' : '${(meters / 1000).toStringAsFixed(1)} km';
