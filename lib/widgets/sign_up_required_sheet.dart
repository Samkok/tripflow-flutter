import 'package:flutter/material.dart';

import '../core/lines.dart';
import '../screens/login_screen.dart';
import '../screens/signup_screen.dart';
import 'lines_kit.dart';
import 'social_sign_in_buttons.dart';

/// The sheet a guest gets on a feature that needs an account (inviting
/// travel buddies, sending a copy, a trip code, a referral). Says WHY in
/// a line, then the same ways in as the Keep this trip sheet: Apple,
/// Google, email, or "I have an account".
///
/// Pass a feature-specific [title] and [message] so the ask always names
/// what the account unlocks, never a bare "login required". [icon] marks
/// the eyebrow.
Future<void> showSignUpRequiredSheet(
  BuildContext context, {
  required String title,
  required String message,
  IconData icon = Icons.lock_outline_rounded,
  String eyebrow = 'Free account',
}) {
  return showLinesSheet<void>(
    context,
    eyebrow: eyebrow,
    title: title,
    titleSize: 36,
    builder: (sheetContext) => SignUpRequiredBody(
      message: message,
      icon: icon,
    ),
  );
}

/// The body under the sheet's title; see [showSignUpRequiredSheet].
class SignUpRequiredBody extends StatelessWidget {
  const SignUpRequiredBody({
    super.key,
    required this.message,
    this.icon = Icons.lock_outline_rounded,
  });

  final String message;
  final IconData icon;

  void _push(BuildContext context, Widget screen) {
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, size: 20, color: p.actionText),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                key: const Key('sign-up-required-message'),
                style: LinesType.body(p.quiet, size: 15).copyWith(height: 1.4),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (SocialSignInButtons.anyAvailable) ...[
          SocialSignInButtons(
            source: 'sign_up_required',
            onSignedIn: (_) {
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
          const SizedBox(height: 10),
        ],
        LinesButton(
          key: const Key('sign-up-required-email'),
          label: 'Continue with email',
          icon: Icons.mail_outline_rounded,
          outlined: SocialSignInButtons.anyAvailable,
          height: 52,
          onPressed: () => _push(context, const SignupScreen()),
        ),
        const SizedBox(height: 6),
        Center(
          child: TextButton(
            key: const Key('sign-up-required-sign-in'),
            onPressed: () => _push(context, const LoginScreen()),
            child: Text(
              'I HAVE AN ACCOUNT · SIGN IN',
              style: LinesType.button(p.ink, size: 16).copyWith(
                decoration: TextDecoration.underline,
                decorationColor: p.ink,
                decorationThickness: 2,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
