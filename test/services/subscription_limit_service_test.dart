import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_invite_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/services/places_gateway.dart';
import 'package:voyza/services/subscription_limit_service.dart';
import 'package:voyza/widgets/add_place_sheet.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

final _trip = sampleTrip(id: 't1', name: 'Taipei', countryCode: 'TW');
final _day = DateTime(2026, 10, 6);

typedef _H = ({ProviderContainer container, List<int> paywalls});

/// A page with three doors: the add-place sheet, a single add and a batch.
/// [n] places the signed-in user 'u1' saved, plus one a member left behind
/// (handed over: never counted).
List<SavedLocation> _places(int n) => [
      for (var i = 0; i < n; i++)
        SavedLocation.fromJson({
          'id': 'own-$i',
          'user_id': 'u1',
          'name': 'Place $i',
          'lat': 25.0,
          'lng': 121.5,
          'created_at': '2026-10-01T00:00:00.000Z',
          'fingerprint': 'fp$i',
          'trip_id': 't1',
        }),
      SavedLocation.fromJson({
        'id': 'inherited',
        'user_id': 'u1',
        'name': 'Inherited',
        'lat': 25.0,
        'lng': 121.5,
        'created_at': '2026-10-01T00:00:00.000Z',
        'fingerprint': 'fpx',
        'trip_id': 't1',
        'handed_over_from': 'ex-member',
      }),
    ];

Future<_H> _pump(
  WidgetTester tester, {
  required bool pro,
  int used = 5,
  bool buys = false,
  bool canWrite = true,
  Set<String> proOwned = const {},
}) async {
  await useMockPrefs();
  final paywalls = <int>[];
  SubscriptionLimitService.paywallOverride = (_) async {
    paywalls.add(1);
    return buys;
  };
  addTearDown(() => SubscriptionLimitService.paywallOverride = null);

  final container = await pumpVoyza(
    tester,
    Consumer(
      builder: (ctx, ref, _) => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton(
            onPressed: () => showAddPlaceSheet(ctx, trip: _trip, day: _day),
            child: const Text('open'),
          ),
          TextButton(
            onPressed: () async {
              final ok = await SubscriptionLimitService(ref)
                  .canAddPlace(ctx, tripId: 't1');
              _answers.add(ok ? 1 : 0);
            },
            child: const Text('one'),
          ),
          TextButton(
            onPressed: () async => _answers.add(
                await SubscriptionLimitService(ref)
                    .canAddPlaces(ctx, 3, tripId: 't1')),
            child: const Text('three'),
          ),
        ],
      ),
    ),
    overrides: [
      isProProvider.overrideWithValue(pro),
      proOwnerTripIdsProvider.overrideWith((ref) async => proOwned),
      hasWriteAccessProvider.overrideWith((ref, id) async => canWrite),
      placesGatewayProvider.overrideWithValue(FakePlacesGateway()),
      savedLocationsProvider.overrideWith((ref) => Stream.value(_places(used))),
      localActiveTripIdProvider
          .overrideWith((ref) => FakeLocalActiveTripNotifier('t1')),
      tripProvider.overrideWith((ref) => FakeTripNotifier()),
      currentUserIdProvider.overrideWithValue('u1'),
      userTripsProvider.overrideWith((ref) async => [_trip]),
      realtimeActiveTripProvider.overrideWith((ref) => Stream.value(null)),
    ],
  );
  // The door reads the member's access and the saved places synchronously:
  // have them arrived.
  await container.read(hasWriteAccessProvider('t1').future);
  await container.read(savedLocationsProvider.future);
  await tester.pumpAndSettle();
  return (container: container, paywalls: paywalls);
}

final _answers = <int>[];

void main() {
  setUp(_answers.clear);

  testWidgets('Pro adds without ever seeing the paywall', (tester) async {
    final h = await _pump(tester, pro: true);
    await tester.tap(find.text('one'));
    await tester.tap(find.text('three'));
    await tester.pumpAndSettle();
    expect(_answers, [1, 3]);

    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(AddPlaceSheet), findsOneWidget);
    expect(h.paywalls, isEmpty);
  });

  testWidgets('a free user adds their first places without a paywall',
      (tester) async {
    final h = await _pump(tester, pro: false, used: 0);
    await tester.tap(find.text('one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('three'));
    await tester.pumpAndSettle();
    expect(_answers, [1, 3]);
    expect(h.paywalls, isEmpty);
    expect(h.container.read(freePlacesLeftProvider), 5,
        reason: 'the handed-over place does not count');
  });

  testWidgets('past the 5 free places the paywall asks; declining adds nothing',
      (tester) async {
    final h = await _pump(tester, pro: false, used: 5);
    await tester.tap(find.text('one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('three'));
    await tester.pumpAndSettle();
    expect(_answers, [0, 0]);
    expect(h.paywalls, hasLength(2), reason: 'one paywall per attempt');
    expect(h.container.read(freePlacesLeftProvider), 0);
  });

  testWidgets('a batch bigger than the free places left asks once, all or none',
      (tester) async {
    final h = await _pump(tester, pro: false, used: 3);
    await tester.tap(find.text('three'));
    await tester.pumpAndSettle();
    expect(_answers, [0]);
    expect(h.paywalls, hasLength(1));
    await tester.tap(find.text('one'));
    await tester.pumpAndSettle();
    expect(_answers, [0, 1], reason: 'one more still fits');
    expect(h.paywalls, hasLength(1));
  });

  testWidgets('with free places left the sheet opens without a paywall',
      (tester) async {
    final h = await _pump(tester, pro: false, used: 4);
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(h.paywalls, isEmpty);
    expect(find.byType(AddPlaceSheet), findsOneWidget);
    expect(find.text('1 of 5 free places left'), findsOneWidget);
  });

  testWidgets("in a trip whose owner has Pro, a free buddy adds past the limit",
      (tester) async {
    final h = await _pump(tester, pro: false, used: 5, proOwned: {'t1'});
    await tester.tap(find.text('one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('three'));
    await tester.pumpAndSettle();
    expect(_answers, [1, 3]);
    expect(h.paywalls, isEmpty);
    expect(h.container.read(freePlacesLeftForTripProvider('t1')), isNull,
        reason: 'no counter in that trip');
    expect(h.container.read(freePlacesLeftProvider), 5,
        reason: "places in the Pro owner's trip use none of the free ones");

    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(AddPlaceSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('add-place-counter')), findsNothing);
  });

  test("places in a Pro owner's trip leave the free places alone", () {
    final rows = _places(4);
    expect(SubscriptionLimitService.freePlacesLeft(rows, 'u1'), 1);
    expect(
        SubscriptionLimitService.freePlacesLeft(rows, 'u1',
            unlimitedTripIds: {'t1'}),
        5);
    expect(
        SubscriptionLimitService.freePlacesLeft(rows, 'u1',
            unlimitedTripIds: {'other'}),
        1);
  });

  test('free places left: guests own every row, never below zero', () {
    final rows = _places(2);
    expect(SubscriptionLimitService.freePlacesLeft(rows, null), 2,
        reason: 'a guest: all 3 rows are theirs');
    expect(SubscriptionLimitService.freePlacesLeft(rows, 'u1'), 3);
    expect(SubscriptionLimitService.freePlacesLeft(_places(9), 'u1'), 0);
    expect(SubscriptionLimitService.freePlacesLeft(null, 'u1'), 5,
        reason: 'still loading counts as none used');
  });

  testWidgets('at the limit the sheet still opens, with the counter',
      (tester) async {
    final h = await _pump(tester, pro: false);
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(h.paywalls, isEmpty,
        reason: 'no paywall at the door; it comes on the add itself');
    expect(find.byType(AddPlaceSheet), findsOneWidget);
    expect(
        find.text('Free places used — the next one needs Pro'), findsOneWidget);
  });

  testWidgets('a view-only member is not sold Pro for a trip they cannot edit',
      (tester) async {
    final h = await _pump(tester, pro: false, canWrite: false);
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(h.paywalls, isEmpty);
    expect(find.byType(AddPlaceSheet), findsOneWidget,
        reason: 'the sheet explains the view-only role');
  });
}
