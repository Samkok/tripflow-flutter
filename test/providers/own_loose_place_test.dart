import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/providers/location_provider.dart';

SavedLocation _row(
        {String? tripId, String userId = 'u1', String source = 'synced'}) =>
    SavedLocation(
      id: 'r-${tripId ?? 'none'}-$userId-$source',
      userId: userId,
      name: 'Café',
      lat: 1,
      lng: 1,
      createdAt: DateTime(2026, 11, 21),
      fingerprint: 'fp',
      tripId: tripId,
      source: source,
    );

void main() {
  test('a signed-in user\'s "No trip" places are their own rows without a trip',
      () {
    expect(isOwnLoosePlace(_row(), userId: 'u1'), isTrue);
    expect(isOwnLoosePlace(_row(tripId: ''), userId: 'u1'), isTrue,
        reason: 'an empty trip id is no trip');
    expect(isOwnLoosePlace(_row(tripId: 't1'), userId: 'u1'), isFalse);
    expect(isOwnLoosePlace(_row(userId: 'someone-else'), userId: 'u1'), isFalse,
        reason: 'a previous account\'s row on this device');
  });

  test('a guest\'s "No trip" places are on-device rows without a trip', () {
    expect(isOwnLoosePlace(_row(source: 'local'), userId: null), isTrue);
    expect(isOwnLoosePlace(_row(tripId: 't1', source: 'local'), userId: null),
        isFalse,
        reason: 'a guest trip\'s stops stay off the No trip map');
    expect(isOwnLoosePlace(_row(source: 'synced'), userId: null), isFalse);
  });
}
