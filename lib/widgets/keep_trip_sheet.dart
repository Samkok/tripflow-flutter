import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../core/theme.dart';
import '../screens/signup_screen.dart';
import '../services/analytics_service.dart';
import 'social_sign_in_buttons.dart';

/// Set once the sheet has been shown on this phone: it never comes back.
const keepTripSheetShownKey = 'keep_trip_sheet_shown_v1';

/// Whether "Keep this trip" was already shown on this phone.
Future<bool> keepTripSheetShown() async =>
    (await SharedPreferences.getInstance()).getBool(keepTripSheetShownKey) ??
    false;

Future<void> markKeepTripSheetShown() async =>
    (await SharedPreferences.getInstance())
        .setBool(keepTripSheetShownKey, true);

/// When a signed-out person's trip reaches three places: no sheet yet, the
/// trip known, and at least three places in it after a place was added.
bool shouldOfferKeepTrip({
  required bool signedIn,
  required bool alreadyShown,
  required int placesBefore,
  required int placesNow,
}) =>
    !signedIn && !alreadyShown && placesNow >= 3 && placesNow > placesBefore;

/// "Keep this trip" (Lines board "B · keep this trip"): offered once per
/// phone to someone signed out whose trip has reached three places. An
/// account keeps the trip if the phone is lost and lets friends plan it.
Future<void> showKeepTripSheet(
  BuildContext context, {
  required String tripName,
  required int places,
}) {
  AppHaptics.tick();
  AnalyticsService.instance.keepTripOffered(places);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => KeepTripSheet(tripName: tripName, places: places),
  );
}

class KeepTripSheet extends StatelessWidget {
  const KeepTripSheet({
    super.key,
    required this.tripName,
    required this.places,
  });

  final String tripName;
  final int places;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final name = tripName.trim();
    final count = '$places ${places == 1 ? 'place' : 'places'}';

    void notNow() {
      AnalyticsService.instance.keepTripAnswered('not_now');
      Navigator.of(context).pop();
    }

    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.rule,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$count in $name'.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.eyebrow(p.actionText),
                    ),
                  ),
                  Transform.translate(
                    offset: const Offset(10, 0),
                    child: IconButton(
                      key: const ValueKey('keep-trip-close'),
                      tooltip: 'Not now',
                      onPressed: notNow,
                      icon: Icon(Icons.close_rounded, size: 24, color: p.ink),
                    ),
                  ),
                ],
              ),
              Text(
                'KEEP THIS TRIP',
                key: const ValueKey('keep-trip-title'),
                style: LinesType.title(p.ink, size: 40).copyWith(height: 0.95),
              ),
              const SizedBox(height: 10),
              Text(
                'It lives only on this phone for now. An account keeps it '
                'safe if you lose or change your phone, and lets friends '
                'plan it with you.',
                style: LinesType.body(p.quiet, size: 15).copyWith(height: 1.4),
              ),
              const SizedBox(height: 12),
              _TripBox(name: name, count: count),
              const SizedBox(height: 14),
              if (SocialSignInButtons.anyAvailable) ...[
                SocialSignInButtons(
                  source: 'keep_trip',
                  onSignedIn: (_) {
                    if (context.mounted) Navigator.of(context).pop();
                  },
                ),
                const SizedBox(height: 10),
              ],
              _EmailButton(
                onPressed: () {
                  AnalyticsService.instance.keepTripAnswered('email');
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  navigator.push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SignupScreen(),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  key: const ValueKey('keep-trip-not-now'),
                  onPressed: notNow,
                  child: Text(
                    'NOT NOW',
                    style: LinesType.button(p.ink, size: 17).copyWith(
                      decoration: TextDecoration.underline,
                      decorationColor: p.ink,
                      decorationThickness: 2,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The trip as a pale box: its name, "3 places", and a short line of
/// stops.
class _TripBox extends StatelessWidget {
  const _TripBox({required this.name, required this.count});

  final String name;
  final String count;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: p.pale,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.heading(p.ink, size: 20),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: p.action,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  count.toUpperCase(),
                  style: LinesType.eyebrow(p.onAction, size: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 28,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  left: 7,
                  right: 7,
                  child: Container(height: 4, color: p.actionLine),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: p.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: p.actionLine, width: 3),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmailButton extends StatelessWidget {
  const _EmailButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: p.ink, width: 2),
    );
    return Material(
      color: p.surface,
      shape: shape,
      child: InkWell(
        key: const ValueKey('keep-trip-email'),
        customBorder: shape,
        onTap: onPressed,
        child: SizedBox(
          height: 52,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.mail_outline_rounded, size: 20, color: p.ink),
              const SizedBox(width: 10),
              Text(
                'Continue with email',
                style: LinesType.body(p.ink, size: 16, weight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
