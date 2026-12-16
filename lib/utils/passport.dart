import 'dart:math' as math;

import '../models/saved_location.dart';
import '../models/trip.dart';

/// The traveller's record (flow plan, section 5 "Progress and reward"):
/// places visited, cities, countries, time saved, and at most six
/// milestones. Built from what the account already holds (trips and their
/// places, own and shared), so it moves with the account; guests build it
/// from the phone and keep it when they sign up. Time saved comes from this
/// phone's ledger: Google's route times stay off our server.
///
/// Rewards for real things only (rule 5): nothing here is earned by opening
/// the app.
class Passport {
  /// Places visited: ticked done, or on a day of a trip that has ended and
  /// not marked "Not visited".
  final int places;

  /// Groups of visited places, each within [cityRadiusKm] of its first place.
  /// An estimate: places carry no city name.
  final int cities;

  /// Countries of the trips with a visited place.
  final int countries;

  /// Lifetime time saved by Optimize on this phone.
  final Duration saved;

  /// Trips that have ended with at least one visited place.
  final int finishedTrips;

  /// The year of the first trip, for "since 2025".
  final int? sinceYear;

  final bool hasRoute;
  final bool hasBuddy;

  const Passport({
    required this.places,
    required this.cities,
    required this.countries,
    required this.saved,
    required this.finishedTrips,
    required this.sinceYear,
    required this.hasRoute,
    required this.hasBuddy,
  });

  static const empty = Passport(
    places: 0,
    cities: 0,
    countries: 0,
    saved: Duration.zero,
    finishedTrips: 0,
    sinceYear: null,
    hasRoute: false,
    hasBuddy: false,
  );

  static const cityRadiusKm = 25.0;

  /// The six milestones, in the order the passport shows them.
  List<PassportMilestone> get milestones => [
        PassportMilestone('First route', hasRoute),
        PassportMilestone('First buddy', hasBuddy),
        PassportMilestone('10 places', places >= 10),
        PassportMilestone('3 countries', countries >= 3),
        PassportMilestone('50 places', places >= 50),
        PassportMilestone('10 trips', finishedTrips >= 10),
      ];

  int get earned => milestones.where((m) => m.earned).length;

  /// "14 h", "2 h 10", "40 min", "0 min".
  static String savedLabel(Duration d) {
    final minutes = d.inMinutes;
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h >= 10 || m == 0) return '$h h';
    return '$h h ${m.toString().padLeft(2, '0')}';
  }

  /// "3 countries and 9 cities" for the recap's last line.
  String get countriesAndCities {
    String n(int v, String one, String many) => v == 1 ? '1 $one' : '$v $many';
    return '${n(countries, 'country', 'countries')} and '
        '${n(cities, 'city', 'cities')}';
  }
}

class PassportMilestone {
  final String label;
  final bool earned;
  const PassportMilestone(this.label, this.earned);
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// True when [trip] ended before [now]'s day. Undated trips never end.
bool tripHasEnded(Trip trip, DateTime now) {
  final end = trip.endDate;
  if (end == null || trip.datesTbd) return false;
  return _day(end).isBefore(_day(now));
}

/// Whether [place] counts as visited on [trip] (null: a place without a
/// trip, never counted).
bool placeWasVisited(SavedLocation place, Trip? trip, DateTime now) {
  if (trip == null) return false;
  if (place.isDone) return true;
  if (place.isSkipped || place.scheduledDate == null) return false;
  return tripHasEnded(trip, now);
}

/// Builds the passport from [trips] (own and shared) and every saved place
/// the phone knows; places of other trips are ignored.
Passport buildPassport({
  required List<Trip> trips,
  required List<SavedLocation> places,
  required Duration saved,
  required bool hasRoute,
  required bool hasBuddy,
  required DateTime now,
}) {
  final byId = {for (final t in trips) t.id: t};
  final visited = <SavedLocation>[];
  final tripsVisited = <String>{};
  for (final p in places) {
    final trip = p.tripId == null ? null : byId[p.tripId];
    if (!placeWasVisited(p, trip, now)) continue;
    visited.add(p);
    tripsVisited.add(trip!.id);
  }

  final countries = <String>{};
  var finished = 0;
  for (final id in tripsVisited) {
    final t = byId[id]!;
    if (t.countryCode != null && t.countryCode!.isNotEmpty) {
      countries.add(t.countryCode!);
    }
    countries.addAll(t.extraCountryCodes);
    if (tripHasEnded(t, now)) finished++;
  }

  int? since;
  for (final t in trips) {
    final y = t.createdAt.year;
    if (since == null || y < since) since = y;
  }

  return Passport(
    places: visited.length,
    cities: countCities(visited),
    countries: countries.length,
    saved: saved,
    finishedTrips: finished,
    sinceYear: since,
    hasRoute: hasRoute,
    hasBuddy: hasBuddy,
  );
}

/// Groups places into cities: each place joins the first group whose first
/// place is within [Passport.cityRadiusKm], else starts one. Oldest places
/// first, so the count stays the same from one look to the next.
int countCities(List<SavedLocation> places) {
  final sorted = [...places]..sort((a, b) {
      final c = a.createdAt.compareTo(b.createdAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  final centres = <({double lat, double lng})>[];
  for (final p in sorted) {
    final near = centres
        .any((c) => _km(c.lat, c.lng, p.lat, p.lng) <= Passport.cityRadiusKm);
    if (!near) centres.add((lat: p.lat, lng: p.lng));
  }
  return centres.length;
}

double _km(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}
