import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/trip_suggestions_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/repositories/location_repository.dart';
import 'package:voyza/services/places_gateway.dart';
import 'package:voyza/services/places_service.dart';
import 'package:voyza/services/subscription_limit_service.dart';
import 'package:voyza/widgets/add_place_sheet.dart';
import 'package:voyza/widgets/nearby_places_picker_sheet.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

class _Repo extends Fake implements LocationRepository {
  final added = <SavedLocation>[];
  final deleted = <String>[];
  final updates = <String, Map<String, dynamic>>{};
  @override
  Future<void> addLocation(SavedLocation location) async => added.add(location);
  @override
  Future<void> deleteLocation(String id) async => deleted.add(id);
  @override
  Future<void> updateLocation(String id, Map<String, dynamic> u) async =>
      updates[id] = u;
}

class _Trips extends FakeTripNotifier {
  int routeClears = 0;
  @override
  void clearRouteForEdit() => routeClears++;
}

final _day = DateTime(2026, 10, 6);
final _trip = sampleTrip(id: 't1', name: 'Taipei', countryCode: 'TW');
const _spot = LatLng(25.033, 121.53);

PlaceDetails _details() => PlaceDetails(
      name: 'Din Tai Fung',
      address: 'Xinyi Road',
      coordinates: _spot,
      placeId: 'p-101',
      countryCode: 'TW',
      types: const ['restaurant'],
      openingHours: const [], // hours present → no backfill timer
    );

FakePlacesGateway _google() => FakePlacesGateway(
      predictions: [
        PlacePrediction(
          placeId: 'p-101',
          description: 'Din Tai Fung, Xinyi Road',
          mainText: 'Din Tai Fung',
          secondaryText: 'Xinyi Road',
          distanceMeters: 1200,
        ),
      ],
      detailsById: {
        'p-101': _details(),
        'p-202': PlaceDetails(
          name: 'Taipei 101',
          address: 'Xinyi',
          coordinates: _spot,
          placeId: 'p-202',
          countryCode: 'TW',
          types: const ['tourist_attraction'],
          openingHours: const [],
        ),
      },
      linkPlace: _details(),
      sights: const [
        NearbyPlace(
          placeId: 'p-202',
          name: 'Taipei 101',
          vicinity: 'Xinyi',
          coordinates: _spot,
          distanceMeters: 0,
          primaryType: 'tourist_attraction',
          types: ['tourist_attraction'],
        ),
      ],
      nearbyPlaces: const [
        NearbyPlace(
          placeId: 'p-101',
          name: 'Din Tai Fung',
          vicinity: 'Xinyi Road',
          coordinates: _spot,
          distanceMeters: 120,
          primaryType: 'restaurant',
          types: ['restaurant'],
        ),
      ],
    );

typedef _H = ({_Repo repo, _Trips trips, FakePlacesGateway google});

Future<_H> _open(
  WidgetTester tester, {
  AddPlaceSegment initial = AddPlaceSegment.search,
  LatLng? nearbyCenter,
  List<SavedLocation> rows = const [],
  bool toSort = false,
  int? freeLeft,
  bool firstTrip = false,
  void Function(DateTime day)? onSeeOnMap,
  bool fromDayLine = false,
  GlobalKey? boundaryKey,
}) async {
  await useMockPrefs();
  final repo = _Repo();
  final trips = _Trips();
  final google = _google();
  final container = await pumpVoyza(
    tester,
    Builder(
      builder: (ctx) => Center(
        child: TextButton(
          onPressed: () => showAddPlaceSheet(ctx,
              trip: _trip,
              day: toSort ? null : _day,
              initial: initial,
              nearbyCenter: nearbyCenter,
              onSeeOnMap: onSeeOnMap,
              fromDayLine: fromDayLine),
          child: const Text('open'),
        ),
      ),
    ),
    overrides: [
      placesGatewayProvider.overrideWithValue(google),
      locationRepositoryProvider.overrideWithValue(repo),
      savedLocationsProvider.overrideWith((ref) => Stream.value(rows)),
      isProProvider.overrideWithValue(true),
      if (freeLeft != null) freePlacesLeftProvider.overrideWithValue(freeLeft),
      if (firstTrip)
        firstTripDestinationsProvider.overrideWith((ref) => const {
              't1': TripDestination(name: 'Taipei', center: _spot),
            }),
      hasWriteAccessProvider.overrideWith((ref, id) async => true),
      localActiveTripIdProvider
          .overrideWith((ref) => FakeLocalActiveTripNotifier('t1')),
      tripProvider.overrideWith((ref) => trips),
      currentUserIdProvider.overrideWithValue('u1'),
      userTripsProvider.overrideWith((ref) async => [_trip]),
      realtimeActiveTripProvider.overrideWith((ref) => Stream.value(null)),
    ],
    boundaryKey: boundaryKey,
  );
  // The app keeps the saved-locations stream alive from the first frame;
  // the sheet's duplicate rule reads it synchronously.
  await container.read(savedLocationsProvider.future);
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return (repo: repo, trips: trips, google: google);
}

Future<void> _searchAndTap(
    WidgetTester tester, String query, String name) async {
  await tester.enterText(find.byKey(const ValueKey('add-place-search')), query);
  await tester.pump(const Duration(milliseconds: 350)); // debounce
  await tester.pumpAndSettle();
  await tester.tap(find.text(name));
  await tester.pumpAndSettle();
}

String _where(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('add-place-where'))).data!;

/// Toasts time out on their own; let them, so no timer outlives the test.
Future<void> _settleToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 7));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('search → tap → the place lands on the day, no tag step',
      (tester) async {
    final h = await _open(tester);
    expect(find.text('ADD A PLACE'), findsOneWidget);
    expect(_where(tester), 'DAY 2', reason: 'Oct 6 is day 2 of the trip');

    await _searchAndTap(tester, 'din', 'Din Tai Fung');

    expect(h.repo.added, hasLength(1));
    final row = h.repo.added.single;
    expect(row.tripId, 't1');
    expect(row.scheduledDate, _day);
    expect(row.placeId, 'p-101');
    expect(row.tag, isNotNull, reason: "the tag comes from Google's types");
    expect(h.trips.routeClears, 1);
    expect(find.text('ADD A PLACE'), findsOneWidget,
        reason: 'the sheet stays open for the next place');
    expect(find.text('ADDED'), findsOneWidget,
        reason: 'the result stays and says it was added');
    expect(find.text('Din Tai Fung added to Day\u00A02'), findsOneWidget);
    expect(find.text('Change'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(h.google.log, contains('details:p-101'));

    // A tap on an added row does nothing.
    await tester.tap(find.text('Din Tai Fung').first);
    await tester.pumpAndSettle();
    expect(h.repo.added, hasLength(1));
    await _settleToasts(tester);
  });

  testWidgets(
      'from a day\'s line: the day is the title, the field is at the '
      'bottom (board UX-6c)', (tester) async {
    final shot = GlobalKey();
    if (const bool.fromEnvironment('SHOTS')) await tester.runAsync(loadAppFonts);
    final h = await _open(tester, fromDayLine: true, boundaryKey: shot);
    expect(find.text('ADD A PLACE'), findsNothing);
    expect(find.text('ADDING TO'), findsOneWidget);
    expect(_where(tester), startsWith('DAY 2 · '),
        reason: 'the day and its weekday');
    final field =
        tester.getTopLeft(find.byKey(const ValueKey('add-place-search')));
    final ways =
        tester.getTopLeft(find.byKey(const ValueKey('add-place-way-nearby')));
    expect(field.dy, greaterThan(ways.dy + 100),
        reason: 'the field sits under the results, not at the top');

    if (const bool.fromEnvironment('SHOTS')) {
      await tester.enterText(
          find.byKey(const ValueKey('add-place-search')), 'din');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await exportShot(tester, shot, 'build/shots/add_from_day_line.png');
    }
    await _searchAndTap(tester, 'din', 'Din Tai Fung');
    expect(h.repo.added.single.scheduledDate, _day);
    await _settleToasts(tester);
  });

  testWidgets('Undo on the toast removes the place again', (tester) async {
    final h = await _open(tester);
    await _searchAndTap(tester, 'din', 'Din Tai Fung');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(h.repo.deleted, [h.repo.added.single.id]);
    expect(find.text('ADDED'), findsNothing);
    expect(find.text('Removed Din Tai Fung'), findsOneWidget);
    await _settleToasts(tester);
  });

  testWidgets('Change on the toast moves the place to another day',
      (tester) async {
    final h = await _open(tester);
    await _searchAndTap(tester, 'din', 'Din Tai Fung');
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(find.text('MOVE DIN TAI FUNG TO'), findsOneWidget);
    expect(find.text('To sort'), findsOneWidget);

    await tester.tap(find.text('Day 3 · Wed 7 Oct'));
    await tester.pumpAndSettle();

    final id = h.repo.added.single.id;
    expect(h.repo.updates[id]?['scheduled_date'],
        DateTime(2026, 10, 7).toIso8601String());
    expect(find.text('Moved Din Tai Fung to Day 3'), findsOneWidget);
    await _settleToasts(tester);
  });

  testWidgets('opened from the trip, places go to To sort', (tester) async {
    final h = await _open(tester, toSort: true);
    expect(_where(tester), 'TO SORT');

    await _searchAndTap(tester, 'din', 'Din Tai Fung');
    final row = h.repo.added.single;
    expect(row.tripId, 't1');
    expect(row.scheduledDate, isNull);
    expect(find.text('Din Tai Fung added to To\u00A0sort'), findsOneWidget);
    await _settleToasts(tester);
  });

  testWidgets('the chip moves the next place to another day', (tester) async {
    final h = await _open(tester, toSort: true);
    await tester.tap(find.byKey(const ValueKey('add-place-target')));
    await tester.pumpAndSettle();
    expect(find.text('Day 1 · Mon 5 Oct'), findsOneWidget);
    expect(find.text('No trip'), findsOneWidget);
    await tester.tap(find.text('Day 1 · Mon 5 Oct'));
    await tester.pumpAndSettle();
    expect(_where(tester), 'DAY 1');

    await _searchAndTap(tester, 'din', 'Din Tai Fung');
    expect(h.repo.added.single.scheduledDate, DateTime(2026, 10, 5));
    await _settleToasts(tester);
  });

  testWidgets('a place already on that day is refused before Place Details',
      (tester) async {
    final h = await _open(tester, rows: [
      SavedLocation(
        id: 'r1',
        userId: 'u1',
        name: 'Din Tai Fung',
        lat: _spot.latitude,
        lng: _spot.longitude,
        createdAt: _day,
        fingerprint: 'fp',
        placeId: 'p-101',
        scheduledDate: _day,
        tripId: 't1',
      ),
    ]);
    await _searchAndTap(tester, 'din', 'Din Tai Fung');

    expect(h.repo.added, isEmpty);
    expect(find.textContaining('already planned for Day 2'), findsOneWidget);
    expect(h.google.log.where((l) => l.startsWith('details:')), isEmpty);
    await _settleToasts(tester);
  });

  testWidgets('a pasted link decodes to a place and lands the same way',
      (tester) async {
    final h = await _open(tester, initial: AddPlaceSegment.paste);
    await tester.enterText(find.byKey(const ValueKey('add-place-link')),
        'https://www.google.com/maps/place/Din+Tai+Fung/@25.033,121.53,17z');
    await tester.pumpAndSettle();
    await tester.tap(find.text('ADD THIS PLACE'));
    await tester.pumpAndSettle();

    expect(h.repo.added, hasLength(1));
    expect(h.repo.added.single.name, 'Din Tai Fung');
    expect(h.google.log, contains('coords'));
    await _settleToasts(tester);
  });

  testWidgets('nearby: the list loads around the point, a tick adds it',
      (tester) async {
    final h = await _open(tester,
        initial: AddPlaceSegment.nearby, nearbyCenter: _spot);
    expect(h.google.log.where((l) => l.startsWith('nearby:')), hasLength(1));
    expect(find.text('Din Tai Fung'), findsOneWidget);

    await tester.tap(find.text('Din Tai Fung'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 1 location'));
    await tester.pumpAndSettle();

    expect(h.repo.added, hasLength(1));
    expect(h.repo.added.single.tripId, 't1');
    expect(find.text('ADD A PLACE'), findsNothing,
        reason: 'a nearby batch closes the sheet, as the picker did');
    expect(find.text('Din Tai Fung added to Day\u00A02'), findsOneWidget,
        reason: 'the toast outlives the sheet');
    await _settleToasts(tester);
  });

  testWidgets('nearby: a category chip searches that kind of place',
      (tester) async {
    final h = await _open(tester,
        initial: AddPlaceSegment.nearby, nearbyCenter: _spot);
    await tester.tap(find.byKey(const ValueKey('nearby-category-restaurant')));
    await tester.pump(const Duration(milliseconds: 600)); // debounce
    await tester.pumpAndSettle();

    expect(h.google.log, contains('nearbyText:restaurant'));
    expect(find.text('Din Tai Fung'), findsOneWidget,
        reason: 'the loaded restaurant still matches');

    // Tapping it again clears the search.
    await tester.tap(find.byKey(const ValueKey('nearby-category-restaurant')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.descendant(
        of: find.byType(NearbyPlacesPickerSheet),
        matching: find.byType(TextField)));
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('"No trip" in the chip saves the place without a trip, today',
      (tester) async {
    final h = await _open(tester);
    await tester.tap(find.byKey(const ValueKey('add-place-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No trip').last);
    await tester.pumpAndSettle();
    expect(_where(tester), 'NO TRIP');

    await _searchAndTap(tester, 'din', 'Din Tai Fung');

    final row = h.repo.added.single;
    expect(row.tripId, isNull);
    final now = DateTime.now();
    expect(row.scheduledDate, DateTime(now.year, now.month, now.day),
        reason: 'an undated place would show on no day of the map');
    expect(h.trips.routeClears, 0,
        reason: 'the trip on the map keeps its route');
    expect(find.textContaining('pick No trip'), findsOneWidget,
        reason: 'the place is not on screen; the toast says where it is');
    await _settleToasts(tester);
  });

  testWidgets('switching back to the trip restores a day', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('add-place-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No trip').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add-place-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Day 2 · Tue 6 Oct'));
    await tester.pumpAndSettle();
    expect(_where(tester), 'DAY 2');
  });

  testWidgets('at the free limit the sheet still opens and says so',
      (tester) async {
    await _open(tester, freeLeft: 0);
    expect(find.text('ADD A PLACE'), findsOneWidget,
        reason: 'no paywall at the door; it comes on the add');
    expect(
        find.text('Free places used — the next one needs Pro'), findsOneWidget);
  });

  testWidgets('free places left are counted in the header', (tester) async {
    await _open(tester, freeLeft: 3);
    expect(
        find.text('3 of ${SubscriptionLimitService.freePlaceAllowance} '
            'free places left'),
        findsOneWidget);
  });

  testWidgets('a first trip suggests famous places, one tap adds one',
      (tester) async {
    final h = await _open(tester, firstTrip: true);
    expect(find.text('POPULAR IN TAIPEI'), findsOneWidget);
    expect(h.google.log, contains('sights:Taipei'));

    await tester.tap(find.byKey(const ValueKey('add-place-suggestion-p-202')));
    await tester.pumpAndSettle();

    expect(h.repo.added, hasLength(1));
    expect(h.repo.added.single.name, 'Taipei 101');
    expect(h.repo.added.single.scheduledDate, _day);
    expect(find.text('ADDED'), findsOneWidget);
    expect(find.text('ADD A PLACE'), findsOneWidget);
    await _settleToasts(tester);
  });

  testWidgets('no suggestions on a trip that is not the first', (tester) async {
    final h = await _open(tester);
    expect(find.textContaining('POPULAR IN'), findsNothing);
    expect(h.google.log.where((l) => l.startsWith('sights:')), isEmpty);
  });

  testWidgets('"See them on the map" shows after an add, with that day',
      (tester) async {
    DateTime? handed;
    await _open(tester, onSeeOnMap: (d) => handed = d);
    expect(find.text('SEE THEM ON THE MAP'), findsNothing);

    await _searchAndTap(tester, 'din', 'Din Tai Fung');
    await tester.tap(find.text('SEE THEM ON THE MAP'));
    await tester.pumpAndSettle();

    expect(handed, _day);
    expect(find.text('ADD A PLACE'), findsNothing);
    await _settleToasts(tester);
  });
}
