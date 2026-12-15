import 'trip_progress.dart';

/// The words of the trip page (Lines board App-03) and of a day's own page
/// (App-06 / App-09): what a day holds, in one line.

String _plural(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

/// A day's row on the trip page: "4 stops · in order · ends 18:10",
/// "5 places · not in order yet", "No places yet".
///
/// [places] counts every place on the day, done ones included. [routed]:
/// the day's route was drawn with every place it has now. [routeLine] is
/// the map's line for the route ("1h 1m travel · ends 4:30 PM") when this
/// phone knows it; only its end time is kept here.
String dayRowLine({
  required int places,
  required int done,
  required bool routed,
  String? routeLine,
  required bool isPast,
}) {
  if (places == 0) return isPast ? 'Nothing was planned' : 'No places yet';
  final open = places - done;
  return [
    routed ? _plural(places, 'stop') : _plural(places, 'place'),
    if (routed) 'in order' else if (open >= 2 && !isPast) 'not in order yet',
    if (routed && routeLine != null)
      ...routeLine.split(' · ').where((part) => part.startsWith('ends ')),
    if (done > 0) done == places ? 'all done' : '$done done',
  ].join(' · ');
}

/// The line under a day's title on its own page: "5 stops · 1h 1m travel ·
/// ends 7:30 PM" once it is a route, "5 places · in the order you added
/// them" before ([ownOrder]: someone dragged the stops into an order).
String dayPageLine({
  required int places,
  required int done,
  required bool routed,
  String? routeLine,
  required bool ownOrder,
  required bool isPast,
}) {
  if (places == 0) return isPast ? 'Nothing was planned' : 'No places yet';
  return [
    routed ? _plural(places, 'stop') : _plural(places, 'place'),
    if (routed && routeLine != null)
      routeLine
    else if (!routed && places - done >= 2)
      ownOrder ? 'in the order you set' : 'in the order you added them',
    if (done > 0) done == places ? 'all done' : '$done done',
  ].join(' · ');
}

/// The chip beside the trip's dates: "2 OF 4 DAYS IN ORDER". Null when no
/// day ahead has places, and on a finished trip.
String? daysInOrderLabel(TripProgress p) {
  if (p.ended || p.days.isEmpty) return null;
  final n = p.days.length;
  return '${p.daysInOrder.length} OF $n DAY${n == 1 ? '' : 'S'} IN ORDER';
}

/// The title of a day's own page: "DAY 3 · TUE 16 APR", or "DAY 3" while
/// the trip has no dates. [date] is the formatted date, null when undated.
String dayPageTitle(int number, String? date) =>
    date == null ? 'DAY $number' : 'DAY $number · ${date.toUpperCase()}';
