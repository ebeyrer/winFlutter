# Win the Year: project code review, 2026-12-18

Scope: whole repository at `main` (`9e8c1f3`), branch `chore/code-review`, issue #64. Read-only review: nothing was changed except this file.

## Overall assessment

The backend is in good shape. Every public table has row-level security, every client-callable database function takes the user from `auth.uid()`, and the three trigger-invoked edge functions reject anything but the service role key. No critical finding and no cross-user data leak was found.

The main risks are in the client:

- **Tasks are online-only for signed-in users.** A failed load looks like an empty day, a failed check-off reverts silently, and the server settles the day as a loss at 03:00.
- **Every auth event rebuilds the router.** A token refresh (about hourly) can throw the user back to Today and drop unsaved input.
- **The app is not ready for App Store submission.** The release checklist still has open "Fail" rows that only the owner can close.

The simplify merge (PR #62) left stale routes, dead desktop shortcuts and about 600 lines of unreachable files, but no broken primary flow was found on iPhone.

Counts: 0 critical, 3 high, 15 medium, 4 low.

### How findings were verified

- **Read**: I opened the code and followed the call.
- **Run**: confirmed by executing a test.
- **Delegated**: found by a delegated reviewer that read the code; I spot-checked the load-bearing lines but did not re-trace every reference.

`flutter analyze --no-fatal-infos` passes (312 infos, no warnings or errors). `flutter test` passes: 857 passed, 5 skipped, 0 failed (the README and checklist still say 783 and 787). The pgTAP and Deno suites were not run.

Items marked **Owner decision** need a product or business choice before code.

---

## Findings

### R1. High. Signed-in task data is online-only, and a failed load looks like an empty day

Verified: read.

**Where**
- `lib/features/today/controllers/today_tasks_controller.dart:247-259`: `catch (_) { state = state.copyWith(isLoading: false); }`. `TodayTasksState` has no error field.
- `lib/features/today/controllers/today_tasks_controller.dart:332-385`: a failed toggle sets `state = previousState` and returns `false`.
- `lib/features/today/today_screen.dart:2581`: the row calls `onToggle(task.id)` and ignores the result.
- `lib/features/score/score_providers.dart:22-27` and `lib/features/score/day_ledger.dart:133-137`: results and ledger return `[]` on error.
- `supabase/migrations/20261208000003_day_task_ledger.sql:196-201, 247-254`: the day settles once at 03:00 local, `on conflict do nothing`.

**What is wrong**
In Supabase mode there is no local cache and no write queue for tasks (reflections have one in `lib/data/reflections/reflection_store.dart`; tasks do not). Load errors are swallowed into the same state as "no tasks".

**Failure scenario**
1. The user opens the app on a train with no signal. Today shows an empty day with first-run prompts, streak 0, and the comeback lookup fires.
2. They finish a Must-Win and tap the check. It animates, then un-checks with no message.
3. They do not reopen the app before 03:00. The server records a loss. The result is permanent, and the streak ends.

A knock-on effect: `lib/features/reminders/reminders.dart:60-72` plans from `total: 0`, so the user can get "Pick today's Must-Wins" on a day that has a plan.

**Fix**
1. Add `loadError` to `TodayTasksState` (or move to `AsyncNotifier`) and show an error state with Retry on Today. Let `myDayResultsProvider` throw so Progress shows an error instead of zeros.
2. Show a snackbar when a toggle fails.
3. Cache the last loaded tasks per day on the device and show them while offline.
4. **Owner decision:** whether to queue completions offline and send them on reconnect. If yes, the 03:00 settle also needs a rule for late completions (see R13).

**Test**
A fake `TasksRepository` that throws: expect an error state, not `tasks: []`; expect no reminder planned for that day; expect a snackbar after a failed toggle.

---

### R2. High. Every auth event builds a new GoRouter and rebuilds the per-day controllers

Verified: run (delegated reviewer's scratch test produced 4 distinct routers after 3 same-user emissions) and read.

**Where**
- `lib/app/auth.dart:26-52`: a new `AuthState` is emitted on every `onAuthStateChange` event, including `tokenRefreshed`.
- `lib/app/auth.dart:81-135`: `AuthState` has no `==` or `hashCode`.
- `lib/app/router.dart:83-84`: `routerProvider` does `ref.watch(authStateProvider)`, so it returns a new `GoRouter`. The old one is never disposed.
- Same watch in `today_tasks_controller.dart:70`, `today_controller.dart:26`, `today_focus_controller.dart:21`, `focus_providers.dart:27`, `task_realtime_provider.dart:54`.

**Failure scenario**
The user is typing a note, or is half way through Close the day, when the JWT refreshes. `MaterialApp.router` receives a new `routerConfig` that starts at `/today`. The screen and its unsaved text are gone. At the same moment every live day controller is recreated and refetches, and the realtime channel resubscribes. The navigation reset itself was not reproduced end to end on a device; the router replacement was.

**Fix**
1. Give `AuthState` value equality.
2. In `routerProvider`, stop watching auth. Read it inside `redirect` with `ref.read`; `_routerRefreshNotifierProvider` already triggers the refresh. Add `ref.onDispose(router.dispose)`.
3. In the controllers, watch `authStateProvider.select((a) => (a.value?.isSignedIn, a.value?.userId))`.

**Test**
Container test: `identical(router1, router2)` after two same-user emissions. Widget test: sit on `/settings/notes/new`, emit a refresh, assert the location is unchanged.

---

### R3. High. Release blockers on the checklist are still open. Owner decision

Verified: read (`docs/RELEASE_CHECKLIST.md`, `web_invite/`).

**Where and what**
- Release env lacks `PRIVACY_POLICY_URL` and `INVITE_BASE_URL`. A release build without them shows "Win the Year can't start" (`lib/app/env.dart:58-70`). `tools/release.sh` refuses to build, so this blocks rather than ships.
- Public pages still hold placeholders:
  - `web_invite/index.html:100-101`: `idAPP_STORE_ID`, `example.invalid`. The download button on every invite link is dead.
  - `web_invite/privacy/index.html:83, 205, 221` and `web_invite/terms/index.html:79, 104, 146, 152, 161`: `CONTACT_EMAIL`, `OWNER_NAME`, `GOVERNING_STATE`.
- No support page (`/winFlutter/support/` is 404). App Store Connect requires one.
- `TERMS_URL` is unset, so the app links Apple's standard EULA although it has user content (guideline 1.2).
- No App Review demo account. Family Controls distribution entitlement not confirmed for the app and both shield extensions. iPad is targeted but untested.
- The checklist itself is stale: it says "main at `cfb3142`" and "787 tests"; the README says 783; the suite now has 862 (857 passed, 5 skipped). Builds 8 to 11 have no tags.

**Fix**
Fill in the pages and env, publish a support page, create the demo account, then update the status column. Add a CI step that fails on `APP_STORE_ID|CONTACT_EMAIL|OWNER_NAME|GOVERNING_STATE|example\.invalid` under `web_invite/`, and run `tools/release.sh --dry-run` against a sample env in CI.

**Test**
`tools/release.sh --dry-run` passes with no "Fail" row; the grep step is green.

---

### R4. Medium. Friend requests have no per-sender limit, and every profile is readable

Verified: delegated; I confirmed the `using (true)` policy and that `rate_limit_check` is only used by `match_contacts`.

**Where**
- `supabase/migrations/20261204000005_social_fixes.sql:30-106` (`send_friend_request`): no rate limit.
- `supabase/migrations/20261204000001_social_graph.sql:98-103`: `profiles_select_authenticated ... using (true)`.
- `supabase/migrations/20261215000001_crew_integrity.sql:525-528` (`remove_friend`) allows remove and re-request.
- `supabase/functions/social_push/policy.ts:329-334`: the only cap is 6 per hour per pair.

**Failure scenario**
One account lists every `user_id` from `profiles`, then calls `send_friend_request` for each. Every user gets a push with an attacker-chosen display name. Remove and re-send repeats it. The same policy lets a blocked user confirm they were blocked (`request_not_allowed` at `social_fixes.sql:63`).

**Fix**
Add `rate_limit_check('friend_request:' || v_me, 3600, 20)` plus a daily cap to `send_friend_request`. Notify once per pair per 7 days. Restrict the profiles policy to self, friends and pending-request parties, and keep `search_profiles` as the lookup path. Return the same result for blocked and not-found.

**Test**
pgTAP: the 21st request in an hour raises `PT429`; send, remove, send yields one `friend_request_events` row; a stranger selecting from `profiles` sees 0 rows.

---

### R5. Medium. A reported clown photo can be removed or swapped by its owner, and photo expiry is not enforced by policy

Verified: delegated; I confirmed the storage select policy.

**Where**
- `supabase/migrations/20261210000001_security_fixes.sql:31-39`: owner delete policy on `clown-photos`.
- `supabase/functions/clown_photo_expiry/index.ts:78-84, 99-104`: the move to `review/` happens only at expiry; a failed move falls through to delete.
- `supabase/migrations/20261208000002_day_results.sql:509-524`: `exists (select 1 from public.quit_alerts a where a.photo_path = objects.name)` with no `photo_expires_at` check.

**Failure scenario**
A user reports a photo. For up to 24 hours the file stays in the owner's folder, where the owner can delete it or upload a harmless image over it. The moderator reviews the wrong image. Separately, if pg_cron, Vault or the edge function is down, crew members can read the photo indefinitely, against the "deleted after 24 hours" promise in the privacy page.

**Fix**
Move the photo to `review/` at report time. Exclude reported paths from the owner's delete and update policies. On a failed move, retry instead of deleting. Add `and a.photo_expires_at > now()` to the read policy.

**Test**
pgTAP as owner: delete and update on a reported path affect 0 rows. pgTAP as crew member: 0 rows for an expired photo. Deno: a failed move is not in the delete batch.

---

### R6. Medium. Stake details and report flags are exposed through table-level SELECT. Owner decision on invite visibility

Verified: delegated; I confirmed the grant and policy at `20261204000002_crew_sessions.sql:157-167`.

**Where**
- `supabase/migrations/20261204000002_crew_sessions.sql:157-167`: table-wide `grant select` plus `is_crew_member(session_id)`.
- `supabase/migrations/20261215000003_crew_consent.sql:120-141`: `is_crew_member` accepts any status except `declined`.
- `supabase/migrations/20261215000002_push_privacy.sql:243-245`: `photo_reported_at`, `review_photo_path` added to `quit_alerts`, readable by the owner.
- `supabase/functions/social_push/index.ts:330-339`: the referee push carries amount and charity before acceptance.

**Failure scenario**
An invited member who has not answered queries `crew_sessions` directly and reads `stake_cents`, `stake_charity`, `stake_referee_id` and `task_title`. The RPC `my_crew_invites` hides these on purpose, and `web_invite/privacy/index.html` says only people who accepted get them. Separately, the owner of a reported photo can read `photo_reported_at` and, in a small crew, infer who reported.

**Fix**
Revoke table SELECT on both tables and grant an explicit column list. Move the moderation fields to a service-only table. Decide whether invited members may see the task title, then align the code or the policy text.

**Test**
pgTAP: an invited member selecting `stake_cents` gets 42501; the owner selecting `photo_reported_at` gets 42501.

---

### R7. Medium. Account deletion can leave photo files behind, and Apple revocation is best-effort

Verified: read.

**Where**
- `supabase/migrations/20261216000001_data_retention.sql:291-303`: SQL delete on `storage.objects`; the comment above it says a SQL delete leaves the file.
- `lib/features/account/account_deletion_service.dart:68-87`: photo delete and Apple revoke failures are caught and ignored, then the RPC runs.
- `supabase/functions/apple_siwa/handler.ts:170-173`: a failed revoke returns `200 { revoked: false }`.

**Failure scenario**
The Storage API call fails (network blip). The RPC deletes the rows, so the bytes stay with nothing pointing at them. For Apple, a failed revoke is followed by deletion of the stored token, so it can never be revoked. The privacy page promises both.

**Fix**
In `delete_my_account`, queue each own-folder object in `clown_photo_removals` with `remove_after = now()` instead of the SQL delete. Move unrevoked Apple tokens to a service-only retry table drained by cron.

**Test**
Extend `supabase/tests/data_retention_test.sql` to expect a removal row per object. Add a handler test that a failed revoke leaves a retry record.

---

### R8. Medium. Assistant function has no real spend cap, and its limiter fails open

Verified: read (`_shared/rate_limit.ts:116-126`); the rest delegated.

**Where**
- `supabase/functions/_shared/rate_limit.ts:116-126`: on a DB error, `catch (_) {}` falls through to a per-isolate memory limiter.
- `supabase/functions/assistant/index.ts:160-168, 193-199, 218-221`: 20 requests per user per minute is the only limit; the size check trusts `content-length`.

**Failure scenario**
Signup is open. One account can make about 28,800 OpenAI calls a day; several accounts multiply it. If `rate_limit_check` errors, there is effectively no limit. A chunked body skips the size check.

**Fix**
Add per-user and global daily caps. Return 503 when the DB limiter errors and `OPENAI_API_KEY` is set. Read the body with a hard byte cap. Move the IP limiter after auth.

**Test**
Extract the handler as `apple_siwa` does. Deno tests: 429 on the daily cap, 503 on limiter error, 413 on an oversize chunked body.

---

### R9. Medium. Habits and focus policies live only on the device, and sign-out deletes them. Owner decision

Verified: read.

**Where**
- `lib/data/habits/habits_providers.dart:7-10`: always `LocalHabitsRepository`, keys without a user id.
- `lib/features/focus/focus_providers.dart:16-19`: focus policies always local.
- `lib/features/account/sign_out_service.dart:126-134`: removes every non-device key. `test/account/sign_out_service_test.dart:301` asserts it.
- The server has `habits` and `habit_completions` tables with RLS (`20250118_000001_core_tables_rls.sql:65-`), which the app never uses. The privacy page lists habits as stored data.

**Failure scenario**
A user signs out and back in, or installs on a second device. Tasks and reflections return; habits, habit history and block lists are gone. The new daily score weights habits at 30% (`lib/features/rollups/daily_scores.dart:34`), so the same day scores differently per device.

**Fix**
Add Supabase repositories behind the existing interfaces. As a minimum, key the local data by user id and keep it across sign-out.

**Test**
Sign out then sign in: habits are still present.

---

### R10. Medium. Close the day copies tasks by title and trusts the clock at open. Owner decision

Verified: read.

**Where**
- `lib/features/review/close_day_screen.dart:25-27`: `date = DateTime.now()` fixed when the screen opens.
- `lib/features/review/close_day_screen.dart:63-87`: carried tasks are created on tomorrow with `controller.addTask(title:, type:)`.
- `lib/features/review/review_plan.dart:36-56, 40`: `valid` requires 1 to 3 Must-Wins.

**What is wrong**
1. **Carry-over loses data.** A carried task is a new row with only the title. Subtasks, notes, estimate, starter step, goal date and the Linear link stay on the old task. The other carry path (the morning rollover, `today_tasks_controller.dart:864-919`) moves the real row, and the server ledger already keeps the loss on the old day when a Must-Win moves. So the two paths disagree.
2. **After midnight it closes the wrong day.** Opened at 00:30, "today" is the new, empty day and "tomorrow" is the day after.
3. **A reflection alone cannot be saved.** The button stays disabled until tomorrow has at least one Must-Win.
4. A duplicate title on tomorrow is matched by lower-cased title, so two different tasks with the same title collapse into one.

**Failure scenario**
The user has a Must-Win with five subtasks and a Linear link, taps Close the day at 21:00 and carries it. Tomorrow shows a bare title. The original, with its subtasks, stays unfinished on yesterday and later appears in zombie-task cleanup.

**Fix**
Decide between copy and move. If move: call `moveTasksToDate` for carried tasks (the ledger keeps today's loss). If copy stays: copy details and subtasks. Before 03:00, offer to close yesterday. Allow saving a reflection with no plan.

**Test**
Extend `test/review/close_day_test.dart`: a carried task keeps its subtasks and details; with the clock at 00:30 the screen reviews yesterday.

---

### R11. Medium. A notification tap on a cold start is never consumed, and then blocks later taps

Verified: read.

**Where**
- `lib/app/bootstrap.dart:93-99`: sets `pendingNotificationRouteProvider` before `runApp`.
- `lib/app/app.dart:20-24`: `ref.listen` only, which does not fire for the initial value.
- `lib/app/app.dart:36-41`: the post-frame catch-up reads only `pendingDeepLinkRouteProvider`.

**Failure scenario**
The app is killed. The user taps "Focus session complete" (payload `/focus`). The app opens on Today. The provider keeps `/focus`, so the next warm tap with the same payload sets an equal value, nothing notifies, and nothing navigates. All day reminders use payload `/today`, so after one cold-start tap, reminder taps from another tab stop navigating.

**Fix**
Consume both providers in the post-frame block, or merge them into one pending-route provider.

**Test**
Copy `test/app/app_root_deep_link_test.dart` with `pendingNotificationRouteProvider` preset before pump.

---

### R12. Medium. Smart reminders stop after seven days away, and carry stale counts. Owner decision

Verified: read.

**Where**
- `lib/features/reminders/planner.dart:12-14` and `reminders.dart:56-72`: one-shot notifications for today + 6 days, re-planned only while the app runs.
- `lib/platform/notifications/notification_service.dart:264-297`: the old repeating scheduler (`scheduleDailyReminder`) is now called only by tests. Its Android channel `morning_reminder` is still created at `:98-105`.
- `notification_service.dart:254`: every reminder uses payload `/today`, including "Close the day".
- `reminders.dart:62-69`: the Must-Win count does not exclude deleted tasks, unlike `DayTally.of`.

**Failure scenario**
The user drifts away for eight days. Before the merge the morning reminder repeated daily; now the last one fires on day seven and the app goes silent, at the moment a reminder matters most. Also, the afternoon text "2 Must-Wins left" is fixed at the last app open, so it fires even if the user finished them on the Mac.

A cost side: `_planProvider` keeps seven day controllers alive from startup, which is seven task queries at launch (and again on each auth event, see R2).

**Fix**
Keep a repeating fallback for the morning and evening slots beyond the seven-day window. Use a single ranged count query in place of seven controllers. Route the evening reminder to `/today/close`. Delete `scheduleDailyReminder` and the old channel.

**Test**
Planner test: with no app open for 10 days, a reminder is still pending on day 9. Counting fake repo: one query at startup.

---

### R13. Medium. The server settles only yesterday, once

Verified: read.

**Where**
- `supabase/migrations/20261208000003_day_task_ledger.sql:194-201`: `v_day := v_local::date - 1`.
- `:176-180`: users whose `day_settings.timezone` is null are skipped.
- `lib/features/score/day_score.dart:129-134`: a past day older than yesterday with no server row is "no plan".

**Failure scenario**
The hourly job fails for a day (pg_cron paused, project paused on the free plan), or the time zone sync never succeeded for a user. Those days never get a result. A won day silently disappears from the year grid and the streak; nothing reports it.

**Fix**
Loop over the last few unsettled days (the ledger is kept 14 days, so up to 14). Add a check to `social_push_config_status()` or a new status function that reports users with tasks but no `day_settings.timezone`.

**Test**
pgTAP: call `settle_day_results` with `p_now` three days after an unsettled day with Must-Wins; expect a result row.

---

### R14. Medium. Stale routes and dead desktop shortcuts after the simplify merge

Verified: read for the routes; delegated for the shortcuts.

**Where**
- `lib/app/router.dart:397-405`: `/tasks` now redirects to `/today`.
- Callers not updated: `lib/ui/components/command_palette.dart:161` ("Go to All Tasks" opens Today), `lib/features/today/zombie_task_review_screen.dart:54, 956`.
- Double redirects: `command_palette.dart:153`, `settings_screen.dart:185` (`/settings/rollups`); `all_tasks_screen.dart:862`, `zombie_task_alert_card.dart:36` (`/tasks/cleanup`).
- `lib/platform/shortcuts/app_shortcuts.dart:137-245` maps 15 intents; `lib/ui/desktop_nav_shell.dart:233-252` handles 6. ⌘3, ⌘N and ⌘⇧N are advertised in the palette and do nothing.
- `/focus`, `/settings` and `/all-tasks` sit outside the shell route (`router.dart:296-409`), so on macOS they have no sidebar and no ⌘K.

**Failure scenario**
On the Mac, the user finishes zombie-task cleanup, taps Done and lands on Today instead of All Tasks. ⌘N does nothing. In Settings, ⌘K does nothing.

**Fix**
Point callers at `/all-tasks`, `/all-tasks/cleanup` and `/progress`. Hoist `Shortcuts`/`Actions` above the router. Delete intents with no handler and build palette labels from `AppShortcuts`. **Owner decision:** whether desktop keeps Focus and Settings in the sidebar.

**Test**
A test that scans `lib/` for route literals and asserts none resolves through a redirect. A unit test that every intent in `AppShortcuts.shortcuts` has an action.

---

### R15. Medium. Expensive or unguarded data work in the UI layer

Verified: read for the first two; delegated for the third.

**Where and what**
- `lib/features/rollups/daily_scores.dart:38-71`: `_scores((day, day))` pages through every task the user has ever had, then awaits habit completions one day at a time. It runs on every calendar-cell tap, and `autoDispose.family` repeats the full download for each new day. The scoring rule also lives in this widget file.
- `lib/features/today/today_screen.dart:676-681`: `findComebackDay()` starts from `build` when the lists are empty, which includes "still loading". That is 1 query, or 14 if yesterday was empty, on every cold start.
- `lib/features/tasks/all_tasks_screen.dart:281-335, 398-420`: `_moveToToday`, `_moveSelectedToToday`, `_setCompleted`, `_changeDate` have no try/catch. Each success reloads page 1 and loses scroll position. A bulk move is N sequential calls and can stop half way.

**Failure scenario**
A user with two years of tasks taps three days in the calendar: three full-history downloads. In All Tasks, a network error during a bulk move leaves some tasks moved, selection mode stuck on and no message.

**Fix**
Add a ranged repository query and load once per visible period. Gate the comeback lookup on `!isLoading` and move it to a provider. Move All Tasks state into a controller with error handling and use the existing bulk `moveTasksToDate`.

**Test**
Counting fake repos: three day taps cause at most one ranged call; a day with tasks causes zero past-day queries. Throwing fake repo: All Tasks shows a snackbar and keeps the list.

---

### R16. Medium. Focus dashboard talks to Supabase directly and polls without a limit

Verified: delegated; I confirmed the swallowed poll error at `:1438`.

**Where**
`lib/features/focus/ui/focus_dashboard_screen.dart:1232-1262` (`user_devices`), `1270-1340` (`remote_focus_commands` insert), `1385-1441` (2-second poll). `RemoteFocusCommandRepository` (`lib/data/focus/remote_focus_command_repository.dart:55, 79`) already does the same and is used by `companion_session_card.dart:32`.

**Failure scenario**
A command stays `pending` (iPhone offline, expiry job down). The Mac polls every 2 seconds for as long as the screen is open, and errors are swallowed.

**Fix**
Route through the repository, add a small controller and cap the poll at about 2 minutes with a visible timeout message.

**Test**
Widget test with a fake repo that stays `pending`: the timer is cancelled after the cap.

---

### R17. Medium. No crash or error reporting. Owner decision

Verified: read.

**Where**
`lib/main.dart` has no `FlutterError.onError`, `PlatformDispatcher.instance.onError` or `runZonedGuarded`. `pubspec.yaml` has no reporting package. Failures go to `debugPrint`, which is silent in release. Examples: `bootstrap.dart:157-163`, `push_notification_service.dart:334` (failed device-token upsert, so remote start never works and nobody knows).

**Failure scenario**
A TestFlight tester reports "it just shows an empty day". There is no record of which call failed.

**Fix**
Decide on a reporter. The privacy page says the app does no tracking, so pick one that fits (for example a self-hosted or first-party error table with no device identifiers) and update the privacy manifest. At minimum, install the two global handlers and funnel into one `reportError` function.

**Test**
Unit test: a thrown error in a guarded bootstrap step reaches `reportError`.

---

### R18. Medium. CI and test gaps

Verified: read (`.github/workflows/ci.yml`); test gaps delegated.

- **No Android build**, although the README lists Android as supported. A Kotlin or Gradle break ships unnoticed.
- **No release-mode build and no `tools/release.sh --dry-run`.** `Env.missingReleaseConfig` and tree-shaken placeholders are only exercised by hand.
- **SQL tests run on a pgTAP shim** with stubbed Auth and Storage. Storage policies (R5, R7) are therefore not really tested in CI.
- **No placeholder check on `web_invite/`** (R3).
- **No handler-level tests for `assistant`** or for the 401 path of the three service-role functions.
- **Missing cross-user SQL tests:** `remote_focus_commands`, direct `admin_users` access, `content_blocklist`, `rate_limits`, storage delete across users and `review/` reads.
- **Missing client tests:** router identity across auth events (R2), failed task load (R1), cold-start notification tap (R11).

**Fix**
Add an Android debug build job, a release dry-run step, the grep, and the tests named in each finding. Run `supabase test db` on the real local stack at least nightly.

---

### R19. Low. Dead code left by the merge

Verified: delegated (import graph from `lib/main.dart`, then grep).

- Unreachable files: `lib/features/score/score_card.dart` (342 lines, tests only), `lib/features/today/widgets/today_date_header.dart` (128, tests only), `lib/features/today/dashboard/section_identity.dart` (59), `lib/features/focus/ui/focus_onboarding_screen.dart` (83).
- Half-removed 25-minute auto-start: `UserSettings.dumbPhoneAutoStart25mTimebox` (`lib/app/user_settings.dart:22-91`), `queuePendingAutoStart25m`, `maybeConsumePendingAutoStart25m`, `endEarly`.
- Unused providers: `taskChangesForDateProvider`, `syncedFocusSessionRepositoryProvider`, `dockBadgeControllerProvider`, `linearIntegrationAvailableProvider`.
- Unused helpers: `DesignElevation`, `DesignTypography`, `DesignLayout`, `isMobile`, `AppShortcuts.labelFor`, `Task.toDbJson`, `matchTaskIdByTitle`, `matchHabitIdByName`.
- `supabase/trackers_schema.sql` duplicates `20260106_000001_trackers.sql`.
- Stale comment at `lib/data/tasks/supabase_tasks_repository.dart:167` ("doesn't have a deleted_at column yet"); migration `20260121_000001_task_soft_delete.sql` added it.

**Fix**
Delete them with their tests. Test: `flutter analyze` and `flutter test` stay green.

---

### R20. Low. Oversized files and duplicated helpers

Verified: read for sizes; delegated for the split.

- `lib/features/today/today_screen.dart` is 3,341 lines with a 1,100-line `build`. One State class owns the day-change timer, celebration scheduling, reflection sync, speech and assistant, focus-session start and three sub-views.
- `focus_dashboard_screen.dart` (1,740) and `all_tasks_screen.dart` (1,433) each hold three large private widgets plus data access.
- `formatYmd` exists in `lib/utils/ymd_utils.dart:22`, yet 14 files carry a private copy. `today_tasks_controller.dart:187-192` uses `Duration(days: 1)` for yesterday where the rest of the code uses calendar arithmetic; it is safe today only because it starts at local midnight and formats the date.
- The six per-day provider families are not `autoDispose`, so every browsed date stays in memory.

**Fix**
Split by section into `widgets/` files; extract an assistant controller and an All Tasks controller; replace private date helpers with `ymd_utils` and `shiftCalendarDays`; make the families `autoDispose` with `keepAlive` for today.

---

### R21. Low. Smaller backend items

Verified: delegated.

- `user_feedback` accepts forged `user_report` rows and unbounded `context` JSON (`20260113_000001_user_feedback.sql:45-49`). `report_content` has no rate limit.
- Uploads never attached to an alert never expire, and there is no per-user quota (`20261208000002_day_results.sql:480-489`).
- `start_crew_session` does not cap `task_title` length or run the content filter (`20261213000001_crew_v2.sql:682, 749`).
- `admin_users` select policy refers to itself (`20260115_000001_admin_users.sql:23-33`). It fails closed; the app uses `is_admin()`.
- Old lost-day alerts stay visible to friends after sharing is turned off (`20261215000003_crew_consent.sql:947`).
- Invite links are bare usernames and usernames can be re-claimed without a cooldown (`20261204000001_social_graph.sql:204-209`), so an old link can point at a different person.
- `clown_photo_removals.path` holds the deleted user's UUID for up to 90 days, though the comment says no user id is stored.

---

### R22. Low. Smaller client items

Verified: delegated, except the first which I read.

- Optimistic rollback restores the whole list (`today_tasks_controller.dart:382-384, 432-434, 482`), so a failed write on task A reverts a concurrent change to task B.
- macOS dock badge keeps yesterday's count when the app stays open overnight (`dock_badge_controller.dart:20-36`).
- A 1 Hz ticker runs for the life of the app to learn the hour (`today_screen.dart:624`); `active_timers_display.dart:35` rebuilds every second with no timers.
- A dialog `TextEditingController` at `today_screen.dart:2160` is never disposed.

---

## Checked and fine

- **RLS:** enabled on all 39 public tables, with correct `with check` clauses on owner tables. Service-only tables have no client grants.
- **Database functions:** every `SECURITY DEFINER` function pins `search_path`; client RPCs check `auth.uid()` and none trusts a caller-supplied user id.
- **Edge function auth:** `social_push`, `remote_focus_push` and `clown_photo_expiry` require the service role key with a constant-time compare. `assistant` and `apple_siwa` take the user from the token. `verify_jwt = true` for both in `supabase/config.toml`.
- **App bundle:** `assets/env` is git-ignored and only the anon key belongs there; `tools/release.sh` decodes the key role and runs the secret scan. Demo mode is ignored in release builds (`lib/app/env.dart:79-80`).
- **Invite page:** the username is regex-validated and written with `textContent`; no XSS and no server lookup.
- **Account deletion:** `delete_my_account` covers every user table, and a test asserts all foreign keys to `auth.users` cascade (file leftovers are R7).
- **Streak rule:** one source (`lib/features/score/day_score.dart:118`), reused by Progress. Today is never a loss; a 7-day no-plan gap is neutral.
- **Dates:** day arithmetic uses calendar fields (`shiftCalendarDays`), so daylight saving changes do not shift days. Reminders are scheduled as absolute instants and re-planned on resume, so a time zone change reschedules them.
- **Must-Win ledger:** moving, deleting or demoting an open Must-Win before 03:00 still counts on the old day, on the server and in local mode.
- **Close the day retry:** a partial save can be retried without duplicates (existing rows are matched before creating).
- **Disposal:** controllers, focus nodes, timers and subscriptions held as fields are disposed (scripted check), apart from the one dialog controller in R22.
- **Startup:** no network await before the first frame; each bootstrap step is guarded; the schema probe runs only in debug.
- **Reminder queue:** OS calls are serialised and revoked permission is handled.

Not reviewed in depth: the native Swift shield extensions and the Kotlin accessibility service, beyond their configuration in the checklist.

---

## Suggested order of work

1. **R2** router and auth equality. Small change, removes a class of lost-input bugs and repeated fetches.
2. **R1** error state, toggle feedback and a read cache for tasks. Decide on offline writes.
3. **R11** cold-start notification tap. A few lines.
4. **R3** release blockers, in parallel (owner): pages, env, support page, demo account, entitlement.
5. **R4, R5, R6, R7** one security migration with pgTAP tests, plus the `clown_photo_expiry` change.
6. **R8** assistant caps before any wider beta.
7. **R10, R12, R13** day-boundary behaviour: close-the-day carry rule, reminder fallback, multi-day settle. These need the owner's decisions first.
8. **R9** habits and focus policies on the server, or keyed by user.
9. **R14, R15, R16** route cleanup, ranged score query, All Tasks controller, remote-start controller.
10. **R17, R18** error reporting and CI additions.
11. **R19 to R22** deletions and small fixes, then the `today_screen.dart` split.
