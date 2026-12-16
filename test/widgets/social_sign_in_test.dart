import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/social_auth_config.dart';
import 'package:voyza/services/auth_service.dart';
import 'package:voyza/services/social_auth_service.dart';
import 'package:voyza/widgets/google_logo.dart';
import 'package:voyza/widgets/social_sign_in_buttons.dart';

import '../helpers/pump.dart';

void main() {
  test('the Google mark parses into four shapes inside its 48×48 box', () {
    const red = 'M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 '
        '0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 '
        '24 9.5z';
    final b = parseSvgPath(red).getBounds();
    expect(b.left, closeTo(2.56, 0.01));
    expect(b.top, closeTo(0, 0.01));
    expect(b.right, closeTo(40.06, 0.01), reason: '33.21 + 6.85');
    expect(b.bottom, closeTo(19.41, 0.01), reason: '13.22 + 6.19');

    // Relative + shorthand curves (s) and implicit repeats.
    const yellow = 'M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59'
        'l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-'
        '6.19z';
    final y = parseSvgPath(yellow).getBounds();
    expect(y.left, closeTo(0, 0.01));
    expect(y.top, closeTo(13.22, 0.05));
    expect(y.bottom, closeTo(34.78, 0.05));

    // A stray number after Z must not hang the parser.
    expect(parseSvgPath('M0 0L1 1Z 5').getBounds().right, 1);
  });

  test('names: Apple first, then metadata, then a split full name', () {
    expect(
        socialNameParts(
            givenName: 'Ana',
            familyName: 'Silva',
            metadata: {'full_name': 'Someone Else'}),
        (first: 'Ana', last: 'Silva'));
    expect(
        socialNameParts(metadata: {
          'given_name': 'Kok',
          'family_name': 'Heng',
          'full_name': 'x y',
        }),
        (first: 'Kok', last: 'Heng'));
    expect(socialNameParts(metadata: {'full_name': 'Mary Ann Smith'}),
        (first: 'Mary', last: 'Ann Smith'));
    expect(socialNameParts(metadata: {'name': 'Cher'}),
        (first: 'Cher', last: null));
    expect(socialNameParts(givenName: '  ', metadata: null),
        (first: null, last: null));
  });

  test('the client IDs are set and Apple is on', () {
    expect(SocialAuthConfig.googleWebClientId,
        endsWith('.apps.googleusercontent.com'));
    expect(SocialAuthConfig.googleIosClientId,
        endsWith('.apps.googleusercontent.com'));
    expect(SocialAuthConfig.googleWebClientId,
        isNot(SocialAuthConfig.googleIosClientId));
    expect(SocialAuthConfig.appleEnabled, isTrue);

    // Google's iOS SDK refuses to start without the reversed client ID as a
    // URL scheme; Apple needs the entitlement.
    final id = SocialAuthConfig.googleIosClientId
        .replaceAll('.apps.googleusercontent.com', '');
    expect(File('ios/Runner/Info.plist').readAsStringSync(),
        contains('<string>com.googleusercontent.apps.$id</string>'));
    expect(File('ios/Runner/Runner.entitlements').readAsStringSync(),
        contains('com.apple.developer.applesignin'));
  });

  test('providers are read from app_metadata', () {
    expect(SocialAuthService.providersOf(null), isEmpty);
  });

  testWidgets('renders nothing where no provider is available', (tester) async {
    SocialAuthService.debugGoogleAvailable = false;
    SocialAuthService.debugAppleAvailable = false;
    addTearDown(() {
      SocialAuthService.debugGoogleAvailable = null;
      SocialAuthService.debugAppleAvailable = null;
    });
    await useMockPrefs();
    await pumpVoyza(
      tester,
      SocialSignInButtons(source: 'login', onSignedIn: (_) {}),
    );
    expect(SocialSignInButtons.anyAvailable, isFalse);
    expect(find.text('CONTINUE WITH GOOGLE'), findsNothing);
    expect(find.text('or use your email'), findsNothing);
  });

  testWidgets('the Google button shows the mark and the branded label',
      (tester) async {
    var taps = 0;
    await useMockPrefs();
    await pumpVoyza(
      tester,
      Padding(
        padding: const EdgeInsets.all(24),
        child: GoogleSignInButton(onPressed: () => taps++),
      ),
    );
    expect(find.byType(GoogleLogo), findsOneWidget);
    expect(find.text('CONTINUE WITH GOOGLE'), findsOneWidget);
    await tester.tap(find.byKey(const Key('continue-with-google')));
    expect(taps, 1);
  });
}
