import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/services/timing_simulation.dart';

/// Google times a ride from its first step, the walk to the stop, and the
/// ride runs to a timetable. The day's list waits for it: Seoul,
/// 2026-12-16, the list left Bukchon at 10:26 and showed the bus at
/// 10:41, yet reached the next stop at 10:41 too.
void main() {
  final leave = DateTime(2027, 2, 15, 10, 26);
  String iso(DateTime t) => t.toUtc().toIso8601String();
  const steps = [
    {'mode': 'WALK', 'durationSeconds': 360},
    {'mode': 'TRANSIT', 'durationSeconds': 360},
    {'mode': 'WALK', 'durationSeconds': 180},
  ];

  group('transitWait', () {
    test('waits until it is time to walk to the first ride', () {
      // Bus at 10:41, six minutes' walk: set off at 10:35.
      expect(transitWait(iso(DateTime(2027, 2, 15, 10, 41)), steps, leave),
          const Duration(minutes: 9));
    });

    test('a departure whole weeks away counts as the same moment', () {
      expect(transitWait(iso(DateTime(2027, 2, 8, 10, 41)), steps, leave),
          const Duration(minutes: 9));
      expect(transitWait(iso(DateTime(2027, 2, 22, 10, 41)), steps, leave),
          const Duration(minutes: 9));
    });

    test('no wait when the walk already takes until the ride', () {
      expect(transitWait(iso(DateTime(2027, 2, 15, 10, 30)), steps, leave),
          Duration.zero);
    });

    test('no wait for a time routed for another clock', () {
      // Before leaving, or more than two hours after.
      expect(transitWait(iso(DateTime(2027, 2, 15, 10, 10)), steps, leave),
          Duration.zero);
      expect(transitWait(iso(DateTime(2027, 2, 15, 12, 41)), steps, leave),
          Duration.zero);
    });

    test('no wait without a ride, and the full gap without steps', () {
      expect(transitWait(null, steps, leave), Duration.zero);
      expect(transitWait('not a time', steps, leave), Duration.zero);
      expect(transitWait(iso(DateTime(2027, 2, 15, 10, 41)), null, leave),
          const Duration(minutes: 15));
    });
  });

  group('simulateTrip', () {
    LocationModel stop(String id) => LocationModel(
          id: id,
          name: id,
          address: '',
          coordinates: const LatLng(37.57, 126.98),
          addedAt: DateTime(2027, 1, 1),
          stayDuration: const Duration(minutes: 30),
        );
    final start = DateTime(2027, 2, 15, 10);

    test('a ride leg reaches the next stop after its bus', () {
      final r = simulateTrip(
        startWallTime: start,
        orderedStops: [stop('a'), stop('b')],
        legDetails: [
          {
            'duration': const Duration(minutes: 14),
            'mode': 'transit',
            'fromId': 'a',
            'toId': 'b',
            // Leaves a at 10:30; bus at 10:45 after six minutes' walk.
            'departureTime': iso(DateTime(2027, 2, 15, 10, 45)),
            'transitSteps': steps,
          }
        ],
        checkHours: false,
      );
      expect(r.stops[1].arrival, DateTime(2027, 2, 15, 10, 53));
    });

    test('other legs add their travel time only', () {
      final r = simulateTrip(
        startWallTime: start,
        orderedStops: [stop('a'), stop('b')],
        legDetails: [
          {
            'duration': const Duration(minutes: 14),
            'mode': 'walk',
            'fromId': 'a',
            'toId': 'b',
          }
        ],
        checkHours: false,
      );
      expect(r.stops[1].arrival, DateTime(2027, 2, 15, 10, 44));
    });

    test('a ride into the first stop waits too', () {
      final r = simulateTrip(
        startWallTime: start,
        orderedStops: [stop('a')],
        legDetails: [
          {
            'duration': const Duration(minutes: 14),
            'mode': 'transit',
            'fromId': 'current_location',
            'toId': 'a',
            'departureTime': iso(DateTime(2027, 2, 15, 10, 16)),
            'transitSteps': steps,
          }
        ],
        checkHours: false,
      );
      // Sets off at 10:10, arrives 10:24.
      expect(r.stops[0].arrival, DateTime(2027, 2, 15, 10, 24));
    });
  });
}
