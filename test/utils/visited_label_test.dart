import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/utils/visited_label.dart';

LocationModel _stop({DateTime? doneAt, DateTime? end}) => LocationModel(
      id: 's1',
      name: 'Kiyomizu-dera',
      address: '',
      coordinates: const LatLng(34.995, 135.785),
      addedAt: DateTime(2027, 4, 1),
      scheduledDate: DateTime(2027, 4, 15),
      scheduledEndDate: end,
      isDone: true,
      doneAt: doneAt,
    );

String _clock(int m) =>
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

void main() {
  test('ticked on the stop\'s day: the time of the tick', () {
    expect(visitedLabel(_stop(doneAt: DateTime(2027, 4, 15, 9, 34)), _clock),
        'Visited 09:34');
  });

  test('a stored UTC moment is shown on the phone\'s clock', () {
    final local = DateTime(2027, 4, 15, 11, 15);
    expect(visitedLabel(_stop(doneAt: local.toUtc()), _clock), 'Visited 11:15');
  });

  test('ticked on another day: no time, it would not be when it was seen', () {
    expect(visitedLabel(_stop(doneAt: DateTime(2027, 4, 16, 8, 2)), _clock),
        'Visited');
  });

  test('a stay over several days takes a tick on any of its days', () {
    expect(
        visitedLabel(
            _stop(
                doneAt: DateTime(2027, 4, 16, 20, 5),
                end: DateTime(2027, 4, 17)),
            _clock),
        'Visited 20:05');
  });

  test('ticked before the time was kept: just Visited', () {
    expect(visitedLabel(_stop(), _clock), 'Visited');
  });
}
