import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/services/first_run_coordinator.dart';

void main() {
  test('tracking waits a session when consent was just asked', () {
    expect(
        FirstRunCoordinator.shouldAskTracking(
            adsMeasurement: true, hasTrip: true, consentShownThisSession: true),
        isFalse);
    expect(
        FirstRunCoordinator.shouldAskTracking(
            adsMeasurement: true,
            hasTrip: true,
            consentShownThisSession: false),
        isTrue);
    expect(
        FirstRunCoordinator.shouldAskTracking(
            adsMeasurement: true,
            hasTrip: false,
            consentShownThisSession: false),
        isFalse);
  });

  test('consent at startup only with a trip and a route made', () {
    bool ask({bool hasTrip = true, bool hasMadeRoute = true}) =>
        FirstRunCoordinator.shouldAskConsentAtStartup(
            hasTrip: hasTrip, hasMadeRoute: hasMadeRoute);
    expect(ask(), isTrue);
    expect(ask(hasMadeRoute: false), isFalse,
        reason: 'never on the way to the first route');
    expect(ask(hasTrip: false), isFalse);
  });

  test('the waiting consent comes after a route, once a session', () {
    expect(
        FirstRunCoordinator.shouldAskConsentAfterRoute(
            armed: true, alreadyAsked: false),
        isTrue);
    expect(
        FirstRunCoordinator.shouldAskConsentAfterRoute(
            armed: false, alreadyAsked: false),
        isFalse,
        reason: 'startup already asked');
    expect(
        FirstRunCoordinator.shouldAskConsentAfterRoute(
            armed: true, alreadyAsked: true),
        isFalse);
  });

  test('reset clears the session facts', () {
    final c = FirstRunCoordinator.instance
      ..consentShown = true
      ..consentArmedForFirstTrip = true
      ..firstTripConsentAsked = true
      ..reset();
    expect(c.consentShown, isFalse);
    expect(c.consentArmedForFirstTrip, isFalse);
    expect(c.firstTripConsentAsked, isFalse);
  });
}
