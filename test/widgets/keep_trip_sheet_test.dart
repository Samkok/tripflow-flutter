import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/social_auth_service.dart';
import 'package:voyza/widgets/keep_trip_sheet.dart';

import '../helpers/pump.dart';

void main() {
  group('shouldOfferKeepTrip', () {
    test('signed out, the third place added: yes', () {
      expect(
          shouldOfferKeepTrip(
              signedIn: false,
              alreadyShown: false,
              placesBefore: 2,
              placesNow: 3),
          isTrue);
    });
    test('a trip already past three gets it at its next place', () {
      expect(
          shouldOfferKeepTrip(
              signedIn: false,
              alreadyShown: false,
              placesBefore: 7,
              placesNow: 8),
          isTrue);
    });
    test('no: signed in, shown before, under three, or a place removed', () {
      expect(
          shouldOfferKeepTrip(
              signedIn: true,
              alreadyShown: false,
              placesBefore: 2,
              placesNow: 3),
          isFalse);
      expect(
          shouldOfferKeepTrip(
              signedIn: false,
              alreadyShown: true,
              placesBefore: 2,
              placesNow: 3),
          isFalse);
      expect(
          shouldOfferKeepTrip(
              signedIn: false,
              alreadyShown: false,
              placesBefore: 1,
              placesNow: 2),
          isFalse);
      expect(
          shouldOfferKeepTrip(
              signedIn: false,
              alreadyShown: false,
              placesBefore: 4,
              placesNow: 3),
          isFalse);
    });
  });

  testWidgets('the sheet names the trip, and Not now closes it',
      (tester) async {
    await useMockPrefs();
    final fired = <String>[];
    AnalyticsService.debugOnFire = (n, p) => fired.add('$n ${p ?? ''}');
    addTearDown(() => AnalyticsService.debugOnFire = null);
    await pumpVoyza(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () =>
                showKeepTripSheet(context, tripName: 'Kyoto', places: 3),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('KEEP THIS TRIP'), findsOneWidget);
    expect(find.text('3 PLACES IN KYOTO'), findsOneWidget);
    expect(find.text('KYOTO'), findsOneWidget);
    expect(find.text('Continue with email'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('keep-trip-not-now')));
    await tester.pumpAndSettle();
    expect(find.text('KEEP THIS TRIP'), findsNothing);
    expect(fired.first, startsWith('keep_trip_offered'));
    expect(fired.last, contains('not_now'));
  });

  testWidgets('shows Apple and Google when the phone offers them',
      (tester) async {
    await useMockPrefs();
    SocialAuthService.debugGoogleAvailable = true;
    SocialAuthService.debugAppleAvailable = true;
    addTearDown(() {
      SocialAuthService.debugGoogleAvailable = null;
      SocialAuthService.debugAppleAvailable = null;
    });
    await pumpVoyza(
      tester,
      const SingleChildScrollView(
        child: KeepTripSheet(tripName: 'Lisbon', places: 4),
      ),
    );
    expect(find.text('4 PLACES IN LISBON'), findsOneWidget);
    expect(find.byKey(const Key('continue-with-google')), findsOneWidget);
  });

  test('shown once per phone', () async {
    await useMockPrefs();
    expect(await keepTripSheetShown(), isFalse);
    await markKeepTripSheetShown();
    expect(await keepTripSheetShown(), isTrue);
  });
}
