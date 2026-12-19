# Win the Year

Win the Year is a Flutter app for planning the day and protecting the time to do it. You pick the few tasks that matter, start a focus session that blocks the apps you choose, and each day ends as a W or an L.

Made for brains that drift. iOS is the primary platform; Android and macOS builds are supported. A public beta is on [TestFlight](https://testflight.apple.com/join/Y57zJb4q).

## What it does

- **Today:** must-win tasks with subtasks, estimates and next steps, plus habits, a daily reflection and a "one thing now" mode.
- **Focus sessions:** block chosen apps with iOS Screen Time (Family Controls) or an Android accessibility service.
- **Crews:** invite friends to a session, share check-ins, and ask the crew before quitting early. Optional stakes are an honor system; the app never handles money.
- **Results:** a W or L for each day, streaks and a year grid.
- **Typed commands:** describe a change in plain language, preview the resulting actions, then apply them.

## Tech stack

Flutter and Dart with Riverpod and go_router; Supabase (Postgres with row-level security, Auth, Storage, Edge Functions in TypeScript on Deno); native Swift and Kotlin for Screen Time, the accessibility service, push notifications and widgets.

## Architecture

The Dart client uses Riverpod for state and dependency injection and go_router for navigation. Startup selects demo or Supabase services and routes users according to configuration and sign-in state. Feature widgets watch providers. Controllers apply domain rules and call repositories, which read and write data and feed updated state back to the UI.

Supabase Auth supplies the user identity for PostgreSQL row-level security (RLS). Database functions handle shared operations such as crew consent. Triggers and scheduled jobs call TypeScript Edge Functions through pg_net for notifications and photo expiry. Other functions translate commands and manage Apple token revocation. Platform adapters connect Flutter to native Swift and Kotlin code for device-specific features.

## Getting started

Use Flutter 3.50.1 (the version pinned in CI) and a configured device or simulator. Run a local demo without a Supabase account.

```sh
flutter pub get
flutter run --dart-define=DEMO_MODE=true
```

Demo mode is for debug builds. Use a connected project to test authentication, shared data and push notifications.

### Connect Supabase

Create a development project, enable email authentication and install the Supabase CLI. Run these commands from the repository root after replacing `YOUR_PROJECT_REF`.

```sh
supabase login
supabase link --project-ref YOUR_PROJECT_REF
supabase db push
cp assets/env.example assets/env
```

Set `SUPABASE_URL` and the public `SUPABASE_ANON_KEY` in `assets/env`, leave `DEMO_MODE=false` and run `flutter run`. Matching `--dart-define` values take precedence. Release builds also require `PRIVACY_POLICY_URL` and `INVITE_BASE_URL`. Set `TERMS_URL` as needed. See `docs/RELEASE_CHECKLIST.md` and `tools/release.sh` before a release build. The Pages workflow publishes `web_invite/`, including the privacy and terms pages.

### Configure backend features

The app bundles its assets. Keep private keys and the service role key out of the client. Configure these values in Supabase Edge Function secrets or with `supabase secrets set`. For each Apple private key, supply the complete contents of its own .p8 file, including the header and footer.

| Feature | Configuration |
| --- | --- |
| Command translation | Set `OPENAI_API_KEY` and optionally `OPENAI_MODEL`. Without a key the assistant uses rule-based parsing. |
| Sign in with Apple | Enable the capability on the primary App ID. Enable Apple in Supabase Auth and add the bundle ID as a client ID. Set `APPLE_CLIENT_ID` to that ID, plus `APPLE_TEAM_ID`, `APPLE_SIWA_KEY_ID` and `APPLE_SIWA_PRIVATE_KEY_P8` for token exchange and revocation. |
| Apple push notifications | Create an APNs signing key. Set `APNS_TEAM_ID`, `APNS_KEY_ID`, `APNS_PRIVATE_KEY_P8` and `APNS_BUNDLE_ID` (the receiving app’s bundle ID). Device registrations specify the environment. Leave `APNS_USE_SANDBOX` unset for a production fallback, including TestFlight. |

Deploy the functions with JWT verification enabled.

```sh
supabase functions deploy assistant
supabase functions deploy apple_siwa
supabase functions deploy social_push clown_photo_expiry remote_focus_push
```

For push delivery, also add `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` to **Supabase Vault** under those exact names. Database triggers read Vault separately from the function environment. Run `select public.social_push_config_status();` in the SQL editor to check Vault, pg_net and pg_cron. Missing Vault entries can leave inserts successful while notifications go unsent.

### Device setup

- **iOS:** Open `ios/Runner.xcworkspace`, select your signing team and refresh provisioning profiles. Enable Family Controls for Runner, WinTheYearShieldConfig and WinTheYearShieldAction. Request distribution approval for each before release. Share the App Group `group.com.wintheyear.app` across those targets and the widget. Enable Push Notifications and Sign in with Apple on Runner. Test Screen Time authorization and app shielding on a physical iPhone. Grant notification permission and send a friend request from another account to verify push delivery.
- **Android:** Enable the app’s accessibility service in system settings before testing focus restrictions.

## Quality and tests

[CI](.github/workflows/ci.yml) scans for secrets, analyzes and tests Flutter, applies migrations to PostgreSQL 17, runs SQL and Deno tests, and builds unsigned iOS and macOS debug targets.

| Suite | Size | What it covers |
| --- | --- | --- |
| Flutter | 865 tests in 118 files (860 passed, 5 skipped) | Controllers, repositories, offline queueing and retry, auth storage, accessibility labels, and simulated multi-user crew sessions. A layout suite renders key screens on small and large iPhones, in light and dark mode, at text scales up to 200%, and fails on any overflow or Flutter error. |
| Database | 14 pgTAP files, 695 assertions | Row-level security, cross-user access, function privileges, crew consent and integrity, Apple token isolation and account deletion. |
| Edge Functions | 119 Deno tests | Request handling, authorization, APNs environment selection and notification fan-out. |

Run individual checks from the repository root with Flutter, Deno 2 and PostgreSQL 17 installed.

```sh
tools/secret_scan/run.sh
flutter analyze --no-fatal-infos
flutter test
deno test --allow-env --allow-read --allow-net=localhost supabase/functions
tools/db_harness/run.sh
```

The [SQL harness](tools/db_harness/README.md) creates a disposable PostgreSQL cluster, applies migrations and runs the SQL suite plus a scenario. Set `PG_BIN` to the PostgreSQL 17 binaries directory if needed. The harness uses a pgTAP shim and stubs services such as Auth, Storage and network calls.

For full pgTAP with the local Supabase stack, start Docker and run the following. Reset recreates the local database and discards its data.

```sh
supabase start
supabase db reset
supabase test db
```

## Project structure

```text
lib/
├── main.dart
├── app/         bootstrap, routing, auth, theme
│   └── analytics/
├── assistant/   command handling and previews
├── data/        repositories and persistence
│   ├── admin/  focus/  habits/  linear/  notes/
│   └── reflections/  social/  tasks/  trackers/
├── domain/      business rules
│   └── focus/  tasks/
├── features/    screens and feature state
│   ├── account/  admin/  auth/  clown/  feedback/  focus/
│   ├── notes/  onboarding/  opener/  rollups/  score/
│   └── settings/  setup/  social/  tasks/  today/
├── platform/    native integrations
│   ├── deep_link/  dock_badge/  notifications/
│   └── push/  restriction_engine/  shortcuts/
├── ui/          design system
│   └── components/
└── utils/       shared helpers
```
