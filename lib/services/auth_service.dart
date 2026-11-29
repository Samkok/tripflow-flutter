import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:voyza/repositories/location_repository.dart';
import 'package:voyza/repositories/trip_repository.dart';
import 'package:voyza/repositories/user_profile_repository.dart';
import 'package:voyza/services/email_otp_service.dart';
import 'package:voyza/services/supabase_service.dart';
import 'package:voyza/services/revenuecat_service.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/apple_token_service.dart';
import 'package:voyza/services/notification_service.dart';
import 'package:voyza/services/referral_service.dart';
import 'package:voyza/services/social_auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../models/saved_location.dart';

/// Raised by [AuthService.signUp] when the email is already in use by an
/// existing confirmed account. Supabase intentionally suppresses an
/// explicit "duplicate" error from `auth.signUp` to prevent email
/// enumeration — instead it returns a stub `User` with an empty
/// `identities` list. We detect that pattern and convert it into this
/// typed exception so the UI can surface a clear message and offer the
/// password-reset flow.
class EmailAlreadyRegisteredException implements Exception {
  final String email;
  const EmailAlreadyRegisteredException(this.email);

  @override
  String toString() =>
      'EmailAlreadyRegisteredException: $email is already registered';
}

class AuthService {
  final SupabaseClient _supabase = SupabaseService.instance.client;
  final LocationRepository _locationRepository;
  final UserProfileRepository _userProfileRepository;

  static const String _syncChoiceKey = 'sync_anonymous_locations_choice';
  static const String _rememberMeKey = 'remember_me';
  static const String _savedEmailKey = 'saved_email';

  /// SharedPreferences key holding the lowercase emails for which the
  /// user has already been prompted to save their password to the
  /// device's password manager. We can't ask the OS "is this credential
  /// already in Keychain / Google Password Manager?" from Flutter, so
  /// instead we remember per-email whether we've already shown our
  /// in-app save prompt — that way users don't get nagged on every
  /// sign-in.
  static const String _passwordSavePromptedEmailsKey =
      'password_save_prompted_emails';

  AuthService(this._locationRepository,
      [UserProfileRepository? userProfileRepository])
      : _userProfileRepository =
            userProfileRepository ?? UserProfileRepository();

  final TripRepository _tripRepository = TripRepository();

  /// Pre-auth counts of guest data on this device — the sync question is
  /// asked BEFORE authenticating, so it can't depend on a session.
  Future<({int trips, int places})> getLocalDataCounts() async {
    await _locationRepository.init();
    return (
      trips: await _tripRepository.getLocalTripCount(),
      places: await _locationRepository.getLocalLocationCount(),
    );
  }

  /// Records the sync decision taken before authentication. Consequences
  /// (upload or deletion) only run after a session exists.
  static Future<void> presetSyncChoice(bool choice) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_syncChoiceKey, choice);
  }

  User? get currentUser => _supabase.auth.currentUser;

  /// Returns how much guest data is waiting on this device (drives the
  /// "sync your trips & places?" prompt after sign-in).
  Future<({int trips, int places})> signIn(String email, String password,
      {void Function(String label, double progress)? onStage}) async {
    try {
      onStage?.call('Verifying your credentials…', 0.15);
      final response = await _supabase.auth
          .signInWithPassword(email: email, password: password);

      if (response.user != null) {
        onStage?.call('Linking your subscription…', 0.45);
        await _linkSubscription(response.user!.id);

        // Register device for push notifications (fire-and-forget). This is
        // the ONE place allowed to show the OS prompt — and only on the very
        // first sign-in (the service persists a "already asked" flag).
        onStage?.call('Setting up notifications…', 0.75);
        await _registerPushToken();

        onStage?.call('Almost there…', 0.92);
        // Count guest data before offering the sync
        return _localDataCounts();
      }
      return (trips: 0, places: 0);
    } catch (e) {
      rethrow;
    }
  }

  /// RevenueCat follows the signed-in account. Never throws: a RevenueCat
  /// failure must not fail the sign-in.
  Future<void> _linkSubscription(String userId, {String? displayName}) async {
    try {
      await RevenueCatService().login(userId);

      // Subscriber attributes: name only; this also removes an email
      // an older version stored (see RevenueCatService.setUserAttributes).
      await RevenueCatService().setUserAttributes(displayName: displayName);

      // Safety: an anonymous trial bought on this device gets restored onto
      // this account by login(). Record it (with the original RC id) so the
      // row exists immediately AND the webhook can map later anon-keyed
      // lifecycle events back to it — otherwise it could get stuck 'active'.
      try {
        final customerInfo = await RevenueCatService().getCustomerInfo();
        final entitlement = customerInfo.entitlements.active['premium'];
        if (entitlement != null) {
          await _userProfileRepository.syncTrialSubscription(
            userId: userId,
            productIdentifier: entitlement.productIdentifier,
            trialExpiresAt: entitlement.expirationDate != null
                ? DateTime.tryParse(entitlement.expirationDate!)
                : null,
            revenueCatAppUserId: customerInfo.originalAppUserId,
          );
          debugPrint('AuthService: ✅ Synced subscription on sign-in');
        }
      } catch (e) {
        debugPrint(
            'AuthService: ⚠️ Failed to sync subscription on sign-in (non-fatal): $e');
      }
    } catch (e) {
      debugPrint('Failed to link RevenueCat user: $e');
      // Don't fail the whole login if RevenueCat fails
    }
  }

  Future<void> _registerPushToken() async {
    try {
      await NotificationService().registerToken(allowPrompt: true);
    } catch (e) {
      debugPrint('AuthService: Failed to register push token: $e');
    }
  }

  Future<({int trips, int places})> _localDataCounts() async {
    await _locationRepository.init();
    final localLocationCount =
        await _locationRepository.getLocalLocationCount();
    final localTripCount = await _tripRepository.getLocalTripCount();
    return (trips: localTripCount, places: localLocationCount);
  }

  /// After a Google or Apple sign-in ([SocialAuthService]): the same steps
  /// as [signIn], plus the profile row and name a new account needs.
  ///
  /// The database creates the profile itself (and marks the address
  /// verified) when the provider vouched for the email — see migration
  /// 20261129090000_social_sign_in. This covers the rest: a provider that
  /// shared no verified email, and the name Apple gives only on the very
  /// first sign-in. Returns whether the account is brand new (for the
  /// signup event).
  Future<bool> completeSocialSignIn(
    User user,
    String provider, {
    String? givenName,
    String? familyName,
    void Function(String label, double progress)? onStage,
  }) async {
    final (:first, :last) = socialNameParts(
      givenName: givenName,
      familyName: familyName,
      metadata: user.userMetadata,
    );
    final displayName = [first, last].whereType<String>().join(' ');

    onStage?.call('Linking your subscription…', 0.45);
    await _linkSubscription(user.id,
        displayName: displayName.isEmpty ? null : displayName);

    onStage?.call('Preparing your account…', 0.6);
    final created = DateTime.tryParse(user.createdAt);
    final isNew = created != null &&
        DateTime.now().toUtc().difference(created.toUtc()) <
            const Duration(minutes: 5);
    try {
      final profile = await _userProfileRepository.getUserProfile(user.id);
      if (profile == null) {
        await _userProfileRepository.createUserProfile(
          userId: user.id,
          email: user.email ?? '',
          firstName: first,
          lastName: last,
        );
      } else if ((profile.firstName ?? '').isEmpty &&
          (first != null || last != null)) {
        await _userProfileRepository.updateProfileField(user.id, {
          if (first != null) 'first_name': first,
          if (last != null) 'last_name': last,
        });
      }
    } catch (e) {
      // Not fatal: the account works; the profile can be completed later.
      debugPrint('AuthService: social profile step failed: $e');
    }
    if (isNew) AnalyticsService.instance.signup(provider);

    onStage?.call('Setting up notifications…', 0.8);
    await _registerPushToken();
    onStage?.call('Almost there…', 0.92);
    return isNew;
  }

  /// Performs the sync of local locations to the cloud
  /// Also sets the sync choice flag to allow auto-sync in providers
  Future<void> syncLocalLocations() async {
    // Mark that user chose to sync
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_syncChoiceKey, true);

    // Trips FIRST: guest locations carry trip_id pointing at local trip
    // UUIDs, and the locations upload would violate the FK before the trip
    // rows exist. Same ids are kept, so the references just work.
    final userId = _supabase.auth.currentUser?.id;
    if (userId != null) {
      await _tripRepository.syncLocalTripsToAccount(userId);
    }

    await _locationRepository.syncOnLogin();
  }

  /// Sets the sync choice flag when user declines to sync.
  /// Also removes anonymous local locations from Hive so they don't appear
  /// on the authenticated user's map.
  Future<void> declineSync() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_syncChoiceKey, false);
    await _locationRepository.cleanUpAnonymousData();
    // Guest trips go with their locations — keeping them would resurface
    // orphaned trips the next time this device is signed out.
    await _tripRepository.clearLocalTrips();
  }

  /// Checks if user has chosen to sync anonymous locations
  /// Returns null if user hasn't been asked yet
  static Future<bool?> getSyncChoice() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_syncChoiceKey);
  }

  /// Clears the sync choice (used on logout)
  static Future<void> clearSyncChoice() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_syncChoiceKey);
  }

  /// Saves the "Remember Me" preference and email after a successful sign-in.
  /// Only the email is stored (never the password).
  static Future<void> saveRememberMe(bool remember, String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_rememberMeKey, remember);
    if (remember) {
      await prefs.setString(_savedEmailKey, email);
    } else {
      await prefs.remove(_savedEmailKey);
    }
  }

  /// Returns the saved "Remember Me" preference.
  /// Defaults to true so existing users are not unexpectedly signed out.
  static Future<bool> getRememberMe() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_rememberMeKey) ?? true;
  }

  /// Returns the saved email address, or null if none was stored.
  static Future<String?> getSavedEmail() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_savedEmailKey);
  }

  /// Clears Remember Me data (called on sign-out so the next user starts fresh).
  static Future<void> clearRememberMe() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_rememberMeKey);
    await prefs.remove(_savedEmailKey);
  }

  /// Returns true when the user has already responded (Save or Not now)
  /// to the "save password to device" prompt for [email] — keeps the
  /// login screen from re-asking every time they sign in with a known
  /// account. Email comparison is case-insensitive.
  static Future<bool> hasPromptedSavePassword(String email) async {
    if (email.isEmpty) return true;
    final prefs = await SharedPreferences.getInstance();
    final list =
        prefs.getStringList(_passwordSavePromptedEmailsKey) ?? const [];
    return list.contains(email.trim().toLowerCase());
  }

  /// Records that the user has been asked about saving [email]'s
  /// password — appended whether they said Save or Not now, so we
  /// never nag again for the same address.
  static Future<void> markPromptedSavePassword(String email) async {
    if (email.isEmpty) return;
    final normalized = email.trim().toLowerCase();
    final prefs = await SharedPreferences.getInstance();
    final list =
        prefs.getStringList(_passwordSavePromptedEmailsKey) ?? const [];
    if (list.contains(normalized)) return;
    await prefs.setStringList(
      _passwordSavePromptedEmailsKey,
      [...list, normalized],
    );
  }

  Future<void> signUp(
    String email,
    String password, {
    String? firstName,
    String? lastName,
    String? phoneNumber,
    String? referralCode,
    void Function(String label, double progress)? onStage,
  }) async {
    try {
      // Create user account
      onStage?.call('Creating your account…', 0.25);
      final response = await _supabase.auth.signUp(
        email: email,
        password: password,
      );

      // Anti-enumeration guard.
      //
      // Supabase's behavior for a re-signup with an existing email
      // varies by project config and gotrue version, but every shape
      // we've seen falls into one of these:
      //
      //   a) Returns a "stub" User with an empty `identities` list
      //      (anti-enumeration on, the default in recent versions).
      //   b) Returns response.user == null with no thrown error
      //      (older configurations).
      //   c) Throws an `AuthException` directly with a "User already
      //      registered" / "already exists" / "user_already_exists"
      //      message — handled by the screen's `on AuthException`
      //      arm.
      //
      // (a) and (b) are both caught here. (c) bubbles up as
      // AuthException.
      final user = response.user;
      final identities = user?.identities;
      final looksLikeDuplicate =
          user == null || identities == null || identities.isEmpty;
      if (looksLikeDuplicate) {
        throw EmailAlreadyRegisteredException(email);
      }

      if (response.user != null) {
        onStage?.call('Preparing your account…', 0.65);
        // Link RevenueCat user identity with Supabase user
        try {
          await RevenueCatService().login(response.user!.id);

          // Subscriber attributes: name only, never the email address.
          await RevenueCatService().setUserAttributes(
            displayName: firstName != null && lastName != null
                ? '$firstName $lastName'
                : firstName ?? lastName,
          );

          // Safety: If user had an active subscription as anonymous,
          // ensure it's recorded in the database. This is a fallback
          // for webhook delays — the webhook will eventually create
          // the proper record, but this ensures data consistency immediately.
          try {
            final revenuecat = RevenueCatService();
            final customerInfo = await revenuecat.getCustomerInfo();
            final entitlement = customerInfo.entitlements.active['premium'];
            if (entitlement != null) {
              await _userProfileRepository.syncTrialSubscription(
                userId: response.user!.id,
                productIdentifier: entitlement.productIdentifier,
                trialExpiresAt: entitlement.expirationDate != null
                    ? DateTime.tryParse(entitlement.expirationDate!)
                    : null,
                // The original (usually anonymous) RC id the trial was bought
                // under. Lets the webhook map later anon-keyed lifecycle events
                // back to this row so it can't get stuck 'active'.
                revenueCatAppUserId: customerInfo.originalAppUserId,
              );
              debugPrint(
                  'AuthService: ✅ Synced transferred subscription for new user');
            }
          } catch (e) {
            debugPrint(
                'AuthService: ⚠️ Failed to sync transferred subscription (non-fatal): $e');
            // Non-fatal — webhook will eventually create the record
          }
        } catch (e) {
          debugPrint('Failed to link RevenueCat user: $e');
          // Don't fail the whole signup if RevenueCat fails
        }

        // Create user profile in user_profiles table.
        //
        // Defensive duplicate-email backstop: if (a) and (b) above
        // both missed (e.g. an unusual Supabase config that returns a
        // re-confirmed identity for an existing account), the INSERT
        // here will fail with a Postgres unique violation because the
        // user_profiles row for this user_id already exists. We
        // translate that into the same typed exception so the UI
        // surfaces the same "account exists" dialog instead of an
        // opaque "Unexpected error".
        try {
          await _userProfileRepository.createUserProfile(
            userId: response.user!.id,
            email: email,
            firstName: firstName,
            lastName: lastName,
            phoneNumber: phoneNumber,
          );
        } on PostgrestException catch (e) {
          // 23505 = unique_violation. The only path to that on a
          // fresh user_id is if the row already existed — i.e. this
          // email/account already had a profile, which means the
          // sign-up was actually a duplicate that the earlier checks
          // missed.
          final isDuplicate = e.code == '23505' ||
              e.message.toLowerCase().contains('duplicate') ||
              e.message.toLowerCase().contains('unique');
          if (isDuplicate) {
            throw EmailAlreadyRegisteredException(email);
          }
          rethrow;
        }

        // Funnel analytics: fire only after the profile insert succeeds — i.e.
        // a genuinely new account past the 23505 duplicate backstop above.
        AnalyticsService.instance.signup('email');

        // Referral: the session exists (confirmations are off) but the
        // server refuses redemption until the email is verified — persist
        // the code; the OTP sheet / auth listener redeem it once verified.
        if (referralCode != null && referralCode.trim().isNotEmpty) {
          await ReferralService.instance.savePendingCode(referralCode);
        }

        // Verification code: fire-and-forget — the user lands in the app
        // immediately while the 6-digit email arrives in parallel. The
        // Settings banner / Security screen own the retry surface, so a
        // failure here costs nothing.
        onStage?.call('Sending your verification code…', 0.82);
        unawaited(EmailOtpService.sendCode().catchError((Object e) {
          debugPrint('AuthService: verify-code send failed (non-fatal): $e');
          return OtpSendStatus.failed;
        }));

        // Push token — same rule as signIn: the first session on this
        // device may show the OS notification prompt (the service
        // persists an already-asked flag, so it never double-prompts).
        onStage?.call('Setting up notifications…', 0.92);
        try {
          await NotificationService().registerToken(allowPrompt: true);
        } catch (e) {
          debugPrint('AuthService: Failed to register push token: $e');
        }
      }
    } catch (e) {
      debugPrint('e during sign up: $e');
      rethrow;
    }
  }

  Stream<AuthState> get authStateChanges {
    return _supabase.auth.onAuthStateChange;
  }

  /// True when a VoyZa account uses [email] — backs the forgot-password
  /// screen's honest "no account with this email" message instead of the
  /// silent send-to-nowhere. Product call: for a travel planner, clear
  /// recovery UX beats anti-enumeration. Backed by the `email_exists`
  /// SECURITY DEFINER function (reads auth.users, boolean only).
  ///
  /// Fails OPEN (true): a network/RPC error must never block a real user
  /// from requesting their reset email.
  Future<bool> emailExists(String email) async {
    try {
      final res = await _supabase
          .rpc('email_exists', params: {'user_email': email.trim()});
      return res != false;
    } catch (e) {
      debugPrint('AuthService.emailExists (fail-open): $e');
      return true;
    }
  }

  /// Sends the password reset email. The template carries ONLY a 6-digit
  /// {{ .Token }} code (entered in-app → auth.verifyOTP type recovery);
  /// no link, so no redirectTo.
  Future<void> sendPasswordResetEmail(String email) async {
    await _supabase.auth.resetPasswordForEmail(email);
  }

  /// Updates the authenticated user's password during a recovery session.
  Future<void> updatePassword(String newPassword) async {
    await _supabase.auth.updateUser(
      UserAttributes(password: newPassword),
    );
  }

  /// Performs the actual sign-out operation.
  /// UI concerns like showing dialogs should be handled by the caller.
  ///
  /// Ordering matters for UX: the previous implementation awaited two
  /// network round trips (FCM token deregister + RevenueCat logout) and
  /// a Hive wipe BEFORE calling Supabase's signOut. That left the user
  /// staring at the settings screen for several seconds before the
  /// onAuthStateChange listener in main.dart could swap to LoginScreen.
  ///
  /// New order:
  ///   1. Fast local cleanups in parallel (Hive wipe, prefs).
  ///   2. Fire-and-forget the network cleanups. Both use the still-valid
  ///      JWT — the request goes out before Supabase's signOut tears
  ///      down the client session, and the access token remains valid
  ///      server-side until expiry, so the in-flight request still
  ///      succeeds. Worst case it fails silently — a stale token row
  ///      is harmless (it's not used for anything until the next login).
  ///   3. Supabase signOut — this fires the `signedOut` event that the
  ///      navigator listener in main.dart watches for. UI flips
  ///      immediately.
  Future<void> signOut() async {
    // Read before the session goes: did this account use Google?
    final usedGoogle =
        SocialAuthService.providersOf(currentUser).contains('google');

    // 1. Fast local cleanups — these never block on the network.
    await Future.wait([
      clearSyncChoice(),
      clearRememberMe(),
      _locationRepository.clearUserData().catchError((e) {
        debugPrint('AuthService: clearUserData failed: $e');
        return null;
      }),
    ]);

    // 2. Network cleanups — kick off, don't block. Wrapped in
    // safe-helpers that swallow their own errors so a failure here
    // can't surface to the caller after we've already torn things down.
    unawaited(_deregisterPushTokenSafely());
    unawaited(_logoutRevenueCatSafely());
    // Forget the Google account on this device, so the next "Continue
    // with Google" offers the account list again.
    unawaited(
        SocialAuthService.instance.signOutOfProviders(usedGoogle: usedGoogle));

    // 3. Tear down the Supabase session — fires signedOut, listener
    // navigates the user to LoginScreen.
    await _supabase.auth.signOut();
  }

  Future<void> _deregisterPushTokenSafely() async {
    try {
      await NotificationService().deregisterToken();
    } catch (e) {
      debugPrint('AuthService: Failed to deregister push token: $e');
    }
  }

  Future<void> _logoutRevenueCatSafely() async {
    try {
      await RevenueCatService().logout();
    } catch (e) {
      debugPrint('AuthService: Failed to logout from RevenueCat: $e');
    }
  }

  /// Before deleting an account that signs in with Apple: true when the
  /// server has no Apple token to revoke yet (the token exchange failed at
  /// sign-in, say), so the person should confirm with Apple once more.
  Future<bool> needsAppleConfirmationBeforeDeletion() async {
    final providers = SocialAuthService.providersOf(_supabase.auth.currentUser);
    if (!providers.contains('apple') || !SocialAuthService.appleAvailable) {
      return false;
    }
    return AppleTokenService.shouldConfirmBeforeDeletion(
      providers: providers,
      appleAvailable: SocialAuthService.appleAvailable,
      stored: await AppleTokenService.instance.isStored(),
    );
  }

  /// Apple's sheet once more, so the server holds a token to revoke when
  /// the account goes. False when the person closed it or the server could
  /// not keep the token; the deletion goes ahead either way. Never throws.
  Future<bool> confirmAppleBeforeDeletion() async {
    final code = await SocialAuthService.instance.appleAuthorizationCode();
    if (code == null) return false;
    return AppleTokenService.instance.storeAuthorizationCode(code);
  }

  /// Permanently deletes the current user's account. The server does it in
  /// one transaction (`delete_user_account`):
  /// - places the user added to OTHER people's trips are handed over to
  ///   those trip owners — a member's deletion never empties someone
  ///   else's plan;
  /// - the user's own places, trips and profile are deleted (places other
  ///   members added to those trips fall back to their authors);
  /// - the login itself, with subscriptions, collaborations, tokens and the
  ///   rest cascading. An account that signs in with Apple has its Apple
  ///   token revoked on the way (the delete trigger on
  ///   apple_sign_in_tokens queues it for the apple-token-revoke function).
  /// Then the local cache, the RevenueCat identity and the local session go.
  Future<void> deleteAccount() async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      throw Exception('No user logged in');
    }

    try {
      debugPrint('AuthService: Starting account deletion for user ${user.id}');

      // Step 1: everything server-side, in ONE transaction
      // (delete_user_account): the places this user added to other people's
      // trips are handed to those trip owners, the user's own places, trips
      // and profile are deleted, then the login itself. All or nothing — a
      // failure leaves the account fully intact. The app used to delete
      // table by table first: that removed the user's places from OTHER
      // people's trips, and a late failure left a half-deleted account.
      await _supabase.rpc('delete_user_account');
      debugPrint('AuthService: Server-side deletion done');

      // Step 2: Clear local storage
      await _clearLocalStorage();
      debugPrint('AuthService: Local storage cleared');

      // Step 3: Logout from RevenueCat (creates new anonymous user)
      try {
        await RevenueCatService.waitForInitialization();
        final revenueCatService = RevenueCatService();
        await revenueCatService.logout();
        debugPrint('AuthService: RevenueCat logout successful');
      } catch (e) {
        debugPrint('AuthService: RevenueCat logout failed (non-critical): $e');
      }

      // Step 4: Drop the local session. The login no longer exists, so
      // this is what fires `signedOut` for the navigator listener.
      try {
        await _supabase.auth.signOut(scope: SignOutScope.local);
      } catch (e) {
        debugPrint('AuthService: local sign-out after deletion failed: $e');
      }

      debugPrint('AuthService: Account deletion completed successfully');
    } catch (e) {
      debugPrint('AuthService: Account deletion failed - $e');
      rethrow;
    }
  }

  /// Clear all local storage and cache
  Future<void> _clearLocalStorage() async {
    try {
      // Clear Hive boxes
      final locationBox = await Hive.openBox<SavedLocation>('locations');
      await locationBox.clear();
      debugPrint('AuthService: Hive location box cleared');

      // Clear SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      debugPrint('AuthService: SharedPreferences cleared');
    } catch (e) {
      debugPrint('AuthService: Error clearing local storage: $e');
      // Don't throw - local storage cleanup is best-effort
    }
  }
}

/// First and last name for a Google / Apple account: Apple's name (it
/// arrives only on the very first sign-in) wins, then the provider's
/// metadata (given_name / family_name), then a split of full_name / name.
@visibleForTesting
({String? first, String? last}) socialNameParts({
  String? givenName,
  String? familyName,
  Map<String, dynamic>? metadata,
}) {
  String? clean(Object? v) {
    final s = v?.toString().trim();
    return s == null || s.isEmpty ? null : s;
  }

  final meta = metadata ?? const <String, dynamic>{};
  final fullName = clean(meta['full_name']) ?? clean(meta['name']);
  final first = clean(givenName) ??
      clean(meta['given_name']) ??
      fullName?.split(' ').first;
  final last = clean(familyName) ??
      clean(meta['family_name']) ??
      (fullName == null || !fullName.contains(' ')
          ? null
          : fullName.substring(fullName.indexOf(' ') + 1).trim());
  return (first: first, last: last);
}
