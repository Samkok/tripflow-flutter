import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/screens/trip_screen.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

final _tokyo = Trip(
  id: 't1',
  userId: 'u1',
  name: 'Tokyo',
  startDate: DateTime(2027, 3, 9),
  endDate: DateTime(2027, 3, 11),
  createdAt: DateTime(2026, 11, 29),
  updatedAt: DateTime(2026, 11, 29),
);

Future<void> _pumpTrips(
    WidgetTester tester, List<Trip> trips, ChecklistState checklist) async {
  await tester.runAsync(loadAppFonts);
  await useMockPrefs();
  await pumpVoyza(
    tester,
    const TripScreen(),
    scaffold: false,
    overrides: [
      userTripsProvider.overrideWith((ref) async => trips),
      sharedTripsProvider.overrideWith((ref) async => []),
      savedLocationsProvider.overrideWith((ref) => Stream.value([])),
      currentUserIdProvider.overrideWithValue('u1'),
      localActiveTripIdProvider
          .overrideWith((ref) => FakeLocalActiveTripNotifier()),
      subscriptionProvider.overrideWith((ref) => FakeSubscriptionNotifier()),
      checklistProvider.overrideWith((ref) => FakeChecklistNotifier(checklist)),
    ],
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// Lets the page's own timers run out before the test ends.
Future<void> _settleTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 1));
}

void main() {
  const allDone = ChecklistState(
      loaded: true, done: {...ChecklistStep.values}, celebrated: true);

  testWidgets(
      'every trip deleted after the steps were done: the card is still the '
      'page', (tester) async {
    await _pumpTrips(tester, const [], allDone);
    expect(find.byKey(const Key('getting-started-card')), findsOneWidget);
    expect(find.text('Welcome back. Four steps to your next trip in order.'),
        findsOneWidget);
    expect(find.byKey(const Key('getting-started-createTrip')), findsOneWidget);
    // Its Create a trip is the page's only one.
    expect(find.byKey(const Key('trips-new-trip')), findsNothing);
    await _settleTimers(tester);
  });

  testWidgets('the same after the list was hidden', (tester) async {
    await _pumpTrips(
        tester,
        const [],
        const ChecklistState(
            loaded: true, done: {ChecklistStep.createTrip}, skipped: true));
    expect(find.byKey(const Key('getting-started-card')), findsOneWidget);
    expect(find.byKey(const Key('trips-new-trip')), findsNothing);
    await _settleTimers(tester);
  });

  testWidgets('with a trip and the steps done: the list, no card',
      (tester) async {
    await _pumpTrips(tester, [_tokyo], allDone);
    expect(find.byKey(const Key('getting-started-card')), findsNothing);
    expect(find.text('TOKYO'), findsWidgets);
    expect(find.byKey(const Key('trips-new-trip')), findsOneWidget);
    await _settleTimers(tester);
  });
}
