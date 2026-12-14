# Launch readiness: round 1

Date: 2026-12-08. Branch: `feature/launch-ready`.

## Discovery summary

Three read-only audits covered UX and copy, App Store readiness, and correctness. The first launch on the simulator confirmed the main problem: a new user sees an unbranded "Method / Credentials" form, and the notification prompt shows on top of it (`screens/r0-first-launch.png`).

### App Store blockers

- The app has no in-app account deletion (guideline 5.1.1(v)).
- The app has no privacy policy link and no terms link.
- The 1024 px icon has an alpha channel.
- The Runner target has no `PrivacyInfo.xcprivacy`.
- The app stays on a white screen when it is offline. `bootstrap()` waits for 5 schema queries before `runApp`.
- The Family Controls distribution entitlement must be approved for the final bundle ids. The owner must do this in the Apple developer account.

### Dev features that users can reach

Pitch page, Feature request (PRD) tile with a broken route, Projects (an internal vision document), secret notes, the developer setup screen, demo controls text, the Linear integration, and Supabase or migration names in error text.

### Product gaps

- The app has no onboarding. The notification prompt fires before sign-in.
- A day has no visible win or loss result. The score card, streak and celebration hooks are empty or not reachable.
- Habits and reflections are stored only on the device.
- The clown cam uses a static overlay without face tracking. The photo goes only to the camera roll.
- The app does nothing when a user loses a day.

## Round plan

| Round | Scope |
|---|---|
| 1 | Hide dev features. Make startup safe offline. Use plain error copy. Add account deletion and legal links. Add a branded welcome, sign-in and onboarding flow. Fix the navigation names and order. |
| 2 | Add a face-tracked clown filter. Send the clown photo to the crew. Add a day result (win or loss), the loss alert to friends, a score card, streaks and a celebration. |
| 3 | Finish the prototype features (habits sync, rollups, reminders). Apply one visual identity. Do a full copy pass. Fix the data integrity bugs. Do a final review. |

## Owner decisions (these do not block the work)

1. The final bundle id. The current id is `com.wintheyear.winFlutter.dev`. You cannot change it after the first upload.
2. The URLs for the privacy policy and the terms.
3. The approval of the Family Controls distribution entitlement.
4. The deployment of the new Supabase migrations to the hosted project.
5. The real invite domain. The current value is `example.invalid`.
6. A demo account for App Review.
7. The hosted Site URL for the confirmation email link.

## Work done

### Dev features removed or hidden

- Deleted: the pitch page, the PRD feature request, Projects, the old home screen, and `assets/secret_notes.md`.
- The Linear integration shows only in debug builds or for admins.
- Release builds show a plain "Win the Year can't start" screen instead of the developer setup steps.
- Release builds show only generic error messages (`lib/app/errors.dart`). About 25 raw `$e` strings are replaced.

### Startup and notifications

- Each startup step has its own error guard. The app starts offline.
- The schema check runs only in debug builds, with a 5 s timeout.
- The app shows no notification prompt at launch. The prompt shows only when the user asks for a daily reminder.

### Account and legal

- Settings > Account > Delete account. The user types DELETE. The `delete_my_account()` function removes all user data (15 pgTAP tests).
- Privacy policy and terms links show in Settings, on the welcome screen and on the sign-in screen. `PRIVACY_POLICY_URL` is required in release builds (else the app shows "can't start"); `TERMS_URL` defaults to Apple's standard EULA.
- New `PrivacyInfo.xcprivacy`. The icons have no alpha channel. The NFC entitlement and the unused photo library read string are removed.

### Welcome, sign-in and onboarding

- A branded welcome screen with a year grid ("Day 342 of 365").
- A sign-in screen with separate "Create your account" and "Welcome back" modes. The magic link is an option.
- A 4-step onboarding for new accounts: how a day is won, the first Must-Wins, the daily reminder, and friends.
- Accounts made before 2026-12-08 skip the onboarding.
- The tabs are Today, Tasks, Focus and Settings.

## Validation

- `flutter analyze`: no errors. The 144 infos and warnings are old.
- `flutter test`: 204 tests pass (165 before this round).
- Simulator (iPhone 16): the welcome, sign-up and all 4 onboarding steps. The notification prompt shows only on step 3. If the user denies it, the step shows a notice and a "Continue" button (`screens/r1-onboarding-3-denied.png`).

## Moved to later rounds

- Round 2: the clown filter, the loss alert, the day result, streaks.
- Round 3: the ShieldConfig extension embed, `aps-environment` production, the local network keys only in debug builds, local data clean-up at sign-out, the design-system breaches, and the "Zombie tasks" copy.
