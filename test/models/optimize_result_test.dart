import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/optimize_result.dart';

OptimizeResult _result({
  Duration travel = const Duration(minutes: 61),
  Duration? yours = const Duration(minutes: 79),
  bool sameOrder = false,
  bool aroundHolds = false,
}) =>
    OptimizeResult(
      tripId: 't',
      day: DateTime(2027, 4, 10),
      screen: 'map',
      savedOrder: const ['a', 'b', 'c'],
      routeKey: 'k',
      yourOrder: const ['a', 'c', 'b'],
      travel: travel,
      distanceMeters: 18600,
      yourTravel: yours,
      yourDistanceMeters: yours == null ? null : 25100,
      sameOrder: sameOrder,
      aroundHolds: aroundHolds,
    );

void main() {
  test('a shorter route says how much it saves against your order', () {
    final r = _result();
    expect(r.hasComparison, isTrue);
    expect(r.saved, const Duration(minutes: 18));
    expect(r.yoursIsQuicker, isFalse);
    expect(r.headline, 'Saves 18 min compared with your order');
    expect(_result(yours: const Duration(minutes: 126)).headline,
        'Saves 1 h 5 min compared with your order');
  });

  test('an order that was already right is not sold as a saving', () {
    final r = _result(sameOrder: true);
    expect(r.hasComparison, isFalse);
    expect(r.saved, Duration.zero);
    expect(r.headline, 'Your order is already the best route');
  });

  test('your own order can win, and the card says so', () {
    final r = _result(
        travel: const Duration(minutes: 70),
        yours: const Duration(minutes: 64));
    expect(r.yoursIsQuicker, isTrue);
    expect(r.saved, Duration.zero, reason: 'never a negative saving');
    expect(r.headline, 'Your order is quicker');
    expect(
        _result(
                travel: const Duration(minutes: 64, seconds: 30),
                yours: const Duration(minutes: 64))
            .headline,
        'About the same as your order');
  });

  test('without your route the card shows the new one alone', () {
    final r = _result(yours: null);
    expect(r.hasComparison, isFalse);
    expect(r.saved, Duration.zero);
    expect(r.headline, 'New route ready');
  });

  // Flow plan, step 4: an order that breaks the held stops is not set
  // against the new route.
  test('around held stops the card says so', () {
    expect(_result(yours: null, aroundHolds: true).headline,
        'Planned around your held stops');
    expect(_result(sameOrder: true, aroundHolds: true).headline,
        'Your order already fits your held stops');
    expect(_result(aroundHolds: true).headline,
        'Saves 18 min compared with your order');
  });

  test('distances read in metres, then kilometres', () {
    expect(formatRouteDistance(850), '850 m');
    expect(formatRouteDistance(18600), '18.6 km');
  });
}
