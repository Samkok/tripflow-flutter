import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;

import '../core/lines.dart';
import '../providers/auth_provider.dart';
import '../providers/user_trip_provider.dart';
import '../screens/login_screen.dart';
import '../screens/signup_screen.dart';

/// "Save your trips with an account": the soft ask that replaced the
/// Sign-up screen after onboarding. Guests only, once a trip exists,
/// dismissible for good. Truthful: local trips merge into the account at
/// sign-in (TripRepository.syncLocalTripsToAccount).
class SaveTripsAccountCard extends ConsumerStatefulWidget {
  const SaveTripsAccountCard({super.key});

  static const prefsKey = 'save_trips_card_dismissed_v1';

  @override
  ConsumerState<SaveTripsAccountCard> createState() =>
      _SaveTripsAccountCardState();
}

class _SaveTripsAccountCardState extends ConsumerState<SaveTripsAccountCard> {
  late bool _dismissed =
      SharedPrefsCache.maybeInstance?.getBool(SaveTripsAccountCard.prefsKey) ??
          false;

  Future<void> _dismiss() async {
    setState(() => _dismissed = true);
    final prefs =
        SharedPrefsCache.maybeInstance ?? await SharedPreferences.getInstance();
    await prefs.setBool(SaveTripsAccountCard.prefsKey, true);
  }

  void _push(Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();
    if (ref.watch(currentUserIdProvider) != null)
      return const SizedBox.shrink();
    final hasTrip = ref.watch(
        userTripsProvider.select((a) => a.valueOrNull?.isNotEmpty ?? false));
    if (!hasTrip) return const SizedBox.shrink();

    // A quiet row in the Lines look, above the list (board App-01).
    final p = LinesPalette.of(context);
    final link = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        key: const Key('save-trips-account-row'),
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 4),
        decoration: BoxDecoration(
          color: p.pale,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(Icons.cloud_upload_outlined, size: 22, color: p.ink),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Save your trips with an account',
                      style: LinesType.body(p.ink,
                          size: 15, weight: FontWeight.w600)),
                  Text('They stay on this phone until you do.',
                      style: LinesType.body(p.quiet, size: 13)),
                  // Wraps under a large text size rather than overflowing.
                  Wrap(
                    spacing: 12,
                    children: [
                      TextButton(
                        style: link,
                        onPressed: () => _push(const SignupScreen()),
                        child: Text('Create account',
                            style: LinesType.button(p.ink, size: 15)),
                      ),
                      TextButton(
                        style: link,
                        onPressed: () => _push(const LoginScreen()),
                        child: Text('Sign in',
                            style: LinesType.button(p.quiet, size: 15)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Dismiss',
              visualDensity: VisualDensity.compact,
              onPressed: _dismiss,
              icon: Icon(Icons.close_rounded, size: 18, color: p.quiet),
            ),
          ],
        ),
      ),
    );
  }
}
