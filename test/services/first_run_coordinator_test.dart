import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/services/first_run_coordinator.dart';

void main() {
  test('tracking waits a session when consent was just asked', () {
    expect(
        FirstRunCoordinator.shouldAskTracking(
            adsMeasurement: true,
            hasTrip: true,
            hasMadeRoute: true,
            consentShownThisSession: true),
        isFalse);
    expect(
        FirstRunCoordinator.shouldAskTracking(
            adsMeasurement: true,
            hasTrip: true,
            hasMadeRoute: true,
            consentShownThisSession: false),
        isTrue);
    expect(
        FirstRunCoordinator.shouldAskTracking(
            adsMeasurement: true,
            hasTrip: true,
            hasMadeRoute: false,
            consentShownThisSession: false),
        isFalse,
        reason: 'never before the first route or ahead of the notice');
    expect(
        FirstRunCoordinator.shouldAskTracking(
            adsMeasurement: true,
            hasTrip: false,
            hasMadeRoute: true,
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

  test('the map asks for location on its own only after the first route', () {
    final run = FirstRunCoordinator.instance..reset();
    expect(run.mayPromptLocation, isTrue);
    run.consentArmedForFirstTrip = true;
    expect(run.mayPromptLocation, isFalse,
        reason: 'no route yet: a search must not pop the OS dialog');
    run
      ..consentArmedForFirstTrip = false
      ..consentShown = true;
    expect(run.mayPromptLocation, isFalse);
    run.reset();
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
