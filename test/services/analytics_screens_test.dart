import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/screens/paywall_screen.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/test_traffic_service.dart';

void main() {
  final fired = <(String, Map<String, Object>?)>[];
  final a = AnalyticsService.instance;

  setUp(() {
    fired.clear();
    a.debugResetScreens();
    TestTrafficService.instance.debugSet();
    AnalyticsService.debugOnFire = (name, params) => fired.add((name, params));
  });
  tearDown(() {
    AnalyticsService.debugOnFire = null;
    TestTrafficService.instance.debugSet();
    a.debugResetScreens();
  });

  List<String?> screens() => [
        for (final f in fired)
          if (f.$1 == 'screen_view') f.$2?['screen_name'] as String?
      ];

  test('tabs, screens and sheets name themselves; leaving re-reports below',
      () {
    a.tab('trips');
    a.enter('trip');
    a.enter('add_place');
    a.leave('add_place');
    a.leave('trip');
    a.tab('map');
    expect(screens(), ['trips', 'trip', 'add_place', 'trip', 'trips', 'map']);
    expect(a.currentScreen, 'map');
  });

  test('a tab switch under an open screen is not reported until it closes', () {
    a.tab('trips');
    a.enter('paywall');
    a.tab('map');
    a.leave('paywall');
    expect(screens(), ['trips', 'paywall', 'map']);
  });

  test('error_shown says where, never what', () {
    a.tab('map');
    a.enter('plan');
    a.errorShown();
    final error = fired.lastWhere((f) => f.$1 == 'error_shown');
    expect(error.$2, {'screen': 'plan'});
  });

  test('test devices label every event as internal traffic', () {
    TestTrafficService.instance.debugSet(detected: true);
    a.paywallClosed('place_limit', 4);
    a.tab('trips');
    expect(fired.first.$2, {
      'source': 'place_limit',
      'seconds': 4,
      'traffic_type': 'internal',
    });
    expect(fired.last.$2?['traffic_type'], 'internal');
  });

  test('real devices send no traffic_type', () {
    a.purchaseFailed('first_optimize', 'voyza_yearly', 'storeProblemError');
    expect(fired.single.$2, {
      'source': 'first_optimize',
      'product': 'voyza_yearly',
      'code': 'storeProblemError',
    });
  });

  test('paywall triggers report under the names paywall_viewed uses', () {
    expect(PaywallTrigger.placeLimit.analyticsSource, 'place_limit');
    expect(PaywallTrigger.autoPlan.analyticsSource, 'auto_plan');
    expect(PaywallTrigger.firstOptimize.analyticsSource, 'first_optimize');
  });
}
