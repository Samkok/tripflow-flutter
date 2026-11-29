import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/widgets/clear_route_button.dart';

import '../helpers/pump.dart';

void main() {
  testWidgets('the map Clear route button names itself and taps through',
      (tester) async {
    var taps = 0;
    await useMockPrefs();
    await pumpVoyza(
      tester,
      Center(child: ClearRouteButton(onPressed: () => taps++)),
    );
    expect(find.text('Clear route'), findsOneWidget);
    expect(find.bySemanticsLabel('Clear route'), findsOneWidget);

    await tester.tap(find.byKey(const Key('map-clear-route')));
    expect(taps, 1);
  });

  test('route_cleared says which kind of route was cleared', () {
    final fired = <(String, Map<String, Object>?)>[];
    AnalyticsService.debugOnFire = (n, p) => fired.add((n, p));
    addTearDown(() => AnalyticsService.debugOnFire = null);

    AnalyticsService.instance.routeCleared(preview: true);
    AnalyticsService.instance.routeCleared(preview: false);

    expect(fired.map((e) => e.$1), ['route_cleared', 'route_cleared']);
    expect(fired[0].$2?['kind'], 'point_to_point');
    expect(fired[1].$2?['kind'], 'day');
  });
}
