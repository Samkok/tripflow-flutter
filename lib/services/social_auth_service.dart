import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/social_auth_config.dart';
import 'apple_token_service.dart';
import 'supabase_service.dart';

enum SocialProvider { google, apple }

extension SocialProviderLabel on SocialProvider {
  String get label => switch (this) {
        SocialProvider.google => 'Google',
        SocialProvider.apple => 'Apple',
      };
}

/// The person closed the Google / Apple sheet. Not an error: show nothing.
class SocialSignInCancelled implements Exception {
  const SocialSignInCancelled();
}

/// What a provider sign-in hands back: the Supabase user, plus the name
/// Apple shares only on the very first sign-in (Google's is already in
/// the user's metadata).
typedef SocialSignInResult = ({
  User user,
  String? givenName,
  String? familyName
});

/// Native Google / Apple sheets → a Supabase session from the provider's
/// ID token (`signInWithIdToken`). Both requests carry a nonce: the SHA-256
/// goes to Google / Apple and comes back inside the ID token, the raw value
/// goes to Supabase, which checks the two match (so "Skip nonce checks"
/// stays off in the Supabase Google provider).
///
/// The rest of signing in (subscription, profile, push, guest data) is
/// AuthService.completeSocialSignIn.
class SocialAuthService {
  SocialAuthService._();
  static final instance = SocialAuthService._();

  SupabaseClient get _supabase => SupabaseService.instance.client;

  /// Google is offered once its client IDs are filled in (iOS needs its
  /// own; Android only the web one).
  /// Tests and renders: force a button on or off.
  @visibleForTesting
  static bool? debugGoogleAvailable, debugAppleAvailable;

  static bool get googleAvailable {
    if (debugGoogleAvailable != null) return debugGoogleAvailable!;
    if (kIsWeb) return false;
    if (SocialAuthConfig.googleWebClientId.isEmpty) return false;
    if (Platform.isAndroid) return true;
    return Platform.isIOS && SocialAuthConfig.googleIosClientId.isNotEmpty;
  }

  /// Apple on iOS only (App Store rule 4.8 asks for it next to Google).
  static bool get appleAvailable =>
      debugAppleAvailable ??
      (!kIsWeb && Platform.isIOS && SocialAuthConfig.appleEnabled);

  // google_sign_in 7 must be initialized exactly once per launch, and the
  // nonce is fixed there: one nonce per launch.
  Future<void>? _googleInit;
  String? _googleRawNonce;

  Future<void> _initGoogle() {
    return _googleInit ??= () async {
      final raw = _randomNonce();
      try {
        await GoogleSignIn.instance.initialize(
          clientId: Platform.isIOS ? SocialAuthConfig.googleIosClientId : null,
          serverClientId: SocialAuthConfig.googleWebClientId,
          nonce: _sha256(raw),
        );
        _googleRawNonce = raw;
      } catch (_) {
        _googleInit = null; // let the next tap try again
        rethrow;
      }
    }();
  }

  /// Google's account sheet, then a Supabase session.
  Future<SocialSignInResult> signInWithGoogle() async {
    await _initGoogle();
    final GoogleSignInAccount account;
    try {
      // Always the interactive sheet: a silently restored account can
      // carry an ID token minted with an older nonce.
      account = await GoogleSignIn.instance.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const SocialSignInCancelled();
      }
      rethrow;
    }

    final idToken = account.authentication.idToken;
    if (idToken == null) {
      throw const AuthException('Google did not return a sign-in token.');
    }

    // Supabase checks the access token only when the ID token carries an
    // at_hash claim. Ask without any UI; null is fine.
    String? accessToken;
    try {
      final authz = await account.authorizationClient
          .authorizationForScopes(const ['email', 'profile']);
      accessToken = authz?.accessToken;
    } catch (e) {
      debugPrint('SocialAuthService: no Google access token ($e)');
    }

    final response = await _supabase.auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: idToken,
      accessToken: accessToken,
      nonce: _googleRawNonce,
    );
    final user = response.user;
    if (user == null) {
      throw const AuthException('Could not sign in with Google.');
    }
    return (user: user, givenName: null, familyName: null);
  }

  /// Apple's sheet, then a Supabase session.
  Future<SocialSignInResult> signInWithApple() async {
    final raw = _randomNonce();
    final AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: const [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: _sha256(raw),
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        throw const SocialSignInCancelled();
      }
      rethrow;
    }

    final idToken = credential.identityToken;
    if (idToken == null) {
      throw const AuthException('Apple did not return a sign-in token.');
    }
    final response = await _supabase.auth.signInWithIdToken(
      provider: OAuthProvider.apple,
      idToken: idToken,
      nonce: raw,
    );
    final user = response.user;
    if (user == null) {
      throw const AuthException('Could not sign in with Apple.');
    }
    // So that deleting the account can revoke VoyZa at Apple: the server
    // swaps this one-time code for a token (AppleTokenService). In the
    // background: signing in never waits for it or fails because of it.
    unawaited(AppleTokenService.instance
        .storeAuthorizationCode(credential.authorizationCode));
    return (
      user: user,
      givenName: credential.givenName,
      familyName: credential.familyName,
    );
  }

  /// Apple's sheet without signing in, for a fresh authorization code
  /// (AuthService.confirmAppleBeforeDeletion). Null when the person closed
  /// it or Apple failed. Never throws.
  Future<String?> appleAuthorizationCode() async {
    try {
      final credential =
          await SignInWithApple.getAppleIDCredential(scopes: const []);
      return credential.authorizationCode;
    } catch (e) {
      debugPrint('SocialAuthService: no Apple authorization code ($e)');
      return null;
    }
  }

  Future<SocialSignInResult> signIn(SocialProvider provider) =>
      switch (provider) {
        SocialProvider.google => signInWithGoogle(),
        SocialProvider.apple => signInWithApple(),
      };

  /// On sign-out: forget the Google account on this device too, so the
  /// next "Continue with Google" offers the account list again. Never
  /// throws. (Apple keeps no session in the app.)
  Future<void> signOutOfProviders({required bool usedGoogle}) async {
    if (!usedGoogle || !googleAvailable) return;
    try {
      await _initGoogle();
      await GoogleSignIn.instance.signOut();
    } catch (e) {
      debugPrint('SocialAuthService: Google sign-out failed ($e)');
    }
  }

  /// Which providers the signed-in account can use (Supabase keeps the list
  /// in app_metadata). 'email' means it has a password.
  static List<String> providersOf(User? user) {
    final raw = user?.appMetadata['providers'];
    if (raw is List) return [for (final p in raw) p.toString()];
    final single = user?.appMetadata['provider'];
    return single == null ? const [] : [single.toString()];
  }

  static String _randomNonce([int length = 32]) {
    const chars =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final random = Random.secure();
    return List.generate(length, (_) => chars[random.nextInt(chars.length)])
        .join();
  }

  static String _sha256(String input) =>
      sha256.convert(utf8.encode(input)).toString();
}
