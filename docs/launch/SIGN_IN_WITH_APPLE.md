# Sign in with Apple

Branch: `feature/sign-in-with-apple` (from `release/app-store-ids`).

This document gives the parts of Sign in with Apple, the design of the token revoke, the owner steps, and the checks that need a real iPhone.

## What the app does

### Sign-in

1. The user taps "Sign in with Apple" on the welcome screen or on the sign-in screen.
2. The app makes a random raw nonce (32 characters). The app sends the SHA-256 hash of the nonce to Apple.
3. The app asks Apple for the email scope and the full name scope.
4. The app calls `signInWithIdToken(provider: OAuthProvider.apple, idToken:, nonce:)` with the raw nonce. Supabase hashes the raw nonce and compares it with the `nonce` claim in the identity token.
5. If Apple sent a name, the app saves it in the user metadata (`full_name`, `name`, `given_name`, `family_name`). Apple sends the name only on the first sign-in.
6. The app sends the authorization code to the Edge Function `apple_siwa`. The function gets a refresh token from Apple and keeps it on the server.

A failure in step 5 or step 6 does not stop the sign-in. The app logs it.

If the user cancels the Apple sheet, the app shows nothing. For all other failures, the app shows "Apple sign-in didn’t finish. Try again, or use your email." The app never shows raw exception text.

### Where the button shows

- The button shows only on iOS, with a configured backend, and not in demo mode (`--dart-define=DEMO_MODE=true`). In demo mode the app is always signed in, so the sign-in screens do not show.
- Welcome screen: the button is above "Create account". It has the same width and height (52) as "Create account".
- Sign-in screen and create-account screen: the button is above the email form, with an "or use email" line between them. The "Email me a sign-in link" mode does not show the button.
- The button uses the official widget of the `sign_in_with_apple` package. It is black in light mode and white in dark mode. The corner radius is 8, the same as the other buttons.
- A user with no Apple button (Android, web, demo mode) sees the same screens as before.

### New Apple users

- A new Apple user goes through the same 4-step onboarding. The router uses the account creation time, so no change was necessary.
- Many Apple users hide the email. Supabase then has an address such as `x7y2k9@privaterelay.appleid.com`. Friends do not have this address in their contacts, so the contact match cannot find this user.
- For a relay email, the friends step of the onboarding says: "You signed in with Hide My Email, so friends can’t find you from their contacts. A username is how they find you."
- For a relay email, the username screen shows a banner with the same message. The "Let friends find me by email" switch does not show, because it has no effect.
- The username screen sends the Apple name as the `display_name` of the new profile. A user without a name in the metadata (all email users) sends null, as before.

## The design of the revoke (Apple guideline 5.1.1(v))

Apple requires that an app revokes the Apple token when a Sign in with Apple user deletes the account. The revoke needs a token. The app does not keep Apple tokens, and Supabase does not keep the Apple refresh token for the native `signInWithIdToken` flow.

The design:

1. At each Apple sign-in, the app sends the one-time authorization code to the Edge Function `apple_siwa` (`action: store_code`). The code is valid for 5 minutes.
2. The function makes a client secret JWT (ES256, signed with the Sign in with Apple key) and calls `https://appleid.apple.com/auth/token`. Apple returns a refresh token and an identity token.
3. The function compares the `sub` of the new identity token with the Apple identity of the caller. If they are different, the function stores nothing.
4. The function writes the refresh token to `public.apple_siwa_tokens` with the service role (upsert, one row for each user).
5. At account deletion, if the user has an Apple identity, the app calls the function (`action: revoke`) before the `delete_my_account` RPC.
6. The function reads the refresh token and calls `https://appleid.apple.com/auth/revoke` with `token_type_hint=refresh_token`. It tries again one time after a network error or a 5xx error. On success it deletes the row.
7. The app then calls `delete_my_account`. The RPC deletes the row of the user (if it is still there) and the auth user.

Why this design:

- The refresh token does not expire, so the server can revoke at any later time. An access token expires after one hour, so it is not sufficient.
- Only the service role can read the table. RLS is on and forced, the table has no policy, and `anon` and `authenticated` have no privileges. The pgTAP tests prove this. No client can read a refresh token, also not its own token.
- The `.p8` key stays in the Edge Function secrets. The app does not contain it.
- The revoke must come before the RPC, because the RPC deletes the user and the token row.
- The deletion must not depend on Apple. If the revoke fails, the function logs `apple_revoke_failed` and returns 200. The app also ignores a failure of the function call. The deletion continues.
- The function never logs or returns a token or a code. It logs only the event name, the user id, the HTTP status, and the Apple error code.

Limits of this design:

- If the code exchange failed at sign-in (for example, no network, or the function was not deployed), the server has no token. Then the revoke is not possible, and the function logs `apple_revoke_skipped`. The next Apple sign-in sends a new code and fixes this.
- If the revoke fails, the token row is deleted with the user. To retry later, a queue table is necessary. This version only logs the failure. Search the function logs for `apple_revoke_failed`.
- The refresh token is stored as text, not encrypted with Vault. Only the service role can read it.

## Files

- iOS: `ios/Runner/Runner.entitlements`, `ios/Runner/RunnerRelease.entitlements` (`com.apple.developer.applesignin` = `Default`), `ios/Runner/PrivacyInfo.xcprivacy` (adds the Name data type, linked, app functionality).
- Dart: `lib/features/auth/apple_sign_in.dart` (nonce, service, providers, relay check), `lib/features/auth/apple_sign_in_button.dart` (button and error banner), `lib/features/auth/auth_screen.dart`, `lib/features/onboarding/welcome_screen.dart`, `lib/features/onboarding/onboarding_flow.dart`, `lib/features/social/ui/username_screen.dart`, `lib/features/account/account_deletion_service.dart`, `lib/app/auth.dart` (`displayName` from the metadata).
- Edge Function: `supabase/functions/apple_siwa/` (`index.ts`, `handler.ts`, `apple_api.ts`, `client_secret.ts`, tests).
- SQL: `supabase/migrations/20261209000001_apple_siwa_tokens.sql` (table, privileges, new `delete_my_account` that still sets `app.skip_task_ledger`). Test: `supabase/tests/apple_siwa_tokens_test.sql`.
- Local config: `supabase/config.toml` (`[auth.external.apple]` on, `client_id = "com.wintheyear.app"`).

## Owner steps

Do these steps in this order. Steps 1 to 3 are in the Apple Developer portal. Steps 4 to 7 are for the hosted Supabase project.

1. Make sure that the App ID `com.wintheyear.app` has the "Sign in with Apple" capability. Configure it as a primary App ID.
2. Make a key for Sign in with Apple: Certificates, Identifiers & Profiles > Keys > "+". Select "Sign in with Apple", then select the primary App ID `com.wintheyear.app`. Download the `.p8` file. Apple lets you download it one time only. Write down the Key ID.
3. Make new provisioning profiles for Debug and Release, because the entitlements changed. If Xcode manages the signing, open the project one time and let Xcode update the profiles.
4. In the Supabase dashboard, open Authentication > Sign In / Providers > Apple. Turn it on. In "Client IDs", enter `com.wintheyear.app`. The native flow does not need the secret key field.
5. Set the Edge Function secrets. Use the contents of the `.p8` file for the key:

   ```sh
   supabase secrets set APPLE_TEAM_ID=W27R4MDT29
   supabase secrets set APPLE_SIWA_KEY_ID=<key id from step 2>
   supabase secrets set APPLE_CLIENT_ID=com.wintheyear.app
   supabase secrets set APPLE_SIWA_PRIVATE_KEY_P8="$(cat AuthKey_<key id>.p8)"
   ```

6. Push the migration: `supabase db push`. It adds `20261209000001_apple_siwa_tokens.sql`. The `20261208*` migrations must be pushed first (they are in the same push if they are not on the server yet).
7. Deploy the function: `supabase functions deploy apple_siwa`. Keep JWT verification on (the default). The function needs the JWT of the user.
8. Keep the `.p8` file in the password manager. Do not commit it.

## What needs a real iPhone

The simulator cannot complete these checks. Use a TestFlight build or a development build on an iPhone with an Apple ID.

- [ ] The Apple sheet opens, shows "Share My Email" and "Hide My Email", and a new account goes to the onboarding.
- [ ] The first sign-in saves the name. In the Supabase dashboard, the user metadata has `full_name`.
- [ ] The `apple_siwa_tokens` table has one row for the user after the sign-in. The function logs show no `apple_code_exchange_failed`.
- [ ] With "Hide My Email", the friends step and the username screen show the relay message, and the email switch does not show.
- [ ] A second sign-in (after sign-out) does not show the name step and does not change the name.
- [ ] Cancel on the Apple sheet shows no error.
- [ ] Settings > Account > Delete account deletes the account. The function logs show no `apple_revoke_failed`. On the iPhone, Settings > Apple ID > Sign-In & Security > Sign in with Apple no longer lists Win the Year.
- [ ] A new sign-in after the deletion makes a new account and shows the name step again.
- [ ] Dark mode shows the white Apple button. Light mode shows the black button.

## Test results (this branch)

- `fvm flutter analyze`: 0 errors, 0 warnings (info items only, all from older code).
- `fvm flutter test`: all tests pass. New tests: `test/auth/apple_sign_in_test.dart`, `test/auth/apple_sign_in_button_test.dart`, more cases in `test/social/username_screen_test.dart` and `test/account/account_deletion_service_test.dart`.
- `deno test` in `supabase/functions/apple_siwa`: 20 tests pass (client secret JWT shape and signature, code exchange, revoke call, retry, failure tolerance, no secrets in logs).
- pgTAP on the local database, in transactions that roll back: `apple_siwa_tokens_test.sql` 17/17. The older suites still pass with the new `delete_my_account`.
- `fvm flutter build ios --release --no-codesign`: success (`build/ios/iphoneos/Runner.app`, 34.1 MB).

## Screenshots

`docs/launch/screens/siwa-welcome-light.png`, `siwa-welcome-dark.png`, `siwa-signin-light.png` and `siwa-signin-dark.png` show the welcome screen and the sign-in screen on an iPhone 16 simulator in light mode and dark mode. Demo mode never shows the sign-in screens (the app is always signed in, and the button is hidden). Thus the screenshots use the local Supabase stack (`http://127.0.0.1:55321`), not demo mode. The local stack does not touch the hosted project. The simulator build is a debug build, so the screenshots show the "DEBUG" banner.
