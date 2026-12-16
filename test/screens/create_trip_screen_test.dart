import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/providers/trip_suggestions_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/repositories/trip_repository.dart';
import 'package:voyza/screens/create_trip_screen.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/places_gateway.dart';
import 'package:voyza/services/places_service.dart';
import 'package:voyza/utils/trip_dates.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

typedef _Created = ({
  String userId,
  String name,
  DateTime? start,
  DateTime? end,
  String? countryCode,
  bool datesTbd,
});

/// Records what the form asked to be created.
class _Trips extends Fake implements TripRepository {
  final created = <_Created>[];
  bool fail = false;

  @override
  Future<Trip> createTrip({
    required String userId,
    required String name,
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    String? countryCode,
    bool datesTbd = false,
  }) async {
    if (fail) throw StateError('offline');
    created.add((
      userId: userId,
      name: name,
      start: startDate,
      end: endDate,
      countryCode: countryCode,
      datesTbd: datesTbd,
    ));
    return Trip(
      id: 'new',
      userId: userId,
      name: name,
      startDate: startDate ?? tripDatesTbdAnchor,
      endDate: endDate ?? tripDatesTbdAnchor,
      countryCode: countryCode,
      datesTbd: datesTbd,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
  }
}

typedef _H = ({
  _Trips trips,
  List<({Trip trip, bool first})> created,
  ProviderContainer container,
  FakePlacesGateway places,
});

final _kyoto = PlacePrediction(
  placeId: 'kyoto',
  description: 'Kyoto, Kyoto Prefecture, Japan',
  mainText: 'Kyoto',
  secondaryText: 'Kyoto Prefecture, Japan',
);

final _kyotoDetails = PlaceDetails(
  name: 'Kyoto',
  address: 'Kyoto, Japan',
  coordinates: const LatLng(35.0116, 135.7681),
  countryCode: 'JP',
  placeId: 'kyoto',
);

Future<_H> _pump(
  WidgetTester tester, {
  PickDateRange? pickDateRange,
  List<Trip> existing = const [],
  String? source,
}) async {
  await useMockPrefs();
  final trips = _Trips();
  final places = FakePlacesGateway(
    destinationPredictions: [_kyoto],
    detailsById: {'kyoto': _kyotoDetails},
  );
  final created = <({Trip trip, bool first})>[];
  final container = await pumpVoyza(
    tester,
    CreateTripScreen(
      pickDateRange: pickDateRange,
      source: source,
      onCreated: (trip, {required wasFirstTrip}) =>
          created.add((trip: trip, first: wasFirstTrip)),
    ),
    overrides: [
      tripRepositoryProvider.overrideWithValue(trips),
      currentUserIdProvider.overrideWithValue('u1'),
      userTripsProvider.overrideWith((ref) async => existing),
      placesGatewayProvider.overrideWithValue(places),
    ],
    scaffold: false,
  );
  // The first-trip answer needs the trips list to have arrived.
  await container.read(userTripsProvider.future);
  await tester.pumpAndSettle();
  return (
    trips: trips,
    created: created,
    container: container,
    places: places,
  );
}

final _oldTrip = Trip(
  id: 'old',
  userId: 'u1',
  name: 'Old',
  startDate: DateTime(2026, 1, 1),
  endDate: DateTime(2026, 1, 2),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

/// Types "Kyo", waits for Google, taps Kyoto.
Future<void> _pickKyoto(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('create-trip-name')), 'Kyo');
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('create-trip-destination-kyoto')));
  await tester.pumpAndSettle();
}

Future<void> _tapCreate(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('create-trip-submit')));
  await tester.pumpAndSettle();
}

bool _submitEnabled(WidgetTester tester) =>
    tester
        .widget<FilledButton>(find.byKey(const Key('create-trip-submit')))
        .onPressed !=
    null;

Future<void> _typeAndCreate(WidgetTester tester,
    [String name = 'Taipei']) async {
  await tester.enterText(find.byKey(const Key('create-trip-name')), name);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('create-trip-submit')));
  await tester.pumpAndSettle();
}

void main() {
  final fired = <String>[];
  setUp(() {
    fired.clear();
    // Only the event under test: screens and errors report too.
    AnalyticsService.debugOnFire = (name, params) {
      if (name == 'trip_created') fired.add(name);
    };
  });
  tearDown(() => AnalyticsService.debugOnFire = null);

  testWidgets(
      'a picked destination names the trip, gives it its country and, on a '
      'first trip, its suggested places', (tester) async {
    final h = await _pump(tester);
    expect(find.text('3 DAYS'), findsOneWidget, reason: 'Not sure yet first');
    expect(_submitEnabled(tester), isFalse, reason: 'nowhere yet');

    await _pickKyoto(tester);
    expect(find.text('The trip is called Kyoto. You can rename it later.'),
        findsOneWidget);
    await _tapCreate(tester);

    final row = h.trips.created.single;
    expect(row.name, 'Kyoto');
    expect(row.countryCode, 'JP');
    expect(row.userId, 'u1');
    expect(row.datesTbd, isTrue);
    expect(row.start, tripDatesTbdAnchor);
    expect(row.end, shiftTripDay(tripDatesTbdAnchor, 2));
    expect(h.created.single.first, isTrue, reason: 'the first trip ever');
    expect(fired, ['trip_created']);
    final suggested = h.container.read(firstTripDestinationsProvider)['new'];
    expect(suggested?.name, 'Kyoto');
    expect(suggested?.center, _kyotoDetails.coordinates);
  });

  testWidgets('text alone names the trip, without a country', (tester) async {
    final h = await _pump(tester);
    await _typeAndCreate(tester, 'Honeymoon');
    final row = h.trips.created.single;
    expect(row.name, 'Honeymoon');
    expect(row.countryCode, isNull);
    expect(h.container.read(firstTripDestinationsProvider), isEmpty,
        reason: 'no place to suggest around');
  });

  testWidgets('typing after a pick lets the pick go', (tester) async {
    final h = await _pump(tester);
    await _pickKyoto(tester);
    await tester.enterText(
        find.byKey(const Key('create-trip-name')), 'Kyoto and Osaka');
    await tester.pumpAndSettle();
    await _tapCreate(tester);
    final row = h.trips.created.single;
    expect(row.name, 'Kyoto and Osaka');
    expect(row.countryCode, isNull);
  });

  testWidgets('trip_created names the button that opened the form',
      (tester) async {
    final params = <Map<String, Object>?>[];
    AnalyticsService.debugOnFire = (name, p) {
      if (name == 'trip_created') params.add(p);
    };
    await _pump(tester, source: TripEntrySource.mapSheet);
    await _typeAndCreate(tester);
    expect(params, [
      {'source': 'map_sheet'}
    ]);
  });

  testWidgets('every new trip opens with Add a place up', (tester) async {
    for (final source in [
      TripEntrySource.checklist,
      TripEntrySource.addTripMenu,
    ]) {
      final h = await _pump(tester, source: source);
      await _typeAndCreate(tester);
      expect(h.container.read(checklistGuideRequestProvider),
          ChecklistGuide.addLocations,
          reason: source);
    }
  });

  testWidgets('the stepper sets the number of days; not a first trip',
      (tester) async {
    final h = await _pump(tester, existing: [_oldTrip]);
    await tester.tap(find.byKey(const Key('create-trip-days-plus')));
    await tester.tap(find.byKey(const Key('create-trip-days-plus')));
    await tester.pumpAndSettle();
    expect(find.text('5 DAYS'), findsOneWidget);

    await _pickKyoto(tester);
    await _tapCreate(tester);
    expect(h.trips.created.single.end, shiftTripDay(tripDatesTbdAnchor, 4));
    expect(h.created.single.first, isFalse, reason: 'not the first trip');
    expect(h.container.read(firstTripDestinationsProvider), isEmpty,
        reason: 'suggestions are for the first trip only');
  });

  testWidgets('Pick dates makes a dated trip; Not sure yet flips back',
      (tester) async {
    final range =
        DateTimeRange(start: DateTime(2027, 3, 9), end: DateTime(2027, 3, 12));
    final h = await _pump(tester, pickDateRange: (_, __) async => range);
    await tester.tap(find.byKey(const Key('create-trip-pick-dates')));
    await tester.pumpAndSettle();
    expect(find.text('Tue 9 Mar – Fri 12 Mar 2027 · 4 days'), findsOneWidget);
    expect(find.byKey(const Key('create-trip-days-plus')), findsNothing);

    await tester.tap(find.byKey(const Key('create-trip-not-sure')));
    await tester.pumpAndSettle();
    expect(find.text('3 DAYS'), findsOneWidget);

    await tester.tap(find.byKey(const Key('create-trip-pick-dates')));
    await tester.pumpAndSettle();
    await _typeAndCreate(tester);
    final row = h.trips.created.single;
    expect(row.datesTbd, isFalse);
    expect(row.start, range.start);
    expect(row.end, range.end);
  });

  testWidgets('a cancelled date picker keeps Not sure yet', (tester) async {
    final h = await _pump(tester, pickDateRange: (_, __) async => null);
    await tester.tap(find.byKey(const Key('create-trip-pick-dates')));
    await tester.pumpAndSettle();
    expect(find.text('3 DAYS'), findsOneWidget);
    await _typeAndCreate(tester);
    expect(h.trips.created.single.datesTbd, isTrue);
  });

  test('the dates line adds the year only when it is not this year', () {
    final range =
        DateTimeRange(start: DateTime(2027, 4, 14), end: DateTime(2027, 4, 17));
    expect(datesLabel(range, today: DateTime(2027, 1, 1)),
        'Wed 14 Apr – Sat 17 Apr · 4 days');
    expect(datesLabel(range, today: DateTime(2026, 12, 15)),
        'Wed 14 Apr – Sat 17 Apr 2027 · 4 days');
  });

  testWidgets('a failed create shows the toast and re-enables the button',
      (tester) async {
    final h = await _pump(tester);
    h.trips.fail = true;
    await _typeAndCreate(tester);
    expect(find.textContaining('Could not create trip'), findsOneWidget);
    expect(_submitEnabled(tester), isTrue);
    expect(h.created, isEmpty);
    expect(fired, isEmpty, reason: 'nothing was created');
    // Let the toast run out so no timer outlives the test.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });
}
