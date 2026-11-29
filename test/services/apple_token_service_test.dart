import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/services/apple_token_service.dart';
import 'package:voyza/services/social_auth_service.dart';
import 'package:voyza/widgets/delete_account_dialog.dart';

import '../helpers/pump.dart';

User _user({required String email, required List<String> providers}) => User(
      id: 'user-1',
      appMetadata: {'provider': providers.first, 'providers': providers},
      userMetadata: const {},
      aud: 'authenticated',
      email: email,
      createdAt: '2026-11-29T10:00:00Z',
    );

void main() {
  group('AppleTokenService.storeAuthorizationCode', () {
    test('sends the code to apple-token-store and reports the answer',
        () async {
      final calls = <(String, Map<String, dynamic>)>[];
      final ok = AppleTokenService(invoke: (fn, body) async {
        calls.add((fn, body));
        return {'ok': true};
      });
      expect(await ok.storeAuthorizationCode('code-123'), isTrue);
      expect(calls.single.$1, 'apple-token-store');
      expect(calls.single.$2, {'code': 'code-123'});

      final refused = AppleTokenService(
          invoke: (_, __) async => {'ok': false, 'reason': 'not_configured'});
      expect(await refused.storeAuthorizationCode('code-123'), isFalse);
    });

    test('never throws, and skips an empty code', () async {
      var called = false;
      final failing = AppleTokenService(invoke: (_, __) async {
        called = true;
        throw Exception('offline');
      });
      expect(await failing.storeAuthorizationCode('code-123'), isFalse);
      expect(called, isTrue);

      called = false;
      expect(await failing.storeAuthorizationCode(''), isFalse);
      expect(called, isFalse);
    });
  });

  test('isStored: true, false, and null when it cannot tell', () async {
    String? asked;
    expect(
        await AppleTokenService(rpc: (fn) async {
          asked = fn;
          return true;
        }).isStored(),
        isTrue);
    expect(asked, 'apple_token_stored');
    expect(
        await AppleTokenService(rpc: (_) async => false).isStored(), isFalse);
    expect(
        await AppleTokenService(rpc: (_) async => throw Exception('offline'))
            .isStored(),
        isNull);
  });

  test('asks for Apple only for an Apple account with no token on file', () {
    bool ask(List<String> providers, {bool apple = true, bool? stored}) =>
        AppleTokenService.shouldConfirmBeforeDeletion(
          providers: providers,
          appleAvailable: apple,
          stored: stored,
        );

    expect(ask(['apple'], stored: false), isTrue);
    expect(ask(['email', 'apple'], stored: false), isTrue);
    expect(ask(['apple'], stored: true), isFalse);
    expect(ask(['apple'], stored: null), isFalse); // could not tell
    expect(ask(['apple'], apple: false, stored: false), isFalse); // Android
    expect(ask(['google'], stored: false), isFalse);
    expect(ask(['email'], stored: false), isFalse);
  });

  test('providersOf reads Supabase app_metadata', () {
    expect(
        SocialAuthService.providersOf(
            _user(email: 'a@b.c', providers: ['email', 'apple'])),
        ['email', 'apple']);
  });

  group('DeleteAccountDialog confirmation', () {
    test('Hide My Email addresses confirm with DELETE', () {
      expect(
          DeleteAccountDialog.confirmationFor(
              'x7f9q2k4mz@privaterelay.appleid.com'),
          'DELETE');
      expect(
          DeleteAccountDialog.confirmationFor(
              'X7F9Q2K4MZ@PrivateRelay.AppleID.com'),
          'DELETE');
      expect(DeleteAccountDialog.confirmationFor('sam@example.com'),
          'sam@example.com');
    });

    Future<void> openStep2(WidgetTester tester, String email) async {
      // Real glyph widths: the test font's square glyphs overflow the
      // dialog's rows.
      await tester.runAsync(loadAppFonts);
      await useMockPrefs();
      await pumpVoyza(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<bool>(
              context: context,
              builder: (_) => const DeleteAccountDialog(),
            ),
            child: const Text('open'),
          ),
        ),
        overrides: [
          currentUserProvider
              .overrideWithValue(_user(email: email, providers: ['apple'])),
        ],
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    ElevatedButton deleteButton(WidgetTester tester) =>
        tester.widget(find.widgetWithText(ElevatedButton, 'Delete Account'));

    testWidgets('a relay address types DELETE instead of the address',
        (tester) async {
      await openStep2(tester, 'x7f9q2k4mz@privaterelay.appleid.com');
      expect(find.text('To confirm deletion, please type DELETE:'),
          findsOneWidget);
      expect(find.text('x7f9q2k4mz@privaterelay.appleid.com'), findsNothing);
      expect(deleteButton(tester).onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'delete');
      await tester.pump();
      expect(deleteButton(tester).onPressed, isNotNull);
    });

    testWidgets('an ordinary address still types the address', (tester) async {
      await openStep2(tester, 'sam@example.com');
      expect(find.text('To confirm deletion, please type your email address:'),
          findsOneWidget);
      await tester.enterText(find.byType(TextField), 'DELETE');
      await tester.pump();
      expect(deleteButton(tester).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'Sam@Example.com');
      await tester.pump();
      expect(deleteButton(tester).onPressed, isNotNull);
    });
  });
}
