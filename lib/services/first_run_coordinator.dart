import 'package:flutter/foundation.dart';

/// Who goes first on a fresh install, decided in one place.
///
/// Fresh guest: nothing at startup; the consent/notice only once a trip
/// exists (~0.6 s after the list turns non-empty); no automatic location
/// prompt and no tracking question in a session that showed consent.
/// Existing installs with a trip: consent if still pending, then (ads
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

  /// Startup found no trip: the consent/notice waits for the first one.
  bool consentArmedForFirstTrip = false;

  /// The first-trip consent ran (or is running) this session.
  bool firstTripConsentAsked = false;

  @visibleForTesting
  void reset() {
    consentShown = false;
    consentArmedForFirstTrip = false;
    firstTripConsentAsked = false;
  }

  /// Apple's tracking question: ads builds, a trip, and never in the same
  /// session as the consent prompt.
  static bool shouldAskTracking({
    required bool adsMeasurement,
    required bool hasTrip,
    required bool consentShownThisSession,
  }) {
    return adsMeasurement && hasTrip && !consentShownThisSession;
  }

  /// The consent/notice on the trips list: only when startup armed it (no
  /// trip then), the list just went from empty to non-empty, and it has not
  /// run this session.
  static bool shouldAskConsentOnTrips({
    required bool armed,
    required bool wasEmpty,
    required bool isNonEmpty,
    required bool alreadyAsked,
  }) {
    return armed && wasEmpty && isNonEmpty && !alreadyAsked;
  }
}
