import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/services/timing_simulation.dart';

LocationModel _stop(String id) => LocationModel(
      id: id,
      name: id,
      address: '',
      coordinates: const LatLng(38.71, -9.14),
      addedAt: DateTime(2026),
      stayDuration: const Duration(minutes: 30),
    );

Map<String, dynamic> _leg(String? from, String to, int minutes) => {
      'fromId': from,
      'toId': to,
      'duration': Duration(minutes: minutes),
    };

void main() {
  final start = DateTime(2027, 4, 15, 9);
  final stops = [_stop('a'), _stop('b'), _stop('c')];

  test('a day that starts at its first stop: one leg between each two', () {
    final r = simulateTrip(
      startWallTime: start,
      orderedStops: stops,
      legDetails: [_leg('a', 'b', 10), _leg('b', 'c', 20)],
      checkHours: false,
    );
    expect([
      for (final s in r.stops) s.arrival
    ], [
      DateTime(2027, 4, 15, 9),
      DateTime(2027, 4, 15, 9, 40),
      DateTime(2027, 4, 15, 10, 30),
    ]);
  });

  test('a day that starts from the phone reaches its first stop after a leg',
      () {
    // Before, stop a was reached at 9:00 and every later stop one leg
    // early (b after the leg INTO a): times and closing warnings were off.
    final r = simulateTrip(
      startWallTime: start,
      orderedStops: stops,
      legDetails: [
        _leg('current_location', 'a', 15),
        _leg('a', 'b', 10),
        _leg('b', 'c', 20),
      ],
      checkHours: false,
    );
    expect([
      for (final s in r.stops) s.arrival
    ], [
      DateTime(2027, 4, 15, 9, 15),
      DateTime(2027, 4, 15, 9, 55),
      DateTime(2027, 4, 15, 10, 45),
    ]);
    expect(r.stops.last.departure, DateTime(2027, 4, 15, 11, 15));
  });

  test('a loop home: the last leg back is not taken as the way in', () {
    final r = simulateTrip(
      startWallTime: start,
      orderedStops: stops,
      legDetails: [_leg('a', 'b', 10), _leg('b', 'c', 20), _leg('c', 'a', 5)],
      checkHours: false,
    );
    expect(r.stops.first.arrival, start);
    expect(r.stops.last.arrival, DateTime(2027, 4, 15, 10, 30));
  });
}
