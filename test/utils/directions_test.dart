import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/providers/maps_app_provider.dart';
import 'package:voyza/utils/external_app_links.dart';
import 'package:voyza/utils/next_stop.dart';
import 'package:voyza/widgets/directions_sheet.dart';

import '../helpers/pump.dart';

LocationModel _stop(String id,
        {bool done = false, bool skipped = false, double lat = 35.0}) =>
    LocationModel(
      id: id,
      name: id,
      address: '',
      coordinates: LatLng(lat, 135.78),
      addedAt: DateTime(2026, 4, 16),
      scheduledDate: DateTime(2026, 4, 16),
      isDone: done,
      isSkipped: skipped,
      placeId: 'pid_$id',
    );

void main() {
  const kodaiji = LatLng(35.0006, 135.781);
  const yasaka = LatLng(35.0037, 135.7788);

  group('directions links', () {
    test('Google: from where the phone is, straight into navigation', () {
      final u = directionsUri(
          app: MapsApp.google,
          to: kodaiji,
          toPlaceId: 'abc',
          mode: 'walk',
          navigate: true);
      expect(u.host, 'www.google.com');
      expect(u.path, '/maps/dir/');
      expect(u.queryParameters.containsKey('origin'), isFalse);
      expect(u.queryParameters['destination'], '35.0006,135.781');
      expect(u.queryParameters['destination_place_id'], 'abc');
      expect(u.queryParameters['travelmode'], 'walking');
      expect(u.queryParameters['dir_action'], 'navigate');
    });

    test('Google: from the previous stop, mode left to Google', () {
      final u = directionsUri(
          app: MapsApp.google, from: yasaka, fromPlaceId: 'y', to: kodaiji);
      expect(u.queryParameters['origin'], '35.0037,135.7788');
      expect(u.queryParameters['origin_place_id'], 'y');
      expect(u.queryParameters.containsKey('travelmode'), isFalse);
      expect(u.queryParameters.containsKey('dir_action'), isFalse);
    });

    test('Apple: daddr, saddr only with a start, the mode as dirflg', () {
      final me =
          directionsUri(app: MapsApp.apple, to: kodaiji, mode: 'transit');
      expect(me.host, 'maps.apple.com');
      expect(me.queryParameters['daddr'], '35.0006,135.781');
      expect(me.queryParameters.containsKey('saddr'), isFalse);
      expect(me.queryParameters['dirflg'], 'r');
      final stop = directionsUri(
          app: MapsApp.apple, from: yasaka, to: kodaiji, mode: 'bicycle');
      expect(stop.queryParameters['saddr'], '35.0037,135.7788');
      expect(stop.queryParameters.containsKey('dirflg'), isFalse,
          reason: 'no classic flag for cycling: Apple picks');
      expect(
          directionsUri(app: MapsApp.apple, to: kodaiji, mode: 'walk')
              .queryParameters['dirflg'],
          'w');
    });
  });

  group('next stop', () {
    final today = DateTime(2026, 4, 16, 10, 30);
    final day = DateTime(2026, 4, 16);
    String? next(List<LocationModel> stops, {DateTime? on}) =>
        nextStopIdOn(stops,
            day: on ?? day,
            now: today,
            id: (l) => l.id,
            done: (l) => l.isDone,
            skipped: (l) => l.isSkipped);

    test('the first stop neither done nor skipped, today only', () {
      final stops = [
        _stop('a', done: true),
        _stop('b', skipped: true),
        _stop('c'),
        _stop('d'),
      ];
      expect(next(stops), 'c');
      expect(next(stops, on: DateTime(2026, 4, 17)), isNull);
      expect(next([_stop('a', done: true)]), isNull);
    });

    test('the previous stop passes over skipped ones', () {
      final stops = [_stop('a'), _stop('b', skipped: true), _stop('c')];
      expect(previousStopBefore(stops, 'c')?.id, 'a');
      expect(previousStopBefore(stops, 'a'), isNull);
      expect(previousStopBefore(stops, 'zz'), isNull);
    });

    test('distance as the crow flies', () {
      expect(formatCrowDistance(yasaka, kodaiji), '400 m');
      expect(
          formatCrowDistance(yasaka, const LatLng(35.02, 135.7788)), '1.8 km');
    });
  });

  group('maps app', () {
    test('Apple Maps is offered on iOS only', () {
      expect(
          mapsAppChoices(TargetPlatform.iOS), [MapsApp.google, MapsApp.apple]);
      expect(mapsAppChoices(TargetPlatform.android), [MapsApp.google]);
    });

    testWidgets('Google until one is picked, then remembered', (tester) async {
      final prefs = await useMockPrefs();
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(mapsAppProvider), MapsApp.google);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      c.read(mapsAppProvider.notifier).state = MapsApp.apple;
      expect(prefs.getString('directions_maps_app'), 'apple');
      final again = ProviderContainer();
      addTearDown(again.dispose);
      expect(again.read(mapsAppProvider), MapsApp.apple);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('directions sheet', () {
    testWidgets('on the map: rows draw here, buttons hand off', (tester) async {
      await useMockPrefs();
      DirectionsChoice? got;
      await pumpVoyza(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => got = await showDirectionsSheet(context,
                place: _stop('Kodai-ji'),
                previous: _stop('Yasaka'),
                otherStops: true,
                onMap: true,
                meLine: 'About 430 m away'),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('To Kodai-ji'), findsOneWidget);
      expect(find.text('About 430 m away'), findsOneWidget);
      expect(find.text('Yasaka'), findsOneWidget);
      expect(find.text('From another stop'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('directions-from-previous')));
      await tester.pumpAndSettle();
      expect(got?.from, DirectionsFrom.previous);
      expect(got?.app, isNull, reason: 'drawn in the app first');

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('maps-handoff-google')));
      await tester.pumpAndSettle();
      expect(got?.from, DirectionsFrom.me);
      expect(got?.app, MapsApp.google);
    });

    testWidgets('off the map: the previous stop hands off straight away',
        (tester) async {
      await useMockPrefs();
      DirectionsChoice? got;
      await pumpVoyza(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => got = await showDirectionsSheet(context,
                place: _stop('Kodai-ji'),
                previous: _stop('Yasaka'),
                otherStops: true,
                onMap: false),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('From my location'), findsNothing);
      expect(find.text('From another stop'), findsNothing);
      expect(find.text('Yasaka · in Google Maps'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('directions-from-previous')));
      await tester.pumpAndSettle();
      expect(got?.from, DirectionsFrom.previous);
      expect(got?.app, MapsApp.google);
    });

    testWidgets('another country: from my location is off', (tester) async {
      await useMockPrefs();
      await pumpVoyza(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDirectionsSheet(context,
                place: _stop('Kodai-ji'),
                otherStops: false,
                onMap: true,
                meEnabled: false,
                meLine: "You're in another country: use a maps app below"),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('directions-from-me')));
      await tester.pumpAndSettle();
      expect(find.text('To Kodai-ji'), findsOneWidget, reason: 'still open');
    });
  });
}
