import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/widgets/getting_started_card.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

ChecklistState _state(Set<ChecklistStep> done, {int locCount = 0}) =>
    ChecklistState(done: done, loaded: true, locCount: locCount);

Trip _trip(String id, {DateTime? created}) => Trip(
      id: id,
      userId: 'u1',
      name: id,
      createdAt: created ?? DateTime(2026, 11, 1),
      updatedAt: DateTime(2026, 11, 1),
    );

LocationModel _place(String id, DateTime? day) => LocationModel(
      id: id,
      name: id,
      address: '',
      coordinates: const LatLng(0, 0),
      addedAt: DateTime(2026, 11, 1),
      scheduledDate: day,
    );

void main() {
  group('the open step', () {
    test('is the first step not done that can be done now', () {
      expect(activeChecklistStep(_state({})), ChecklistStep.createTrip);
      expect(activeChecklistStep(_state({ChecklistStep.createTrip})),
          ChecklistStep.addLocations);
      expect(
          activeChecklistStep(
              _state({ChecklistStep.createTrip, ChecklistStep.addLocations})),
          ChecklistStep.activateTrip);
      expect(
          activeChecklistStep(_state({
            ChecklistStep.createTrip,
            ChecklistStep.addLocations,
            ChecklistStep.activateTrip,
          })),
          ChecklistStep.optimizeRoute);
      // Map opened before any place was added: places are still next.
      expect(
          activeChecklistStep(
              _state({ChecklistStep.createTrip, ChecklistStep.activateTrip})),
          ChecklistStep.addLocations);
    });

    test('the card shows until done or hidden', () {
      expect(gettingStartedVisible(_state({})), isTrue);
      expect(gettingStartedVisible(const ChecklistState()), isFalse); // loading
      expect(
          gettingStartedVisible(_state(ChecklistStep.values.toSet())), isFalse);
      expect(
          gettingStartedVisible(_state({}).copyWith(skipped: true)), isFalse);
    });
  });

  group('the trip the steps work on', () {
    final older = _trip('older', created: DateTime(2026, 10, 1));
    final newer = _trip('newer', created: DateTime(2026, 11, 20));

    test('is the trip on the map first', () {
      expect(
          checklistTripFor([older, newer],
                  mapTripId: 'older', placeCounts: {'newer': 5})!
              .id,
          'older');
    });

    test('then the one with the most places, then the newest', () {
      expect(checklistTripFor([older, newer], placeCounts: {'older': 2})!.id,
          'older');
      expect(checklistTripFor([older, newer])!.id, 'newer');
      expect(checklistTripFor(const []), isNull);
    });
  });

  group('the day Optimize plans', () {
    final d1 = DateTime(2027, 3, 9);
    final d2 = DateTime(2027, 3, 10);

    test('is the day on screen when it has two places', () {
      final places = [
        _place('a', d1),
        _place('b', d1),
        _place('c', d2),
        _place('d', d2)
      ];
      expect(checklistPlanDay(places, selected: d2), d2);
    });

    test('else the first day that has two', () {
      final places = [_place('a', d1), _place('b', d2), _place('c', d2)];
      expect(checklistPlanDay(places, selected: d1), d2);
      expect(checklistPlanDay(places), d2);
    });

    test('is null when no day has two', () {
      expect(checklistPlanDay([_place('a', d1), _place('b', null)]), isNull);
    });
  });

  group('the card', () {
    Future<FakeChecklistNotifier> pump(WidgetTester tester, ChecklistState s,
        {required void Function(ChecklistStep) onAction,
        VoidCallback? onCopy,
        bool noTrips = false}) async {
      await tester.runAsync(loadAppFonts);
      await useMockPrefs();
      final fake = FakeChecklistNotifier(s);
      await pumpVoyza(
        tester,
        SingleChildScrollView(
          child: GettingStartedCard(
            noTrips: noTrips,
            onAction: onAction,
            onCopyTrip: onCopy ?? () {},
          ),
        ),
        overrides: [checklistProvider.overrideWith((ref) => fake)],
      );
      await tester.pump();
      return fake;
    }

    testWidgets('a first visit: the Trips title and step 1 open',
        (tester) async {
      final tapped = <ChecklistStep>[];
      var copies = 0;
      await pump(tester, _state({}),
          noTrips: true, onAction: tapped.add, onCopy: () => copies++);
      expect(find.text('TRIPS'), findsOneWidget);
      expect(
          find.text('You’ve started. Four steps to your first day in order.'),
          findsOneWidget);
      expect(find.text('1 OF 5'), findsOneWidget);
      // Get the app is already ticked.
      expect(find.text('GET THE APP'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      for (final title in [
        'CREATE A TRIP',
        'ADD YOUR PLACES',
        'OPEN IT ON THE MAP',
        'OPTIMIZE THE ROUTE',
      ]) {
        expect(find.text(title), findsWidgets);
      }
      // Only the open step has a button.
      expect(
          find.byKey(const Key('getting-started-createTrip')), findsOneWidget);
      expect(
          find.byKey(const Key('getting-started-addLocations')), findsNothing);

      await tester.tap(find.byKey(const Key('getting-started-createTrip')));
      await tester.tap(find.byKey(const Key('getting-started-copy')));
      expect(tapped, [ChecklistStep.createTrip]);
      expect(copies, 1);
    });

    testWidgets('after the first place, step 2 counts what is left',
        (tester) async {
      final tapped = <ChecklistStep>[];
      await pump(tester, _state({ChecklistStep.createTrip}, locCount: 1),
          onAction: tapped.add);
      expect(find.text('TRIPS'), findsNothing); // not the first visit
      expect(find.text('2 OF 5'), findsOneWidget);
      expect(
          find.text('1 of 2 added. One more to plan a route.'), findsOneWidget);
      expect(find.byKey(const Key('getting-started-copy')), findsNothing);
      await tester.tap(find.byKey(const Key('getting-started-addLocations')));
      expect(tapped, [ChecklistStep.addLocations]);
    });

    testWidgets('step 4 open after the map', (tester) async {
      final tapped = <ChecklistStep>[];
      await pump(
          tester,
          _state({
            ChecklistStep.createTrip,
            ChecklistStep.addLocations,
            ChecklistStep.activateTrip,
          }),
          onAction: tapped.add);
      expect(find.text('4 OF 5'), findsOneWidget);
      await tester.tap(find.byKey(const Key('getting-started-optimizeRoute')));
      expect(tapped, [ChecklistStep.optimizeRoute]);
    });

    testWidgets(
        'no trips after planning before: the page stays, back at step 1',
        (tester) async {
      final tapped = <ChecklistStep>[];
      // Every step done (or the list hidden) earlier, then every trip
      // deleted.
      for (final saved in [
        _state(ChecklistStep.values.toSet()),
        _state({ChecklistStep.createTrip}).copyWith(skipped: true),
      ]) {
        await pump(tester, saved, noTrips: true, onAction: tapped.add);
        expect(find.byKey(const Key('getting-started-card')), findsOneWidget);
        expect(
            find.text('Welcome back. Four steps to your next trip in order.'),
            findsOneWidget);
        expect(find.text('YOUR NEXT TRIP'), findsOneWidget);
        expect(find.text('1 OF 5'), findsOneWidget);
        // Only Get the app is ticked.
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
        expect(find.byKey(const Key('getting-started-hide')), findsNothing);
        expect(find.byKey(const Key('getting-started-createTrip')),
            findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('getting-started-createTrip')));
      expect(tapped, [ChecklistStep.createTrip]);
    });

    testWidgets('with trips, a finished or hidden list shows nothing',
        (tester) async {
      await pump(tester, _state(ChecklistStep.values.toSet()),
          onAction: (_) {});
      expect(find.byKey(const Key('getting-started-card')), findsNothing);
      await pump(tester, _state({}).copyWith(skipped: true), onAction: (_) {});
      expect(find.byKey(const Key('getting-started-card')), findsNothing);
    });

    testWidgets('Hide puts the card away', (tester) async {
      final fake = await pump(tester, _state({ChecklistStep.createTrip}),
          onAction: (_) {});
      await tester.tap(find.byKey(const Key('getting-started-hide')));
      await tester.pump();
      expect(fake.skips, 1);
      expect(find.byKey(const Key('getting-started-card')), findsNothing);
    });
  });
}
