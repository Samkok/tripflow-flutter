/// Sign in with Google / Apple: the public identifiers the app needs.
///
/// None of these are secrets. Google OAuth client IDs for installed apps are
/// embedded in every copy of an app and only work for the bundle / package
/// (and signing certificate) they are registered to, so they live here in
/// source rather than in .env (which Codemagic writes from its secrets).
///
/// Set up 2026-11-29 in the "voyza" Google Cloud project (Google Auth
/// Platform: web, iOS and three Android clients, one per signing key: Play
/// app signing, upload, debug) and in Supabase Auth (Google: these two
/// client IDs, nonce check on; Apple: client ID com.superiordev.voyza).
/// Apple also needs the Sign In with Apple capability on the App ID (on)
/// and ios/Runner/Runner.entitlements (com.apple.developer.applesignin).
abstract final class SocialAuthConfig {
  /// "Web application" OAuth client in the Google Cloud project. Android
  /// asks Google for ID tokens issued to it; Supabase's Google provider
  /// lists it under Client IDs.
  static const googleWebClientId =
      '210414534352-sq3hebk7qvkl8ote3c1ekrnl6ngf7cua.apps.googleusercontent.com';

  /// "iOS" OAuth client (bundle com.superiordev.voyza). Its reversed form
  /// (com.googleusercontent.apps.…) is a URL scheme in ios/Runner/Info.plist.
  static const googleIosClientId =
      '210414534352-jil6piesq8c66ha5rp3dti18reuabkl4.apps.googleusercontent.com';

  /// Sign in with Apple (iOS only).
  static const appleEnabled = true;

  static bool get googleConfigured =>
      googleWebClientId.isNotEmpty && googleIosClientId.isNotEmpty;
}
