import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/utils/zone_utils.dart';
import 'package:voyza/widgets/area_card_sheet.dart';

import '../helpers/pump.dart';

LocationModel _place(String id, double lat, double lng, {bool toSort = false}) {
  final day = DateTime(2026, 4, 16);
  return LocationModel(
    id: id,
    name: id,
    address: '',
    coordinates: LatLng(lat, lng),
    addedAt: day,
    scheduledDate: toSort ? null : day,
  );
}

void main() {
  // Gion, Kyoto: three places a few hundred metres apart, and one across
  // town (Kinkaku-ji) that stays on its own.
  final yasaka = _place('Yasaka Shrine', 35.0037, 135.7788);
  final kodaiji = _place('Kodai-ji', 35.0006, 135.7810);
  final kennin = _place('Kennin-ji', 35.0007, 135.7735);
  final kinkaku = _place('Kinkaku-ji', 35.0394, 135.7292);

  group('areas', () {
    test('groups the close places and leaves a lone one out', () {
      final areas =
          ZoneUtils.areasFor([yasaka, kodaiji, kennin, kinkaku], 1000);
      expect(areas, hasLength(1));
      expect(areas.single.places.map((p) => p.id),
          unorderedEquals(['Yasaka Shrine', 'Kodai-ji', 'Kennin-ji']));
    });

    test('a walk across: straight line plus a third, 80 m a minute', () {
      final area = ZoneUtils.areasFor([yasaka, kodaiji, kennin], 1000).single;
      // Kodai-ji to Kennin-ji is the widest pair, about 690 m.
      expect(area.acrossMeters, closeTo(690, 30));
      expect(area.walkMinutesAcross, 11);
      expect(areaSummaryLine(area), '3 places · about 11 min walk across');
    });

    test('named by the place nearest its middle', () {
      final area = ZoneUtils.areasFor([yasaka, kodaiji, kennin], 1000).single;
      expect(area.middlePlace.id, 'Yasaka Shrine');
    });

    test('the circle carries the tap only when asked', () {
      final area = ZoneUtils.areasFor([yasaka, kodaiji], 1000).single;
      expect(ZoneUtils.circleFor(area).consumeTapEvents, isFalse);
      var tapped = 0;
      final circle = ZoneUtils.circleFor(area, onTap: () => tapped++);
      expect(circle.consumeTapEvents, isTrue);
      circle.onTap!();
      expect(tapped, 1);
    });

    test('a smaller distance splits the area', () {
      expect(ZoneUtils.areasFor([yasaka, kodaiji, kennin], 100), isEmpty);
    });
  });

  group('area card', () {
    testWidgets('planned places: find more, no day button', (tester) async {
      await useMockPrefs();
      final area = ZoneUtils.areasFor([yasaka, kodaiji, kennin], 1000).single;
      await pumpVoyza(tester, AreaCardSheet(area: area, trip: null));
      await tester.pumpAndSettle();
      expect(find.text('Around Yasaka Shrine'), findsOneWidget);
      expect(find.text('3 places · about 11 min walk across'), findsOneWidget);
      expect(find.byKey(const ValueKey('area-card-find-more')), findsOneWidget);
      expect(find.byKey(const ValueKey('area-card-one-day')), findsNothing);
    });

    testWidgets('places to sort: put them on one day', (tester) async {
      await useMockPrefs();
      final area = ZoneUtils.areasFor([
        yasaka,
        _place('Kodai-ji', 35.0006, 135.7810, toSort: true),
        _place('Kennin-ji', 35.0007, 135.7735, toSort: true),
      ], 1000)
          .single;
      await pumpVoyza(tester, AreaCardSheet(area: area, trip: null));
      await tester.pumpAndSettle();
      expect(find.text('Put the 2 to sort on one day'), findsOneWidget);
      expect(find.text('To sort'), findsNWidgets(2));
    });
  });
}
