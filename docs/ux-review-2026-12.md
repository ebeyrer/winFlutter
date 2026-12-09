# UI/UX review — December 2026

Branch: `feature/ux-review`.

## 1. Changes on this branch

| Area | Before | After |
|---|---|---|
| Focus: first policy | "Create a policy" opened the empty policy list. The user then had to tap "+". | The button creates the policy and opens the editor. Save and Back return to the Focus dashboard. |
| Focus: no policy | The dashboard showed the full session form (duration, tasks, crew), which had no effect. | The dashboard shows one "Create a policy" button and one line of help. |
| Focus: policy list, empty | The text said "Tap + to create one." | The empty card has a "Create policy" button. |
| Policy editor title | "Edit Policy" for a new policy. | "New Policy" for a new policy. |
| Today: focus lane | Buttons wrapped as 1 + 4 + 2 + 1 on a phone. | One row of 5 equal timer presets (2, 10, 15, 25, 45 min). One row of 3 equal actions (I'm stuck, Switch task, Exit focus). |
| Tasks: "Nothing matches" | The button sent the user to Today. | The button clears the search and filters. If the filters are already at default, the card says "No open tasks" and keeps "Go to Today". |

Tests: `test/today/focus_action_lane_layout_test.dart` checks that the focus lane rows stay even at text scale 1.0 and 1.3.

Dead code removed: `focus_action_lane.dart` (939 lines), `im_stuck_sheet.dart`, `starter_step_sheet.dart`, `wrap_up_checklist_sheet.dart`, `reflection_card.dart`, `dumb_phone_countdown_card.dart` and `linear_issue_card.dart`. Nothing imported them.

### 1.1 Second pass (all findings below are fixed)

| Area | Change |
|---|---|
| Voice | A card above the mic shows "Listening…", the live words and a spinner. The preview sheet shows "You said" and the matched task or habit title. A part match shows "Closest match for …". |
| Voice | If the app finds no action, a SnackBar shows the words and a hint, with an "Examples" link. A long press on the mic also opens the examples. |
| Voice | The text is cleared before each attempt, so an old command cannot run again. The client falls back to local rules after 15 s. A silent attempt now stops (before, it stayed in "Listening" for 60 s). |
| Voice | Day words count only at the start of a command. "add task prep for tomorrow's call" no longer changes the day. This is fixed in the app and in `supabase/functions/_shared/heuristics.ts`. |
| Voice | Android: the `RecognitionService` query is in the manifest. |
| Focus | One name: "Focus" in all user-visible text. |
| Focus | The text says what is blocked on each platform (see 1.2). |
| Focus | "Photo check to end early" and "Start a 25-minute timer" are switches on the start card. They are no longer in Settings. |
| Today | "Details" is now "Note". "Move to other list" names the list. Task details opens with the named route. The "All tasks" icon is removed. |
| Today | "Add a tracker" opens the new-tracker editor in the Today tab. Save returns to Today. |
| Tasks | "+" and "Add a task" open a quick-add sheet (title, type, date) on the Tasks screen. |
| Tasks | Pull-to-refresh replaces the Refresh button. The sort sheet stays open until "Done". |
| Task details | "Close" is removed. The type selector has its own row. "Add due date" and "Due …" are used everywhere. The Linear card shows only to users who can see the Linear setting. |
| Social | Alert details open with `push`. Back returns to Alerts, then Settings. The username screen goes to the screen the user asked for. |
| Notes | "New note" opens a draft at once, with the type of the active filter. The draft is saved when the user types. An empty note that the editor created is deleted on exit. Older notes are never deleted on exit. Pull-to-refresh replaces Refresh. |
| Settings | "Full-width layout" and "One-hand mode" are under "Advanced". The Notes row says "Notes, inbox and projects". |

### 1.2 Android allowed apps (fixed)

- iOS blocks the apps that the user picks in the Screen Time picker (`RestrictionEnginePlugin.swift:287-305`). iOS ignores `policy.allowedApps`.
- Android blocks every app, except:
  - the allowed apps of the policy. The policy editor now has an "Allowed apps" card and a picker with search and app icons (`allowed_apps_picker.dart`).
  - the apps that always stay open: this app, system UI, the home screen, the default phone app and the enabled keyboards (`FocusApps.kt`). The Settings app is not in this list, because the user can turn off the Accessibility Service there.
- The new native method `listLaunchableApps` gives the picker its list. The manifest has the `<queries>` entries for the launcher and home apps (Android 11+).

Known problem: `flutter build apk` fails on this branch and on `release/testflight-build-3`. The project uses Gradle 7.6.3, AGP 7.3.0 and Kotlin 1.7.10, which are too old for Flutter 3.41. The Kotlin files compile without errors against `android.jar`, but the app is not tested on an Android device.

## 2. How voice works

### 2.1 User flow
1. Tap the mic button on Today. The tooltip says "Add tasks by voice".
2. The app asks for microphone and speech permission on first use.
3. Speak a command. Listening stops after 2 seconds of silence, or when you tap the button again. A 60-second timer is the upper limit.
4. The app sends the text to the `assistant` Supabase function. The function uses OpenAI `gpt-4o-mini` (12-second limit). If OpenAI fails, the function uses keyword rules. If the function call fails, the app uses a local copy of the keyword rules.
5. If the result has a real action, a "Preview assistant actions" sheet opens with Cancel and Run. A delete asks a second time.
6. The app shows "Done (N)" or the first error.

Limits: 5 actions for each command. 20 calls each minute for each user. Voice is on Today only. Voice needs sign-in and is off in demo mode.

### 2.2 Commands

| Action | Example |
|---|---|
| Change the day | "tomorrow", "yesterday", "2026-12-15 …" |
| Add a task | "add task call mom", "add nice to do laundry" (default type: Must-Win) |
| Complete or reopen a task | "complete task call mom", "uncomplete task …" |
| Delete a task | "delete task call mom" (asks to confirm) |
| Add a habit | "add habit meditate", "track water", "stretch every day" |
| Complete or undo a habit | "complete habit meditate", "undo habit meditate" |
| Add to the reflection | "note: felt great" |
| Replace the reflection | "set reflection: …" |

With OpenAI on, looser phrases also work, for example "remind me to buy milk tomorrow". Commands are English only.

### 2.3 Platforms
- iOS and macOS: permission strings are present.
- Android: `RECORD_AUDIO` and the `android.speech.RecognitionService` query are present. Test on an Android 11+ device to confirm.
- Web: a separate error path. Windows and Linux: no support.

### 2.4 Voice problems

All items found in the first pass are fixed (see 1.1). Voice is still on Today only, and commands are English only.
