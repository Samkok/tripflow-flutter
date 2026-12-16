import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/screens/forgot_password_screen.dart';
import 'package:voyza/screens/login_screen.dart';
import 'package:voyza/screens/signup_screen.dart';
import 'package:voyza/services/social_auth_service.dart';
import 'package:voyza/widgets/auth_layout.dart';

import '../helpers/pump.dart';

/// A page that opens an account screen, like Settings or the "Save your
/// trips" card do.
class _Opener extends StatelessWidget {
  const _Opener(this.screen);

  final Widget screen;

  @override
  Widget build(BuildContext context) => Center(
        child: TextButton(
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => screen)),
          child: const Text('open'),
        ),
      );
}

Future<void> _open(WidgetTester tester, Widget screen) async {
  // Real glyph widths: the test font's square glyphs overflow the rows.
  await tester.runAsync(loadAppFonts);
  await useMockPrefs();
  SocialAuthService.debugGoogleAvailable = false;
  SocialAuthService.debugAppleAvailable = false;
  addTearDown(() {
    SocialAuthService.debugGoogleAvailable = null;
    SocialAuthService.debugAppleAvailable = null;
  });
  await pumpVoyza(tester, _Opener(screen));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _switchTo(WidgetTester tester, AuthMode mode) async {
  await tester.tap(find.byKey(Key('auth-switch-${mode.name}')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Create account opened from elsewhere switches to Sign in',
      (tester) async {
    await _open(tester, const SignupScreen());
    expect(find.text('CREATE YOUR ACCOUNT'), findsOneWidget);

    await _switchTo(tester, AuthMode.signIn);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(SignupScreen), findsNothing);
    expect(find.text('WELCOME BACK'), findsOneWidget);

    // What opened it is still underneath: closing goes back there.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
  });

  testWidgets('switching back and forth never stacks the screens',
      (tester) async {
    await _open(tester, const LoginScreen());
    for (var i = 0; i < 3; i++) {
      await _switchTo(tester, AuthMode.signUp);
      expect(find.byType(SignupScreen), findsOneWidget);
      expect(find.byType(LoginScreen, skipOffstage: false), findsNothing);
      await _switchTo(tester, AuthMode.signIn);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(SignupScreen, skipOffstage: false), findsNothing);
    }
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('Forgot password → Create an account replaces both screens',
      (tester) async {
    await _open(tester, const LoginScreen());
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);

    // The same switch the forgot-password page's link uses.
    AuthRoutes.switchTo(
        tester.element(find.byType(ForgotPasswordScreen)), AuthMode.signUp);
    await tester.pumpAndSettle();
    expect(find.byType(SignupScreen), findsOneWidget);
    expect(find.byType(LoginScreen, skipOffstage: false), findsNothing);
    expect(
        find.byType(ForgotPasswordScreen, skipOffstage: false), findsNothing);
  });

  testWidgets('Create account without the Terms ticked points at the box',
      (tester) async {
    await _open(tester, const SignupScreen());
    const hint = 'Tick the box to agree to the Terms and continue.';
    expect(find.text(hint), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('auth-submit')));
    await tester.tap(find.byKey(const Key('auth-submit')));
    await tester.pump();
    expect(find.text(hint), findsOneWidget);

    // Ticking it clears the hint.
    final box = find.descendant(
        of: find.byKey(const Key('signup-terms')),
        matching: find.byType(Checkbox));
    await tester.ensureVisible(box);
    await tester.pumpAndSettle();
    await tester.tap(box);
    await tester.pump();
    expect(find.text(hint), findsNothing);
  });
}
