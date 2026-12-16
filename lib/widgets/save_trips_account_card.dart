import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;

import '../core/lines.dart';
import '../providers/auth_provider.dart';
import '../providers/user_trip_provider.dart';
import '../screens/login_screen.dart';
import '../screens/signup_screen.dart';

/// "Keep your trips safe": the soft ask that replaced the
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

    // A pale band in the Lines look, above the list (board App-01), in
    // the You tab's words for the same ask.
    final p = LinesPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        key: const Key('save-trips-account-row'),
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 14),
        decoration: BoxDecoration(
          color: p.pale,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('ON THIS PHONE ONLY',
                      style: LinesType.eyebrow(p.actionText, size: 12)),
                  const SizedBox(height: 2),
                  Text('KEEP YOUR TRIPS SAFE',
                      style: LinesType.heading(p.ink, size: 22)),
                  const SizedBox(height: 2),
                  Text(
                    'An account backs them up and opens them on any phone.',
                    style: LinesType.body(p.quiet, size: 13)
                        .copyWith(height: 18 / 13),
                  ),
                  const SizedBox(height: 12),
                  // Wraps under a large text size rather than overflowing.
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton(
                        key: const Key('save-trips-create'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          textStyle: LinesType.button(p.onAction, size: 16),
                        ),
                        onPressed: () => _push(const SignupScreen()),
                        child: const Text('CREATE ACCOUNT'),
                      ),
                      TextButton(
                        key: const Key('save-trips-sign-in'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: () => _push(const LoginScreen()),
                        child: Text(
                          'SIGN IN',
                          style: LinesType.button(p.ink, size: 16).copyWith(
                            decoration: TextDecoration.underline,
                            decorationColor: p.ink,
                          ),
                        ),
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
              icon: Icon(Icons.close_rounded, size: 20, color: p.ink),
            ),
          ],
        ),
      ),
    );
  }
}
