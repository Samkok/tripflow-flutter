# Sign in with Google and Apple (2026-11-29)

## What people see

- Sign in and Sign up show **Continue with Apple** (iOS only) and **Continue with Google** above the email form, with "By continuing you agree to the Terms & Conditions" and an "or use your email" divider.
- The same button signs in an existing account or creates a new one. A Google or Apple address that matches an existing VoyZa account signs into that account.
- The flow follows the email one: the guest-data question first, then the provider's sheet, then the subscription link, profile, push setup, the guest data, and home.
- Accounts without a password (Google or Apple only) see "Signed in with Google/Apple" in Settings → Security instead of Change Password and Change Email.
- Sign-out also signs out of Google on the device, so the next tap offers the account list again.

## How it works

- `SocialAuthService` (lib/services/social_auth_service.dart) opens the native sheet (`google_sign_in` 7, `sign_in_with_apple` 7) and hands the provider's ID token to `supabase.auth.signInWithIdToken`.
- Both requests carry a nonce. Its hash goes to Google or Apple, and the raw value goes to Supabase, so Supabase's "Skip nonce checks" stays off. google_sign_in fixes the nonce at `initialize`, which runs once per launch.
- `AuthService.completeSocialSignIn` runs the account steps. The name comes from Apple's first-sign-in name, then the provider's metadata, then a split of the full name.
- The client IDs are public identifiers and live in lib/core/social_auth_config.dart. The reversed iOS client ID is a URL scheme in ios/Runner/Info.plist, and Apple needs `com.apple.developer.applesignin` in ios/Runner/Runner.entitlements. A test checks all three agree.

## Database (migration 20261129121749_social_sign_in)

- **Guard.** "Confirm email" is off, so Supabase treats every password sign-up as confirmed. When a Google or Apple identity attaches to an account that never passed VoyZa's own 6-digit email check, a trigger on `auth.identities`:
  - removes the password and the email/password identity;
  - removes older sessions.

  The person who just proved the inbox keeps the account. Accounts that did pass the check keep both ways in.
- **Verified by the provider.** The same trigger marks the address verified in `user_profiles` and creates the profile row of a brand-new account.
- **Profile inserts.** These are closed to app roles. The app only uses `create_user_profile()`, which now creates the caller's own row only.

## Setup (done 2026-11-29)

- **Google Cloud, project "voyza":**
  - the Google Auth Platform configuration (External, in production; home page, privacy and terms on voyza.xtremon.com);
  - OAuth clients: web (Supabase), iOS, and one Android client per signing key: Play app signing, upload key and the local debug key.
  - A new signing key, such as a new developer machine, needs its own Android client.
- **Supabase Auth:**
  - Google: the web and iOS client IDs, no secret, nonce check on;
  - Apple: client ID com.superiordev.voyza, no secret (native sign-in only).
- **Apple Developer:** Sign In with Apple on the App ID. Existing App Store profiles became invalid; Codemagic's `fetch-signing-files --create` makes a new one on the next build.

## Deleting an account (Apple token revocation)

App Review guideline 5.1.1(v): an app offering Sign in with Apple must revoke the person's Apple tokens when the account is deleted. That removes VoyZa from Settings → Apple ID → Sign in with Apple. The rule is Apple's only. Google sign-in leaves no token on VoyZa's servers (Supabase checks Google's one-time ID token and keeps nothing), so there is nothing to revoke for Google.

- **At sign-in:** right after an Apple sign-in, the app sends Apple's one-time authorization code to the Edge Function `apple-token-store`. It runs in the background, so signing in never waits for it.
  - The function swaps the code for a refresh token at Apple.
  - It checks that the token belongs to the account's own Apple ID, then keeps it in `apple_sign_in_tokens` (one row per account).
- **At deletion:** `delete_user_account()` deletes the login, which cascades to that row.
  - A trigger moves the token to `apple_token_revocations` and asks `apple-token-revoke` to run at once (pg_net, service-role key from Vault).
  - The function revokes the token at Apple and deletes the queue row.
  - Failures back off (2, 4, 8 … minutes, at most a day). A cron job (`apple-token-revocations`, every 30 minutes) retries.
  - Rows older than 30 days are dropped, revoked or not.
  - Nothing in this can make a deletion fail. Deletions made from the dashboard go through the same trigger.
  - The trigger acts only when the account itself is gone: removing a token row on its own revokes nothing.
- **No token on file:** this happens when the swap failed at sign-in. Settings then asks the person to "Confirm with Apple" once more before deleting, which gives the server a fresh code. The deletion goes ahead whatever Apple answers.
- **Hide My Email accounts:** these confirm deletion by typing DELETE instead of their random relay address.
- **Code and data:**
  - functions `supabase/functions/apple-token-store`, `apple-token-revoke` and `_shared/apple_sign_in.ts` (tests: `supabase/functions/tests/apple_sign_in_test.ts`);
  - app `lib/services/apple_token_service.dart`;
  - migration `20261129150429_apple_token_revocation`.
  - Both tables are closed to app roles; the app only calls `apple_token_stored()`.
- **Setup:**
  - a "Sign in with Apple" key in Apple Developer (Keys, primary App ID com.superiordev.voyza);
  - its ID and .p8 text as the Edge Function secrets `APPLE_SIGNIN_KEY_ID` and `APPLE_SIGNIN_PRIVATE_KEY`.
  - Until both are set, the functions answer `not_configured` and the queue waits.

## Still open

- **Google branding:** without brand verification, the Google sheet shows the project name rather than VoyZa's logo. Brand verification is optional for these scopes (Google Auth Platform → Branding → Verification).
- **Device checks:**
  - both buttons on a real iPhone and an Android phone (debug build and Play build);
  - a new account and an existing email account;
  - signing out and in again.
