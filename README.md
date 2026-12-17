## Win the Year (Flutter) — `win_flutter`

A mobile-first rebuild of the **Win the Year** daily execution app.

The app is designed to help you “win today” via:
- **Must‑Wins** (critical) + **Nice‑to‑Dos** (optional) per date
- **Habits** (global list) with per-day completion
- **Reflection** notes per date (auto-saves)
- **Focus mode (“Dumb Phone Mode”)** scaffolding for app restrictions (platform-dependent)
- **Assistant** (typed commands) that translates simple natural-ish input into deterministic actions

If you want the detailed product spec and scoring rules, start with `agentPrompt.md`.

### Table of contents
- **Start here**: [Project status](#project-status), [Quick start](#quick-start)
- **Tour**: [What’s implemented today](#whats-implemented-today), [Routing + auth gating](#routing--auth-gating)
- **Setup**: [Demo vs Supabase mode](#demo-vs-supabase-mode), [Environment configuration](#environment-configuration), [Supabase](#supabase-setup)
- **Assistant**: [AI Commands / Assistant](#ai-commands--assistant)
- **Focus**: [Restriction engine (Focus / Dumb Phone Mode)](#restriction-engine-focus--dumb-phone-mode)
- **Social**: [Social accountability](#social-accountability)
- **Dev guide**: [Project structure](#project-structure), [Common commands](#common-commands), [Troubleshooting](#troubleshooting)
- **Ops**: [Security & secrets](#security--secrets)

---

## Project status

This repo is an **active scaffold/MVP** with working navigation, auth gating, theme persistence, and a usable Today screen (local data) plus an Assistant UI.

- **Product spec (authoritative)**: `agentPrompt.md`
- **Buildout roadmap/checklist**: `IMPROVEMENTS_CHECKLIST.md`
- **Assistant deep dive**: `docs/AI_COMMANDS.md` + `docs/AI_COMMANDS_SETUP.md` + `docs/AI_COMMANDS_IMPLEMENTATION_REQUIREMENTS.md`

---

## Quick start

### Prerequisites
- **Flutter SDK** installed and on PATH (`flutter doctor` should be mostly green)
- Platform toolchains as needed:
  - iOS/macOS: Xcode + CocoaPods
  - Android: Android Studio / SDK
  - Web: Chrome
  - Windows: Visual Studio toolchain

### Install dependencies

```bash
flutter pub get
```

### Run

By default, demo mode is **off** (unless you explicitly enable it via `DEMO_MODE=true`).

```bash
flutter run
```

Optional (demo mode):

```bash
flutter run --dart-define=DEMO_MODE=true
```

### How to test with NTAG215

- Use a phone app like **NFC Tools** to format your NTAG215 as **NDEF** and write a simple Text or URI record.
- Run the app on a **physical** CoreNFC-capable iPhone (not the simulator) or an Android device with NFC enabled.
- In Xcode, enable the **NFC Tag Reading** capability for the iOS target if it isn't already set.
- Open the NFC scan screen and tap **Start Scan**, then hold the tag near the top of your phone to read the contents.

### Run on macOS from Cursor (Run/Debug button)

This repo includes Cursor/VS Code launch configs in `.vscode/launch.json`.

- In Cursor, open the **Run** panel and choose **Flutter: macOS**, then click **Run**.
- If you need a non-debug run: open the Command Palette → **Tasks: Run Task** → **Flutter: run macOS (no debug)**.

---

## What’s implemented today

High-signal “what works right now” snapshot:

- **Navigation**: `go_router` routes for Home, Today, Rollups, Settings, Focus, Auth, and Setup.
- **Auth gating**:
  - Demo mode: always treated as signed in.
  - Supabase not configured: routes redirect to Setup with instructions.
  - Supabase configured: Auth screen supports sign in / sign up / magic link.
- **Today screen**:
  - Date navigation (prev/next + date picker + go-to-today).
  - Local tasks (Must‑Win / Nice‑to‑Do): add/edit/move/delete + complete.
  - Local habits: add + daily completion toggles.
  - Reflection field: auto-saves on blur.
  - Assistant input: translates and executes allowlisted commands.
  - Focus mode UI: selects a current “focus task” and offers “Done / Pick different / Exit”.
- **Settings**:
  - Theme mode (system/light/dark) and palette swatches (Slate/Forest/Sunset/Grape).

If you’re looking for “what’s next”, the checklist is intentionally explicit: `IMPROVEMENTS_CHECKLIST.md`.

---

## Routing + auth gating

The routing model is intentionally strict so the app always lands in a coherent state:

- `DEMO_MODE=true` ⇒ signed in as a demo user (no Supabase required).
- If Supabase is not configured ⇒ redirect to `/setup`.
- Otherwise ⇒ require a Supabase session; redirect to `/auth` if signed out.

Implementation references:
- `lib/app/router.dart` (redirect rules)
- `lib/app/auth.dart` (demo mode vs setup-required vs real session)
- `lib/features/setup/setup_screen.dart` (user-facing setup instructions)

---

## Demo vs Supabase mode

This app can run in two broad modes:

- **Demo mode** (`DEMO_MODE=true`)
  - Designed for local/dev use without any Supabase project.
  - The app behaves as a “demo user”.
  - Note: demo persistence is currently evolving (see `IMPROVEMENTS_CHECKLIST.md` section 3).

- **Supabase mode** (configure `SUPABASE_URL` + `SUPABASE_ANON_KEY`)
  - Enables Supabase Auth and Supabase Edge Function calls (for the Assistant translator when enabled).
  - The Flutter app initializes Supabase only when both values are present.

---

## Environment configuration

The Flutter app reads environment values from **either**:

1) **Compile-time defines** (recommended for Web and CI)

```bash
flutter run \
  --dart-define=SUPABASE_URL=... \
  --dart-define=SUPABASE_ANON_KEY=... \
  --dart-define=DEMO_MODE=false
```

2) **Local dotenv file**: `assets/env` (git-ignored)

- Copy: `assets/env.example` → `assets/env`
- Fill in values

Notes:
- On **Flutter Web**, the app intentionally does **not** load `assets/env` (to avoid noisy missing-asset console errors). Use `--dart-define` for web.
- See the source of truth for env precedence in `lib/app/env.dart` and `lib/main.dart`.

---

## Supabase setup

At minimum (for auth + configured client initialization), you need:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`

The longform backend schema + behavior expectations (tasks/habits/reflections/scoring) are documented in:
- `agentPrompt.md` (tables, RLS expectations, scoring model)

### Run with Supabase configured

```bash
flutter run
```

If Supabase is not configured, the Auth screen will show a warning banner and sign-in actions are disabled (by design).

---

## AI Commands / Assistant

The Assistant is intentionally designed with guardrails:
- **Server translates** transcript → allowlisted structured commands
- **Client executes** those commands through trusted app code paths (deterministic)

In Flutter:
- UI + execution live on the Today screen (`lib/features/today/today_screen.dart`)
- The client chooses translation strategy:
  - **Remote translator** via Supabase Edge Function (when Supabase is configured and demo mode is off)
  - **Local heuristic fallback** otherwise

### Supabase Edge Function (`assistant`)

Edge function implementation:
- `supabase/functions/assistant/index.ts`

Local serve (requires Supabase CLI):

```bash
supabase functions serve assistant --no-verify-jwt
```

`--no-verify-jwt` is for local serve only. Deploy without it: `supabase/config.toml` sets `verify_jwt = true` for `assistant` and `apple_siwa`.

Deploy:

```bash
supabase functions deploy assistant
```

Where configuration lives:
- **Flutter app does NOT need OpenAI keys**
- OpenAI + guardrails are configured as **Supabase Function environment variables**

Common Function env vars (set in Supabase for the deployed function):
- Required:
  - `SUPABASE_URL`
  - `SUPABASE_ANON_KEY`
- Optional (recommended):
  - `OPENAI_API_KEY` (enables LLM translation; otherwise heuristic fallback)
  - `OPENAI_MODEL` (default: `gpt-4o-mini`)
  - `ASSISTANT_ALLOWED_ORIGINS` (Origin allowlist; unset = loopback origins only, so a web client needs it)
  - `ASSISTANT_RPM` (per-user rate limit; default `20`)
  - `ASSISTANT_MAX_TRANSCRIPT_CHARS` (default `2000`)
  - `ASSISTANT_OPENAI_TIMEOUT_MS` (default `12000`)
  - `ASSISTANT_DEBUG` (`true` to include debug output; never includes secrets)

Details:
- `docs/AI_COMMANDS_SETUP.md` (how to run/deploy + env vars)
- `docs/AI_COMMANDS_IMPLEMENTATION_REQUIREMENTS.md` (portable contract + safety model)

---

## Restriction engine (Focus / Dumb Phone Mode)

This repo includes a platform abstraction for enforcing focus restrictions:
- Dart interface: `lib/platform/restriction_engine/restriction_engine.dart`
- Method channel implementation: `lib/platform/restriction_engine/restriction_engine_channel.dart`
- Channel name: `win_flutter/restriction_engine`

### iOS (Screen Time)
- Native plugin scaffold: `ios/Runner/RestrictionEnginePlugin.swift`
- Uses Screen Time frameworks when available (`FamilyControls`, `ManagedSettings`, `DeviceActivity`)
- **Important**:
  - Screen Time authorization is not supported in the iOS Simulator; use a physical device.
  - Missing entitlements/capabilities can cause authorization failures.

### Android (AccessibilityService)
- Method channel handler: `android/app/src/main/kotlin/com/wintheyear/win_flutter/MainActivity.kt`
- Stores session configuration in SharedPreferences for a native AccessibilityService to enforce.
- There is additional Android focus engine code under:
  - `android/app/src/main/kotlin/com/wintheyear/win_flutter/focus/`

This feature is still evolving; expect behavior and UX to change as focus policies and allowlists are refined.

---

## Social accountability

Friends can watch your focus sessions. If you quit early, they get a push message.

### What it does
- You choose a unique username (3 to 20 characters: `a-z`, `0-9`, `_`).
- You add friends with a search, an invite link or a contacts match.
- You pick a crew (a group of friends) before a focus session starts.
- If you quit early, each crew member gets this push: "{name} quit focus {n} min early."
- If no end report arrives 30 minutes after the planned end, each crew member gets this push: "{name} never checked in from focus." A job on the server (`detect_went_dark`) checks each minute. See section 6.2 of `docs/REMOTE_FOCUS_PUSH_SETUP.md`.
- A crew member can answer a quit alert with one of 8 image reactions.
- The push messages are visible APNs pushes. The version supports iOS only. Other platforms do nothing.

### User flow
1. Open **Settings**, then **Friends** (or **Alerts**) in the **Social** section. If you have no username yet, the app redirects you to the username screen. Choose a username.
2. Add a friend. The friend accepts the request.
3. Start a focus session. Pick the crew in the crew sheet and tap **Done**.
4. While the app is in the foreground, it sends a heartbeat every 5 minutes. The server does not use the heartbeat for alerts.
5. If you quit early, the crew gets the alert. Each member can send a reaction.
6. You get a push when a friend reacts to your quit.

### Where the code lives
- `lib/features/social/` and `lib/features/social/ui/`: screens, crew picker, crew session service, contacts reader.
- `lib/data/social/`: models, providers and the Supabase repository.
- `lib/platform/push/`: push permission and tap routing.
- `lib/platform/deep_link/`: invite link and Universal Link routing.
- `ios/Runner/PushNotificationsPlugin.swift` and `ios/Runner/SceneDelegate.swift`: native push and link code.
- `supabase/migrations/20261204000001_social_graph.sql`, `20261204000002_crew_sessions.sql`, `20261204000003_social_push_triggers.sql`, `20261204000004_went_dark_check_in.sql`: tables, RPCs, the `detect_went_dark` function (not scheduled) and the push triggers.
- `supabase/functions/social_push/`: the Edge Function that sends the pushes.
- `supabase/tests/`: pgTAP tests.
- `web_invite/`: the invite web page and the `apple-app-site-association` file.
- `tools/push_samples/quit_alert.apns` and `tools/gen_reaction_placeholders.py`: a test push and the placeholder art script.
- `docs/superpowers/specs/2026-12-04-social-accountability-design.md`: the design.

### Setup
Follow section 6 of `docs/REMOTE_FOCUS_PUSH_SETUP.md`.

### Placeholders that remain
The owner must replace these values before release:
- `INVITE_BASE_URL`. Release builds require it (`lib/app/env.dart`); debug builds fall back to `https://example.invalid/add/`.
- `ios/Runner/Runner.entitlements` has no Associated Domains entry yet. Add `applinks:YOUR_DOMAIN` when the domain exists.
- `INVITE_DOMAIN` and `APP_STORE_URL` in `web_invite/index.html`.
- The app ID in `web_invite/.well-known/apple-app-site-association`. It uses the dev bundle ID.
- The 8 reaction images in `assets/reactions/`. They are placeholders.
- `CONTACT_EMAIL`, `OWNER_NAME` and `GOVERNING_STATE` in `web_invite/privacy/` and `web_invite/terms/`, then `PRIVACY_POLICY_URL` and `TERMS_URL` once they are hosted.

Some checks were never run: the pgTAP tests, the iOS build and the two-device test. Section 6 of `docs/REMOTE_FOCUS_PUSH_SETUP.md` lists them.

---

## Project structure

High-level layout:
- `lib/app/`: app composition + env/auth/router/theme/bootstrap
- `lib/features/`: screens and feature logic (Today, Rollups, Settings, Focus, Auth, Setup)
- `lib/ui/`: shared UI primitives (scaffold, spacing, components)
- `lib/assistant/`: assistant models/client/executor/matching
- `lib/platform/`: platform abstractions and channels (restriction engine)
- `supabase/functions/`: Supabase Edge Functions (assistant, remote focus push, social push)
- `assets/`: local env + any bundled assets
- `docs/`: assistant docs and implementation requirements
- `test/`: unit/widget tests

---

## Common commands

### Get packages

```bash
flutter pub get
```

### Run

```bash
flutter run
```

### Run in demo mode

```bash
flutter run --dart-define=DEMO_MODE=true
```

### Run on web (use `--dart-define` for env)

```bash
flutter run -d chrome --dart-define=DEMO_MODE=true
```

### Run tests

```bash
flutter test
```

---

## Security & secrets

- `assets/env` is **git-ignored** and should contain any local development secrets.
- `assets/env.example` is safe to commit and should contain only placeholders.
- **OpenAI keys never belong in the Flutter app**. If you enable LLM translation, set `OPENAI_API_KEY` on the **Supabase Edge Function** environment instead.
- If you’re publishing screenshots/logs, avoid including `SUPABASE_ANON_KEY` or any JWTs.
- `tools/secret_scan/run.sh` (first step of the CI `app` job) fails if a service role key, OpenAI key or private key appears in `lib/`, `assets/` or the native projects.
- Every table in `public` must have RLS on. `supabase/tests/security_hardening_test.sql` checks this, plus `search_path` on every `SECURITY DEFINER` function, and fails CI when a new migration misses either.

What is **not** protected on the device (by design today):
- **Demo mode** (`DEMO_MODE=true`) keeps tasks, habits, reflections and notes as plain JSON in SharedPreferences / UserDefaults. Do not use demo mode for real personal data. Supabase mode keeps the session in the Keychain (`SecureSessionStorage`).
- **Focus restrictions** are friction, not a lock. On a rooted Android device or with a debugger, the session state in SharedPreferences (`allowedAppsJson`, `cardRequired`, `emergencyUntilMillis`) can be edited. The iOS Screen Time selection lives in App Group UserDefaults and is not secret.

---

## Troubleshooting

### “Supabase isn’t configured” banner
- Add `SUPABASE_URL` and `SUPABASE_ANON_KEY` via `assets/env` or `--dart-define`.
- Confirm you’re not relying on `assets/env` on Flutter Web (it’s skipped on purpose).

### iOS Screen Time authorization fails
- Run on a **physical device** (simulator cannot authorize Family Controls).
- Confirm your Xcode project has the required capabilities/entitlements for Screen Time.

### Android focus restrictions don’t apply
- Ensure the AccessibilityService is enabled (the app will route you to Accessibility settings).
- Verify the app is running a build variant that includes the focus engine service.

---

## Where to go next

- **Buildout roadmap**: `IMPROVEMENTS_CHECKLIST.md`
- **Authoritative product spec**: `agentPrompt.md`
- **Assistant docs**: `docs/AI_COMMANDS_SETUP.md`