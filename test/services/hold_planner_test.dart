import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/services/hold_planner.dart';

/// Stops on a line; every hop takes [_hop], every stay 30 min. The day
/// starts at 9:00, so with no bookings A is reached at 9:10 (left 9:40),
/// B at 9:50 (10:20), C at 10:30 (11:00), D at 11:10 (11:40).
const _hop = Duration(minutes: 10);
final _start = DateTime(2027, 4, 16, 9);

List<String> _place(List<({String stop, int minute})> timed,
        {int minSlot = 0, int? maxSlot}) =>
    insertTimedStops<String>(
      sequence: const ['A', 'B', 'C', 'D'],
      timed: timed,
      origin: const LatLng(0, 0),
      start: _start,
      at: (_) => const LatLng(0, 0),
      stay: (_) => const Duration(minutes: 30),
      travel: (_, __) => _hop,
      minSlot: minSlot,
      maxSlot: maxSlot,
    );

int _at(int h, [int m = 0]) => h * 60 + m;

void main() {
  group('the rough travel time', () {
    test('walking in a city, a ride beyond 2 km, driving elsewhere', () {
      expect(estimateTravel(800, city: true), const Duration(minutes: 13));
      expect(estimateTravel(5000, city: true), const Duration(minutes: 32));
      expect(estimateTravel(5000, city: false), const Duration(minutes: 17));
    });
  });

  group('a stop held at a set time', () {
    test('goes as late as it is still reached on time', () {
      // Reached at 10:30 after A and B: exactly on time.
      expect(_place([(stop: 'T', minute: _at(10, 30))]),
          ['A', 'B', 'T', 'C', 'D']);
    });

    test('an evening booking comes after the day\'s stops', () {
      expect(_place([(stop: 'T', minute: _at(20))]), ['A', 'B', 'C', 'D', 'T']);
    });

    test('but before the day\'s held end', () {
      expect(_place([(stop: 'T', minute: _at(20))], maxSlot: 3),
          ['A', 'B', 'C', 'T', 'D']);
    });

    test('a time that cannot be met takes the earliest slot', () {
      expect(_place([(stop: 'T', minute: _at(8))]), ['T', 'A', 'B', 'C', 'D']);
    });

    test('never before a stop held first', () {
      expect(_place([(stop: 'T', minute: _at(8))], minSlot: 1),
          ['A', 'T', 'B', 'C', 'D']);
    });

    test('a later booking never goes before an earlier one', () {
      // T2 at 11:00 would fit after A, but T1 (10:30) is placed first and
      // T2 can only follow it, late or not.
      expect(
          _place([
            (stop: 'T2', minute: _at(11)),
            (stop: 'T1', minute: _at(10, 30)),
          ]),
          ['A', 'B', 'T1', 'T2', 'C', 'D']);
    });

    test(
        'arriving early means waiting, and the day goes on from the set '
        'time', () {
      // T1 is reached at 10:30 and waits until 11:00, so it is left at
      // 11:30. After C (11:40 to 12:10) T2 would be reached at 12:20: too
      // late for 11:55. Without the wait it would fit there (11:50).
      expect(
          _place([
            (stop: 'T1', minute: _at(11)),
            (stop: 'T2', minute: _at(11, 55)),
          ]),
          ['A', 'B', 'T1', 'T2', 'C', 'D']);
    });

    test('nothing timed leaves the order as it was', () {
      expect(_place(const []), ['A', 'B', 'C', 'D']);
    });
  });
}
