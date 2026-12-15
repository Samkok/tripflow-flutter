import 'package:flutter/foundation.dart';

/// Who goes first on a fresh install, decided in one place.
///
/// Fresh guest: nothing at startup; the consent/notice only after the
/// first route, once its result card is answered (flow plan 4.3 and 4.4:
/// no dialog before the first route); no automatic location prompt and no
/// tracking question in a session that showed consent. Installs with a
/// trip and a route made: consent at startup if still pending, then (ads
/// builds) the tracking question, as before.
///
/// The decisions are pure functions; the session facts live on
/// [instance] and are set by whoever showed the thing.
class FirstRunCoordinator {
  FirstRunCoordinator._();
  static final instance = FirstRunCoordinator._();

  /// The consent/notice was shown this session. The map then asks for
  /// location only when the user taps My location.
  bool consentShown = false;

  /// Startup found no route made yet: the consent/notice waits for the
  /// first route.
  bool consentArmedForFirstTrip = false;

  /// The first-trip consent ran (or is running) this session.
  bool firstTripConsentAsked = false;

  @visibleForTesting
  void reset() {
    consentShown = false;
    consentArmedForFirstTrip = false;
    firstTripConsentAsked = false;
  }

  /// Apple's tracking question: ads builds, a trip and a route made (flow
  /// plan 4.4: no dialog before the first route, and never ahead of the
  /// privacy notice that waits for that route), and never in the same
  /// session as the consent prompt.
  static bool shouldAskTracking({
    required bool adsMeasurement,
    required bool hasTrip,
    required bool hasMadeRoute,
    required bool consentShownThisSession,
  }) {
    return adsMeasurement &&
        hasTrip &&
        hasMadeRoute &&
        !consentShownThisSession;
  }

  /// Whether the map may ask for location on its own (the OS dialog). Not
  /// in a session that showed the consent prompt, and not before the
  /// first route (flow plan 4.4: no dialog on the way to it; a place
  /// search would otherwise ask mid-typing). "My location" always asks.
  bool get mayPromptLocation => !consentShown && !consentArmedForFirstTrip;

  /// Startup's choice for the consent/notice (flow plan 4.3: never on the
  /// way to the first route). With a trip AND a route made it is asked at
  /// startup; otherwise it waits for the first route.
  static bool shouldAskConsentAtStartup({
    required bool hasTrip,
    required bool hasMadeRoute,
  }) {
    return hasTrip && hasMadeRoute;
  }

  /// After a route: the consent/notice that startup left waiting, once a
  /// session.
  static bool shouldAskConsentAfterRoute({
    required bool armed,
    required bool alreadyAsked,
  }) {
    return armed && !alreadyAsked;
  }
}
