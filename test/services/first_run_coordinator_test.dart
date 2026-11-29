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

  test('the first-trip consent fires once, on empty → non-empty, when armed',
      () {
    bool ask(
            {bool armed = true,
            bool wasEmpty = true,
            bool isNonEmpty = true,
            bool alreadyAsked = false}) =>
        FirstRunCoordinator.shouldAskConsentOnTrips(
            armed: armed,
            wasEmpty: wasEmpty,
            isNonEmpty: isNonEmpty,
            alreadyAsked: alreadyAsked);
    expect(ask(), isTrue);
    expect(ask(armed: false), isFalse, reason: 'startup already asked');
    expect(ask(wasEmpty: false), isFalse, reason: 'not the first trip');
    expect(ask(isNonEmpty: false), isFalse);
    expect(ask(alreadyAsked: true), isFalse);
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
