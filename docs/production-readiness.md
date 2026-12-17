# Production readiness: audit and plan

Date: 2026-12-16. Branch: `chore/production-readiness`. Base: `main` at `2c3aec7` (after PRs #38 to #40).

This is the first pass toward a production launch under an LLC. It lists what the app does, the data it holds, and what is left, with evidence. Each item has a rank:

- **Must**: do before launch.
- **Should**: do soon after launch, or before launch if there is time.
- **Nice**: improves the product, but nothing breaks without it.

`[x]` means done (in the repo today or in this branch). `[ ]` means open. This is not legal advice. Items marked **Lawyer** need a lawyer's review.

## The app in one page

Win the Year is a daily planning and focus app. A user picks Must-Wins and Nice-to-Dos for each day, logs trackers, writes reflections and notes, and runs focus sessions that block chosen apps (Screen Time on iOS, an Accessibility service on Android). Social features: friends, crews that watch a focus session, quit alerts with a "clown photo", reactions, streaks, exit requests and honor-system stakes. An assistant turns typed or spoken commands into actions, with an optional OpenAI step.

| Area | What is used | Evidence |
|------|--------------|----------|
| Backend | Supabase only: Postgres with RLS, Auth, Storage (`clown-photos` bucket), Edge Functions, Realtime, pg_cron, pg_net, Vault. No Firebase. | `lib/app/supabase.dart:33-60`, `supabase/migrations/` (36 files), `supabase/functions/` |
| Auth | Email and password (PKCE), Sign in with Apple. Session and PKCE verifier in the Keychain. | `lib/app/supabase.dart:42-60`, `lib/app/secure_auth_storage.dart`, `lib/features/auth/apple_sign_in.dart` |
| Local storage | SharedPreferences (settings, caches, per-user keys cleared on sign-out), secure storage (auth session, Linear key), App Group (shield, widgets). | `lib/features/account/sign_out_service.dart`, `lib/app/linear_integration_controller.dart:54-63` |
| Third parties | Supabase (host), Apple (APNs, SIWA, speech, Screen Time), OpenAI (assistant, after consent), Linear (optional, device to Linear). | `supabase/functions/assistant/index.ts:97`, `lib/assistant/assistant_ai_consent.dart:7-13` |
| Analytics | None. `track()` only logs in debug builds. | `lib/app/analytics/track.dart:7-11` |
| Crash reporting | None. Startup errors go to `debugPrint`. | `lib/app/bootstrap.dart:167-174`, `lib/main.dart:13-38` |
| Platforms | iOS (main target, iPhone and iPad), macOS. Android builds but is not release-ready. Web is used for the invite pages only. | `ios/Runner.xcodeproj/project.pbxproj:1182`, `android/app/build.gradle:53-58` |
| Flavors | None. One `assets/env` (git-ignored) or `--dart-define`. One Supabase project. | `lib/app/env.dart:61-110`, `assets/env.example` |
| CI | GitHub Actions: secret scan, `flutter analyze`, `flutter test`, SQL harness (all migrations plus pgTAP tests on Postgres 17), Deno tests, iOS and macOS debug builds without signing. No release build, no deploy. | `.github/workflows/ci.yml:26-126` |
| Version | `1.0.0+11` | `pubspec.yaml:19` |

## 1. Security and privacy

### 1.1 Data inventory

| Data | Personal? | Why | Where | Who can read it |
|------|-----------|-----|-------|-----------------|
| Email, password hash, SIWA identifier | Yes | Sign-in | Supabase Auth (`auth.users`) | The user; service role |
| Apple refresh token | Yes | Revoke SIWA on account deletion | `public.apple_siwa_tokens` (service role only) | Service role (`supabase/migrations/20261209000001_apple_siwa_tokens.sql`) |
| Username, display name, email discovery flag | Yes | Friends search | `public.profiles` | Every signed-in user (`supabase/migrations/20261204000001_social_graph.sql:92-101`) |
| Time zone | Yes (coarse location signal) | Day boundaries | `public.day_settings` | Owner |
| Tasks, subtasks, habits, trackers, tallies, reflections, notes, tags, links, templates | Yes (free text; may hold health or other sensitive data the user types) | Core app | `public.tasks`, `task_subtasks`, `habits`, `habit_completions`, `trackers`, `tracker_tallies`, `daily_reflections`, `notes`, `note_*` | Owner |
| Day results (W/L), task ledger | Yes | Scoring, streaks | `public.day_results`, `day_task_ledger` | Owner; friends only if the owner turns on sharing (`day_results_select_own_or_friend`) |
| Focus sessions (times, policy id) | Yes | Sync across devices, crews | `public.focus_active_sessions`, `remote_focus_commands`; blocked apps stay on device (Screen Time tokens) | Owner |
| Friends, blocks, crews, alerts, reactions, streaks, exit requests and reasons, stakes (amount, charity, referee) | Yes | Social features | `public.friendships`, `blocks`, `crew_*`, `quit_alerts`, `reactions`, `exit_*`, `stake_pledges` | Parties to each row (see tests in `supabase/tests/crew_*`, `social_*`) |
| Clown photo (face photo) | Yes | Quit alert | Storage bucket `clown-photos`, deleted 24 h after the alert (`supabase/functions/clown_photo_expiry`) | Owner and crew (`clown_photos_select_own_or_alert`, `supabase/migrations/20261208000002_day_results.sql:510`) |
| Face landmarks | Biometric-adjacent | Place the filter | On device only (Vision), never stored | Nobody (`ios/Runner/FaceLandmarksPlugin.swift`) |
| Contact emails | Yes (third parties' data) | Find friends | Sent to the server for one match, not stored; iOS only | Nobody after the match (`lib/features/social/contacts_reader.dart:15-20`) |
| Push token, platform, device name | Yes | Notifications | `public.user_devices` | Owner |
| Feedback text, app version, platform | Yes | Support | `public.user_feedback` | Admins only (`user_feedback_select_admin`) |
| IP address, user id counters | Yes | Rate limits (2 days) | `public.rate_limits` | Service role |
| Assistant command text | Yes | Optional AI parsing | Sent to OpenAI after consent; not stored by the app | OpenAI (processor) |
| Voice audio | Yes | Voice add | Apple speech service; the app never receives audio | Apple |
| Linear API key | Secret | Optional integration | Device Keychain only | Device |

Checklist:

- [x] **Must** The inventory above matches the privacy policy (`web_invite/privacy/index.html:85-170`). Keep them in step for every new table or SDK.
- [ ] **Must** Decide whether "Anyone signed in can read username and display name" is the intended default. It is by design (friend search), but the policy must keep saying so (`web_invite/privacy/index.html`, "What other people can see").
- [ ] **Should** Remove the dead Gemini and GitHub helpers (`supabase/functions/_shared/gemini_client.ts`, `supabase/functions/_shared/github_contents.ts`). No function imports them, but they suggest data flows to Google and GitHub that do not exist.

### 1.2 Access rules (RLS and Storage)

- [x] **Must** Every table in `public` has RLS on. CI fails otherwise (`supabase/tests/security_hardening_test.sql:71-80`).
- [x] **Must** Every `SECURITY DEFINER` function pins `search_path`, and no write policy is `true` (`supabase/tests/security_hardening_test.sql:82-103`).
- [x] **Must** Cross-user reads and writes are tested for tasks, subtasks, habits, completions, reflections, scoring settings (`supabase/tests/security_hardening_test.sql:124-230`) and for the social tables (`supabase/tests/social_graph_test.sql`, `crew_*_test.sql`).
- [x] **Must** *(this branch)* Cross-user and anon tests for the tables that had none: `notes`, `note_tags`, `note_links`, `note_templates`, `trackers`, `tracker_tallies`, `focus_active_sessions`, `user_devices`, `user_feedback` (`supabase/tests/cross_user_access_test.sql`, 42 checks). It also checks that no user can create a "system" note template that all users see.
- [x] **Must** *(this branch)* Catalog guard: every foreign key to `auth.users` cascades or sets null, so account deletion leaves no personal row and a new table cannot break `delete_my_account()` (`supabase/tests/cross_user_access_test.sql`, first check).
- [x] **Must** Storage: the `clown-photos` bucket is private, with per-folder policies (`supabase/migrations/20261208000002_day_results.sql:475-530`, `20261210000001_security_fixes.sql:31-40`), tested in `supabase/tests/day_results_test.sql` and `data_retention_test.sql`.
- [ ] **Must** Prove the production database matches the migrations. Run `supabase migration list` against production (read-only) and check that all 36 migrations are applied, and that the `clown-photos` bucket is `public = false` in the dashboard. The tests run on a scratch database, not on production.
- [ ] **Should** `note_tags` and `tracker_tallies` check only `auth.uid() = user_id` on insert, not that the parent note or tracker is the caller's (`supabase/migrations/20260117_000001_notes_system.sql:219-224`, `20260106_000001_trackers.sql:74-78`). A user who knew another user's note UUID could attach a tag row to it (no read access follows). Add an `exists (...)` check like `task_subtasks` has.
- [ ] **Nice** Drop the duplicate legacy policies ("Users can view their own tasks" next to `tasks_select_own`, and the same for habits, completions, reflections, scoring settings). They are identical, so they do no harm, but they make reviews harder.

### 1.3 Secrets in the repo

- [x] **Must** No service role key, OpenAI key or private key in the app or native projects. CI runs `tools/secret_scan/run.sh` (`.github/workflows/ci.yml:36-37`). A search of the full git history for JWTs, `sk-` and `lin_api_` keys found none.
- [x] **Must** `assets/env` is git-ignored (`.gitignore:55`). It holds only the Supabase URL and anon key, which are public by design and protected by RLS.
- [x] **Should** *(this branch)* `supabase/.temp/` was tracked even though `supabase/.gitignore` lists it. It held the project ref and the pooler host (no password). It is now untracked. The repo is public, so the old values stay in history; they are not secrets.
- [ ] **Should** `pubspec.yaml:87-89` bundles the whole `assets/` folder, so `assets/env` and `assets/env.example` ship in the app. Fine today (anon key only). Never put another key in `assets/env`.

### 1.4 Auth hardening

- [x] **Must** PKCE flow, session in the Keychain, refresh token rotation (`lib/app/supabase.dart:47-60`, `supabase/config.toml:158`).
- [x] **Must** *(this branch)* A release build ignores `DEMO_MODE`. Demo mode signs in a fake local user (`lib/app/auth.dart:14-17`); a stray `DEMO_MODE=true` in `assets/env` would have shipped an app with no real accounts. Now `Env.demoModeFrom` returns false in release (`lib/app/env.dart`), tested in `test/app/env_release_test.dart`.
- [ ] **Must** Production auth settings live in the Supabase dashboard, not in `supabase/config.toml` (that file is for local runs: `site_url = "http://127.0.0.1:3000"`, `config.toml:148`). In the dashboard, check: Site URL and redirect URLs (only `winflutter://auth-callback` and the real web domain), email confirmations on, minimum password length at least 8 (`config.toml:169`) with leaked-password protection on, `secure_password_change` on (`config.toml:207` is off locally), and the auth rate limits.
- [ ] **Must** Set up custom SMTP for auth emails before launch. Supabase's default sender is rate-limited and is not for production.
- [ ] **Should** Consider CAPTCHA (Turnstile or hCaptcha) on sign-up (`config.toml:190-194`, off).
- [ ] **Nice** MFA for admin accounts (`config.toml:276`).

### 1.5 Account deletion (both stores require it)

- [x] **Must** In-app deletion: Settings › Account › Delete account (`lib/features/settings/settings_screen.dart:440`, `lib/features/account/delete_account_sheet.dart`). It deletes Storage photos, revokes the SIWA token, calls `delete_my_account()`, signs out and clears local data (`lib/features/account/account_deletion_service.dart:16-33`).
- [x] **Must** The server function deletes every user table and `auth.users` (`supabase/migrations/20261216000001_data_retention.sql`, latest version), tested in `supabase/tests/delete_my_account_test.sql`.
- [ ] **Must** Google Play also requires a **web** link where a user can ask for deletion without the app. Add a "Delete your account" section to the published site (for example `web_invite/delete/index.html`) that explains the in-app path and gives the support email. Only if you ship on Android.

### 1.6 Data export

- [ ] **Should** There is no in-app export. The privacy policy promises a copy on request by email (`web_invite/privacy/index.html:205`). Before launch, write down how you will answer such a request (a SQL query per table for one `user_id`, run with the service role), and the time limit you will meet (GDPR: one month; CCPA: 45 days). **Lawyer** for the deadlines that apply to you.
- [ ] **Nice** In-app "Export my data" (JSON of the user's rows), using the same table list as `delete_my_account()`.

## 2. Store requirements

### 2.1 Apple privacy nutrition label (draft from the inventory)

Tracking: **No**. No data is used for tracking (`ios/Runner/PrivacyInfo.xcprivacy:5-8`). All items below are **linked to the user** and used for **App Functionality** only.

| App Store category | Type | Notes |
|--------------------|------|-------|
| Contact Info | Email Address, Name | Name = display name |
| User Content | Photos or Videos | Clown photo |
| User Content | Other User Content | Tasks, notes, reflections, crew reasons, feedback text |
| User Content | Customer Support | Feedback |
| Contacts | Contacts | Emails sent for matching, not stored. Apple counts data sent off the device as collected, even briefly. |
| Identifiers | User ID | Supabase user id, SIWA id |
| Identifiers | Device ID | Push token |
| Usage Data | Product Interaction | Focus session times, day results. Declare if in doubt. |

Not collected: location, health, financial, browsing, search history, diagnostics (no crash SDK), advertising data.

- [x] **Must** `PrivacyInfo.xcprivacy` declares the types above except Product Interaction (`ios/Runner/PrivacyInfo.xcprivacy:9-107`).
- [ ] **Must** Fill in the App Store Connect label to match the table. Decide on Product Interaction and add it to `PrivacyInfo.xcprivacy` too if you declare it.
- [ ] **Must** If you add a crash SDK (section 3), add Crash Data and Diagnostics to both.

### 2.2 Google Play Data safety (draft, only if you ship on Android)

- Data collected: Personal info (Email address, Name, User IDs), Photos, Contacts (iOS only today; answer "No" if Android never reads them), App activity (Other user-generated content, App interactions), Device or other IDs (push token).
- Data shared: **No** (processors such as Supabase and OpenAI acting for you are not "sharing" under Play's definition).
- Encrypted in transit: **Yes**. Users can request deletion: **Yes** (in-app plus the web link from 1.5).
- Collection is optional for: contacts, photos, assistant AI. Required for: email, user id.

- [ ] **Must** Play requires a **Permissions declaration** and a prominent in-app disclosure for the Accessibility service (`android/app/src/main/AndroidManifest.xml`, `FocusAccessibilityService`). Apps that use it for app blocking are often rejected. Decide whether Android ships at all.

### 2.3 Privacy policy and terms

The pages exist and are published by `.github/workflows/pages.yml` to `https://ebeyrer.github.io/winFlutter/`, but they still hold placeholders.

- [ ] **Must** Replace `CONTACT_EMAIL` (`web_invite/privacy/index.html:9,83,205,221`; `web_invite/terms/index.html:9,105,162`), `OWNER_NAME` (`web_invite/terms/index.html:80,147`) and `GOVERNING_STATE` (`web_invite/terms/index.html:153`). The live site shows them today.
- [ ] **Must** "Who we are" must name the LLC as the data controller and give a contact address (`web_invite/privacy/index.html:82-83`). **Lawyer**.
- [ ] **Must** Set `PRIVACY_POLICY_URL` and `TERMS_URL` for release builds. A release build without the privacy URL shows "can't start" on purpose (`lib/app/env.dart:47-59`).
- [ ] **Must** Set `INVITE_BASE_URL`. Debug builds default to `https://example.invalid/add/` (`lib/app/env.dart`), so invite links are broken without it. Release builds now refuse to start without it, like the privacy URL, and `tools/release.sh` checks it (`docs/RELEASE_CHECKLIST.md`). Host it on the LLC's domain, and update `web_invite/.well-known/apple-app-site-association`.
- [ ] **Must** **Lawyer** review of both pages. Points they must cover (most are already drafted): controller identity; each data type and purpose; processors (Supabase, Apple, OpenAI, Linear); international transfers; retention per type; deletion and export rights (GDPR, UK, CCPA and other US states); children under 13; the clown photo and on-device face processing (Illinois BIPA, Texas and Washington laws on biometrics); contact upload consent; the stakes "honor system" wording (no money moves, so not gambling or a payment service); user content rules, reporting and blocking (Apple guideline 1.2); limitation of liability and governing law.
- [ ] **Should** The policy says the app is "for iPhone and Mac" (`web_invite/privacy/index.html:83`). Update it if Android ships.

### 2.4 Age rating

- [ ] **Must** Answer the App Store age rating questionnaire. User-generated content plus a camera photo shared with others means "Unrestricted Web Access: No", "User-Generated Content: Yes". Expect 12+ or higher under the 2025 age rating system. The terms require 13+ (`web_invite/terms/index.html:83`).
- [x] **Must** Report, block and content filter exist (guideline 1.2): `public.content_blocklist`, `objectionable_content` errors (`lib/app/errors.dart:38-59`), blocks and reports in the social tables.

### 2.5 Permission strings

- [x] **Must** iOS usage strings exist for camera, contacts, Screen Time, microphone and speech (`ios/Runner/Info.plist:54-68`). `ITSAppUsesNonExemptEncryption = false` (`Info.plist:46-47`). The local network keys are stripped from Release builds (`Info.plist:60-62`).
- [x] **Must** *(this branch)* A test guards those strings and the export compliance key (`test/platform/release_permissions_test.dart`).
- [x] **Must** *(this branch)* Android release builds had **no INTERNET permission**. Only the debug and profile manifests add it, and no plugin adds it, so a release build could not reach Supabase. Added to `android/app/src/main/AndroidManifest.xml:2-5`, guarded by `test/platform/release_permissions_test.dart`.
- [x] **Should** *(this branch)* Removed the unused `android.permission.NFC` and `android.hardware.nfc` declarations. No Dart or Kotlin code uses NFC.
- [ ] **Should** The Android label is "Win The Year" (`AndroidManifest.xml:9`); iOS says "Win the Year". Pick one.
- [ ] **Should** Android 13+ needs a runtime `POST_NOTIFICATIONS` request. `flutter_local_notifications` declares it; check that the onboarding asks on Android too.

## 3. Reliability

### 3.1 Crash reporting and error handling

- [ ] **Must** Decide on crash reporting. Today there is none: no `FlutterError.onError`, no `PlatformDispatcher.instance.onError`, no SDK (`lib/main.dart:13-38`). At minimum, use Xcode Organizer crash logs (no SDK, no label change). Better: Sentry or Crashlytics with PII scrubbing, then add "Crash Data" to both privacy labels and the policy's "What we do not collect" list (`web_invite/privacy/index.html`).
- [x] **Should** Startup steps catch their own errors and never block the first frame (`lib/app/bootstrap.dart:25-29,167-174`).
- [x] **Should** Release builds show friendly error text only (`lib/app/errors.dart:10-36`).
- [ ] **Should** Install global handlers in `main()` that log uncaught errors (and forward them to the crash SDK once chosen).

### 3.2 Offline behaviour

- [ ] **Should** Tasks, notes and trackers read and write Supabase directly (`lib/data/tasks/tasks_providers.dart:16-23`). Offline, writes fail with "You're offline" (`lib/app/errors.dart:11-12`). Only crew session ends are queued for later (`lib/features/social/crew_session_service.dart:137,489-512`), and reflections keep a device cache. Document this in the App Store description or add a write queue later.
- [ ] **Nice** Test the main flows in airplane mode on a device before each release.

### 3.3 Backups

- [ ] **Must** Check the Supabase plan. The Free plan has no downloadable backups and pauses idle projects. The Pro plan has daily backups (7 days); Point-in-Time Recovery is an add-on. For a paid launch, use Pro or higher. Evan decides (billing).
- [ ] **Should** Keep an off-site logical backup (`supabase db dump`) on a schedule, stored encrypted, and test one restore into a scratch project.

### 3.4 Environments

- [ ] **Must** There is one Supabase project for development and production (`supabase/.temp/project-ref` before this branch; `assets/env` has one URL). Create a separate production project (or a staging project) so testing never touches real users. Then use `--dart-define-from-file=env/prod.json` style files per build.
- [ ] **Should** Add Flutter flavors or at least per-environment env files, so the bundle id, app name and Supabase URL can differ between staging and production.
- [ ] **Should** Edge Function secrets (`OPENAI_API_KEY`, APNs key, SIWA key) per project; list them in one doc. `docs/AI_COMMANDS_SETUP.md` and `docs/REMOTE_FOCUS_PUSH_SETUP.md` cover parts.

### 3.5 Release pipeline and versioning

- [x] **Should** CI covers analyze, unit and widget tests, SQL tests, Deno tests and unsigned iOS and macOS builds (`.github/workflows/ci.yml`).
- [ ] **Must** iOS: Release uses `RunnerRelease.entitlements` with `aps-environment = production` (`ios/Runner/RunnerRelease.entitlements:5-6`, `project.pbxproj:1277`). The team is `W27R4MDT29` (`project.pbxproj:1037`), the personal team. After the LLC account exists, signing moves to it (see section 4). The Family Controls distribution entitlement must be approved for that team.
- [ ] **Must** Android (only if shipping): release is signed with the **debug key** (`android/app/build.gradle:53-58`). Create an upload key, store it outside the repo, and enroll in Play App Signing. The application id is `com.wintheyear.win_flutter` (`build.gradle:44`), different from iOS `com.wintheyear.app`; it cannot change after the first upload.
- [ ] **Must** The app also builds for iPad (`TARGETED_DEVICE_FAMILY = "1,2"`, `project.pbxproj:1182`), so App Review needs iPad screenshots and a working iPad layout, or limit it to iPhone.
- [ ] **Should** Database migrations reach production by hand (`supabase db push`). Write the order: migrate, deploy functions, then release the app, and check that the old app still works with the new schema.
- [ ] **Should** Versioning: `1.0.0+11` (`pubspec.yaml:19`). Keep the build number increasing per upload; tag each release in git (`v1.0.0+11`). Several local copies (`winFlutter-build-8`, `-build-11`, `-release`) suggest manual builds; a tag makes the source of each build clear.
- [ ] **Nice** Fastlane or Xcode Cloud for signed TestFlight builds from a tag.

## 4. Business items Evan must handle

Listed only. None of these can be done in code.

- [ ] Form the LLC (state of formation, registered agent, operating agreement, EIN).
- [ ] Get a D-U-N-S number for the LLC (Apple requires it for an organization account).
- [ ] Move the Apple Developer account to the LLC (convert the individual account to an organization, or enroll the LLC and transfer the app). Ask Apple first: an app transfer changes the team, and Sign in with Apple user ids and the Family Controls entitlement are tied to the team.
- [ ] Move or create the Google Play developer account under the LLC (organization account, D-U-N-S also required), if Android ships.
- [ ] Move the Supabase organization, OpenAI account, domain and GitHub Pages site to accounts the LLC owns, with the LLC's billing.
- [ ] Decide who publishes the privacy policy and terms (the LLC), on which domain, and have a lawyer review them.
- [ ] Set up a support email on the LLC's domain that someone reads (it replaces `CONTACT_EMAIL`), and a support URL for the App Store listing.
- [ ] Health data question: the app does not ask for health data, but it is marketed with ADHD-friendly features (`docs/ADHD_EXECUTION_PRD.md`) and users can type health details into notes. HIPAA likely does not apply (no covered entity), but the FTC Health Breach Notification Rule and state laws (for example Washington's My Health My Data Act) might, depending on how the app is marketed. Ask a lawyer before using health claims in marketing.
- [ ] Business insurance (general and cyber liability) and a data breach response plan, since the policy promises breach notice (`web_invite/privacy/index.html`, "Security").
- [ ] Sign the Data Processing Addendums offered by Supabase and OpenAI under the LLC.

## Ranked summary

### Must before launch

1. Replace the placeholders on the live privacy and terms pages and name the LLC (2.3).
2. Separate production from development: a production Supabase project, and proof that it matches the migrations and has a private bucket (1.2, 3.4).
3. Production auth settings: redirect URLs, custom SMTP, password rules (1.4).
4. Backups on a plan that has them (3.3).
5. Crash reporting decision, and the privacy labels to match (3.1, 2.1).
6. Set `PRIVACY_POLICY_URL`, `TERMS_URL` and `INVITE_BASE_URL` for release (2.3).
7. App Store privacy label, age rating, iPad screenshots (2.1, 2.4, 3.5).
8. Signing under the LLC's team; Android upload key and Accessibility declaration if Android ships (3.5, 2.2).
9. Web account-deletion page for Play (1.5), if Android ships.

### Done in this branch

- Cross-user and anon RLS tests for 9 tables, and the `auth.users` foreign key guard (1.2).
- Release builds ignore `DEMO_MODE` (1.4).
- Android INTERNET permission, unused NFC permission removed, release permission tests (2.5).
- `supabase/.temp/` untracked (1.3).

### Should

Parent-ownership checks on `note_tags` and `tracker_tallies`; data export runbook; global error handlers; staging environment and flavors; migration and release runbook; git tags per release; CAPTCHA; remove dead Gemini and GitHub helpers; Android label and notification permission.

### Nice

In-app data export; MFA for admins; drop duplicate legacy policies; Fastlane or Xcode Cloud; airplane-mode test pass.
