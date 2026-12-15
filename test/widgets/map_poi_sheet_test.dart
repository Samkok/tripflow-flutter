import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/repositories/location_repository.dart';
import 'package:voyza/services/map_poi_taps.dart';
import 'package:voyza/services/places_gateway.dart';
import 'package:voyza/services/places_service.dart';
import 'package:voyza/widgets/map_poi_sheet.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

class _Repo extends Fake implements LocationRepository {
  final added = <SavedLocation>[];
  @override
  Future<void> addLocation(SavedLocation location) async => added.add(location);
}

class _Trips extends FakeTripNotifier {
  int routeClears = 0;
  @override
  void clearRouteForEdit() => routeClears++;
}

final _day = DateTime(2026, 10, 6);
final _trip = sampleTrip(id: 't1', name: 'Kyoto', countryCode: 'JP');
const _shrine = LatLng(35.0037, 135.7785);
const _poi =
    MapPoi(placeId: 'p-yasaka', name: 'Yasaka Shrine', position: _shrine);

PlaceDetails _details() => PlaceDetails(
      name: 'Yasaka Shrine',
      address: '625 Gionmachi Kitagawa, Higashiyama Ward, Kyoto',
      coordinates: _shrine,
      placeId: 'p-yasaka',
      countryCode: 'JP',
      types: const ['place_of_worship'],
      openingHours: const [], // hours present → no backfill timer
    );

LocationModel _stop(String id, String name, LatLng at, {String? placeId}) =>
    LocationModel(
      id: id,
      name: name,
      address: '',
      coordinates: at,
      addedAt: _day,
      scheduledDate: _day,
      placeId: placeId,
      tripId: 't1',
    );

/// Kodai-ji is about 400 m from the shrine; Kiyomizu-dera about 1.1 km.
final _dayStops = [
  _stop('a', 'Kiyomizu-dera', const LatLng(34.9949, 135.7850)),
  _stop('b', 'Kodai-ji', const LatLng(35.0007, 135.7810)),
];

typedef _H = ({_Repo repo, _Trips trips, FakePlacesGateway google});

Future<_H> _open(
  WidgetTester tester, {
  bool canWrite = true,
  List<LocationModel>? stops,
  bool detailsFail = false,
}) async {
  await useMockPrefs();
  final repo = _Repo();
  final trips = _Trips();
  final google = FakePlacesGateway(
      detailsById: detailsFail ? const {} : {'p-yasaka': _details()});
  final container = await pumpVoyza(
    tester,
    Builder(
      builder: (ctx) => Center(
        child: TextButton(
          onPressed: () =>
              showMapPoiSheet(ctx, poi: _poi, trip: _trip, day: _day),
          child: const Text('open'),
        ),
      ),
    ),
    overrides: [
      placesGatewayProvider.overrideWithValue(google),
      locationRepositoryProvider.overrideWithValue(repo),
      // The day already holds a saved place, as on a real trip (an empty
      // day would ask where the traveller is staying after the add).
      savedLocationsProvider.overrideWith((ref) => Stream.value([
            SavedLocation(
              id: 'b',
              userId: 'u1',
              name: 'Kodai-ji',
              lat: 35.0007,
              lng: 135.7810,
              createdAt: _day,
              fingerprint: 'fp',
              scheduledDate: _day,
              tripId: 't1',
            ),
          ])),
      locationsForSelectedDateProvider.overrideWithValue(stops ?? _dayStops),
      isProProvider.overrideWithValue(true),
      hasWriteAccessProvider.overrideWith((ref, id) async => canWrite),
      localActiveTripIdProvider
          .overrideWith((ref) => FakeLocalActiveTripNotifier('t1')),
      tripProvider.overrideWith((ref) => trips),
      currentUserIdProvider.overrideWithValue('u1'),
      userTripsProvider.overrideWith((ref) async => [_trip]),
      realtimeActiveTripProvider.overrideWith((ref) => Stream.value(null)),
    ],
  );
  await container.read(savedLocationsProvider.future);
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return (repo: repo, trips: trips, google: google);
}

/// The tag step after the add: take the suggestion.
Future<void> _confirmTag(WidgetTester tester) async {
  Finder button() {
    final confirm = find.textContaining('Confirm');
    return confirm.evaluate().isNotEmpty
        ? confirm
        : find.text('Add without a tag');
  }

  for (var i = 0; i < 30 && button().evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(button(), findsOneWidget, reason: 'the tag step should be showing');
  await tester.pump(const Duration(milliseconds: 600));
  await tester.tap(button());
  await tester.pumpAndSettle();
}

Future<void> _settleToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pumpAndSettle();
}

Finder _addButton() => find.byKey(const ValueKey('map-poi-add'));

void main() {
  group('nearestStopLine', () {
    test('names the nearest stop with its number', () {
      expect(nearestStopLine(_shrine, _dayStops),
          'About 400 m from Kodai-ji, stop 2');
    });

    test('kilometres past 1000 m', () {
      expect(nearestStopLine(_shrine, [_dayStops.first]),
          'About 1.1 km from Kiyomizu-dera, stop 1');
    });

    test('no stops, no line', () {
      expect(nearestStopLine(_shrine, const []), isNull);
    });
  });

  testWidgets('tap a place → its sheet → add → it lands on the trip and day',
      (tester) async {
    final h = await _open(tester);
    expect(find.text('Yasaka Shrine'), findsOneWidget);
    expect(find.textContaining('Gionmachi'), findsOneWidget);
    expect(find.text('About 400 m from Kodai-ji, stop 2'), findsOneWidget);
    expect(find.text('Add to Oct 6'), findsOneWidget);
    expect(h.google.log, ['details:p-yasaka'],
        reason: 'one Place Details request per tap, none on the add');

    await tester.tap(_addButton());
    await _confirmTag(tester);

    expect(h.repo.added, hasLength(1));
    final row = h.repo.added.single;
    expect(row.tripId, 't1');
    expect(row.scheduledDate, _day);
    expect(row.placeId, 'p-yasaka');
    expect(h.trips.routeClears, 1, reason: 'the map trip\'s route is stale');
    expect(h.google.log, ['details:p-yasaka']);
    expect(find.text('You tapped a place on the map'), findsNothing,
        reason: 'the sheet closes after the add');
    await _settleToasts(tester);
  });

  testWidgets('a place already on the day cannot be added again',
      (tester) async {
    final h = await _open(tester, stops: [
      ..._dayStops,
      _stop('c', 'Yasaka Shrine', _shrine, placeId: 'p-yasaka'),
    ]);
    expect(find.text('Already on Oct 6'), findsOneWidget);
    await tester.tap(_addButton(), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(h.repo.added, isEmpty);
  });

  testWidgets('a member who can only view sees the place but no add button',
      (tester) async {
    final h = await _open(tester, canWrite: false);
    expect(find.text('Yasaka Shrine'), findsOneWidget);
    expect(_addButton(), findsNothing);
    expect(find.textContaining('You can only view this trip'), findsOneWidget);
    expect(find.text('Open in Google Maps'), findsOneWidget);
    expect(h.repo.added, isEmpty);
  });

  testWidgets('when Google does not answer: say so, offer to try again',
      (tester) async {
    final h = await _open(tester, detailsFail: true);
    expect(find.text('Yasaka Shrine'), findsOneWidget,
        reason: 'the name from the map tap still shows');
    expect(find.text('Could not load this place.'), findsOneWidget);
    await tester.tap(_addButton(), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(h.repo.added, isEmpty);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(h.google.log, ['details:p-yasaka', 'details:p-yasaka']);
  });
}
