# UX simulation report — December 2026

Branch: `crew-v2/simulations` (base `6e904c7`, build 9 plus the crew v2
repository contract). The crew v2 UI is not on this base, so the app was
tested as it is here.

## Method

There is no simulator on this machine. Each journey is a Flutter test under
`test/simulations/` that drives the real widgets and controllers:

- `support/sim_app.dart` pumps the full `AppRoot` as a signed-in, non-demo
  user, with fakes for notifications, the restriction engine and the push
  channel.
- `support/sim_fakes.dart` has `SimServer`, an in-memory model of the live
  Supabase rules for friendships, blocks, crew sessions, `end_crew_session`
  (60 s rule, clock correction), `detect_went_dark`, reactions and
  `delete_my_account`. Each rule cites its SQL file and line. Both users of a
  journey talk to the same server. `SimDevice` boots a `ProviderContainer`
  with the real `ActiveFocusSessionController` and `CrewSessionService` on
  `SharedPreferences`. Re-booting it on the same prefs simulates an app kill.
- Time: the app reads `DateTime.now()` directly, and `fake_async` does not
  change it. Elapsed time is simulated with sessions saved in prefs with past
  times (what a killed or suspended app leaves) and with the `SimServer`
  clock. The hold button and the delay sheet read the wall clock, so those
  steps wait in real time (about 1 s).
- Screenshots: `UI_AUDIT_OUT=/tmp/wty_shots/simulations flutter test
  test/simulations` (iPhone 16 Pro Max size, real SF fonts). In the shots
  the Material icons show as squares, because the harness looks for the icon
  font under `~/fvm/...`, which does not exist here. This is a harness
  problem, not an app problem.

Run: `flutter test test/simulations` gives 51 passed and 9 skipped. Each
skipped test asserts the correct behavior and fails today (checked with
`--run-skipped`).

## Findings, ranked by user impact

| ID | Sev | Journey | What happens | Why it matters | Suggested fix | Evidence |
|---|---|---|---|---|---|---|
| F1 | BUG | 3 focus | A crew session that ends on time while the app stays suspended is reported to nobody. Only Today or Focus (`reconcileIfExpired`) sends the end. 30 min after the planned end, `detect_went_dark` pushes "Alex never checked in from focus" to the crew, for a completed session. | The most common case (lock the phone, work, do not reopen the app at once) shames a user who did the work. Trust in the crew feature breaks. | Server: treat `planned_end_at` as `completed` when no early end arrived and the last heartbeat was not long before it, or send `went_dark` only when heartbeats stopped well before the planned end. Client: report the end from the scheduled local notification or a BGTask when possible. | `focus_session_edge_cases_test.dart` J3.2 (skip) and J3.2b |
| F2 | BUG | 5 notifications | Sign-out does not delete this phone's row in `user_devices`. Only `delete_my_account` does. | On a shared or handed-down phone, the next user gets the old user's quit alerts, reactions and friend requests on the lock screen. This is a privacy problem. | On sign-out, delete or unlink this token's row (RPC) before `auth.signOut()`. | `notifications_test.dart` J5.5 (skip); `sign_out_service.dart`, `push_notification_service.dart:161` |
| F3 | BUG | 2 social | `inviteShareText()` sends "Then add me: @alex" and the TestFlight link. `inviteLinkFor()` (the `/add/:username` link that the router handles) is never used. | The invite deep link, which pre-fills "Invited by" and sends the request by itself (J2.1), never reaches anyone. Friends must type the username. | Put `inviteLinkFor(username)` in the share text. | `social_pair_journey_test.dart` J2.3 (skip) |
| F4 | BUG | 6 states | When the friends list fails to load (offline), Friends shows "No friends yet. Search for a username or share your invite link." | A user with friends is told they have none, just before a crew pick. | Show an error with Retry when `friendEdgesProvider` has an error. | J6.1 (skip), J6.2; `/tmp/wty_shots/simulations/j6-friends-error-promax-x1.0.png` |
| F5 | WEIRD | 3 account | Sign-out during a session ends it as `userEarlyExit`, so the crew gets "Alex quit early". If the network is slow (50 ms in the test), the end call is still in flight when the token goes away. The queued end is then wiped, the server session stays open, and F1's `went_dark` alert follows later. | Sign-out is not quitting. With a slow network there are two wrong alerts for one action. | Before sign-out, ask "End the session? Your crew will be told", or end the crew session as a neutral reason. Await the crew end (with a timeout) before `signOut()`. | J3.11, J3.11b |
| F6 | WEIRD | 2 social | The Today "25" button starts a session with no crew picker. `CrewSessionService` reuses the last saved crew. It also drops members who are no longer friends (J2.11), or runs solo if none are left (J2.13), and never tells the user. The Today dialog only says "To end early, use the Focus tab." | The user does not know who will be alerted, or that nobody will be. | Name the crew in the Today start dialog ("Crew: Sam") with a "Change" link. Show a snackbar when members were dropped. | J2.11, J2.12, J2.13 |
| F7 | BUG | 3 time | A session that ended in the background is saved with `endedAt` = the next app open. A 25-min session opened 3 h later counts as 205 focus minutes. | The history and the stats (total, average, longest) are wrong. | In `reconcileIfExpired`, save `endedAt: plannedEndAt` for a completed session. | J3.1 (skip) |
| F8 | WEIRD | 4 scoring | Past days stay editable with no hint. After the 03:00 settlement, changes are ignored, and the week strip keeps the L while Today for yesterday shows "2 of 2 done". A day with zero Must-Wins has no result row, so the server settles `local_date - 1` again every hour until midnight. An open Must-Win added to yesterday at noon makes an L and sends a `lost_day` push to all friends within the hour. | The result looks editable but is final. A late, honest plan for yesterday can alert every friend. | On past days, show "This day is settled: L" (or "settles at 03:00"). Warn before adding Must-Wins to a past date. Server: only settle a day once, or skip days that had no Must-Wins at 03:00. | J4.3, J4.4, J4.5; `/tmp/wty_shots/simulations/j4-yesterday-open-mustwin.png` |
| F9 | WEIRD | 1 new user | The onboarding says "If you end a session early, you take a clown photo and your crew gets an alert", and that the crew gets "a push alert with your clown photo". The photo check is off by default (`settings_dumb_phone_require_selfie_to_end_early_v1`), so the first early end has no photo step. | It promises a stake that is not there. (CREW_V2_SPEC R3 will turn it on for crew sessions.) | Ship R3, or change the copy to "can take a clown photo". | J1.2, J1.4 |
| F10 | WEIRD | 1 new user | After the claim, the app never shows "@username" again: not on Friends, not in Settings (Settings shows the email). | A new user cannot tell a friend their handle. Together with F3, inviting is hard. | R4: show @username, copy, share and QR on Friends/Crew and in Settings. | J1.3, J1.3b (skip); `/tmp/wty_shots/simulations/j6-friends-long-promax-x1.0.png` |
| F11 | WEIRD | 4 scoring | A day with zero Must-Wins is neither W nor L and alerts no friend, but it resets the streak to 0. | A rest day breaks a long streak, so users invent Must-Wins. Users who want to avoid an L can plan nothing. Both work against the product. | Decide: let a no-plan day pause the streak (not break it), or count it as an L everywhere. Say which in the onboarding. | J4.1 |
| F12 | BUG | 3 time | `FocusSession.toJson()` saves local times with no offset ("2026-12-13T10:25:00.000"). A relaunch after a time-zone change reads them in the new zone. | After travel, the countdown on Today and Focus is off by the zone change, while the iOS block ends at the real time. Reconcile can then end the session early or late. | Save `toUtc().toIso8601String()` and parse with `.toLocal()`. | J3.3 (skip) |
| F13 | WEIRD | 2 social | A friend who removes you during your session still gets the quit push and can react. The server keeps the crew row on purpose (`index.ts:222-226`). | From the ex-friend's side, it reads like a push from a stranger. | When the friendship is removed, drop them from open crews (no block needed). | J2.10 |
| F14 | WEIRD | 3 time | Moving the device clock forward ends the session locally as "completed". The server corrects the clock and sends an early-exit alert. | The user sees a win (and maybe the W animation) while the crew sees a quit. Rare, and it is a cheat, but the two sides disagree. | Use a monotonic or server time for the local end check, or accept the mismatch. | J3.4 |
| F15 | WEIRD | 3 time | Ending by hand with less than 60 s left still sends "quit, 1 min left". The 60 s grace covers only `completed`. | A user who stops a few seconds early is shamed. | Client: send `completed` when the end is within 60 s of the planned end. Or apply the grace to `early_exit` on the server too. | J3.5 |
| F16 | WEIRD | 2 social | "Add friend" for a user who blocked you shows "That is not allowed." | It reads like an app error, and it tells the user that a block exists. | Show a neutral "Request sent" and do nothing, or "Can't add this user". | J2.7; `/tmp/wty_shots/simulations/j2-blocked-request.png` |
| F17 | WEIRD | 6 states | The alert detail shows "This alert is no longer available." for a network error too. | Offline, a push tap looks like a deleted alert. | Use a separate offline message. | J6.3; `/tmp/wty_shots/simulations/j6-alert-detail-error-promax-x1.0.png` |
| F18 | WEIRD | 6 states | An alert whose photo URL is null (expired, deleted or uploading) keeps a 3:4 grey box. On a Pro Max it fills the screen and pushes the reactions below the fold. | The crew sees an empty frame and may not find the reactions. | Collapse the box when there is no URL, or show "Photo expired" (R18). | J6.4; `/tmp/wty_shots/simulations/j6-alert-detail-photo-missing-promax-x1.0.png` |
| F19 | WEIRD | 6 states | Alerts always opens on "Mine". A crew member's alerts are on "Friends", so the first view says "No alerts yet." | It looks empty after a push. | Open on the tab that has the newest unseen alert. | J6.5; `/tmp/wty_shots/simulations/j6-alerts-long-promax-x2.0.png` |
| F20 | WEIRD | 2 social | "Remove friend" works with one tap and no confirmation. "Block" asks first. | A stray tap ends a friendship. | Add a confirm dialog. | J2.9 |
| F21 | WEIRD | 3 offline | A queued crew end is sent only on app resume or restart. A user who stays in the app after the network returns keeps the crew session open. | The alert is late, and a long stay can lead to F1. | Also flush on connectivity change, or retry with a timer. | J3.10 |
| F22 | BUG | 5 notifications | The "Daily reminder" tile reads only the saved pref. After notifications are turned off in iOS Settings, it still says "Every day at 8:00 AM". | The user thinks the reminder works. | Check `isPermitted()` and show "Off in iOS Settings". | J5.2 (skip), J5.2b; `/tmp/wty_shots/simulations/j5-reminder-stale.png` |
| F23 | BUG | 3 account | Account deletion during a session never calls `endSession()`, so the "Focus session complete" local notification still fires. The server deletes the crew session with no alert. | A notification arrives for a deleted account. | Cancel the focus notifications (or call `endSession`) in `clearLocalData`. | J3.12 (skip) |
| F24 | POLISH | 1 new user | After the end-early flow (hold, then the delay sheet), the Focus tab goes straight back to the start card. No line says the session ended early or what happened. | The user is not sure it worked, or whether anyone was told. | A snackbar or card: "Session ended early. Sam was told." | J1.4; `/tmp/wty_shots/simulations/j1-after-early-end.png` |
| F25 | POLISH | 5 notifications | The reminder sheet says "Turn them on in the iOS Settings app" with no button to open it. A second try asks iOS again, and iOS shows nothing. | It is a dead end. | Add "Open Settings" (`openNotificationSettings` is in the v2 channel contract). | J5.1; `/tmp/wty_shots/simulations/j5-reminder-denied.png` |
| F26 | POLISH | 5 notifications | The daily reminder is a device setting. It survives sign-out and account deletion. | The next user, or a deleted user, still gets "Plan your day". | Cancel it on sign-out and deletion, or ask the next user. | J5.4 |
| F27 | POLISH | 1 new user | A user with no display name shows as "@sam" and "@sam" (title and subtitle) in search results and lists. | It is noisy. | Hide the subtitle when it equals the title. | J1.3; `/tmp/wty_shots/simulations/j1-search-duplicate-handle.png` |
| F28 | POLISH | 6 layout | At text scale 2.0, the Requests row of Friends squeezes a long name into a column of about 6 characters next to Decline and Accept. There is no overflow. | It is hard to read for large-text users. | Put the buttons under the name when the text scale is 1.3 or more. | `/tmp/wty_shots/simulations/j6-friends-long-promax-x2.0.png` |

### Checked and fine

- No notification or push prompt at first launch or through the onboarding
  (J1.1). The reminder prompt shows only when the user picks a time.
- Taps to "add a friend": 5 taps and 2 typing steps from Today for a user
  with no username (Settings tab > Friends > username + Save > search >
  result > Add friend). With a username, it is 4 taps and 1 typing step.
  The Friends entry is only in Settings.
- Invite link `/add/:username`, with and without a profile, works (J2.1,
  J2.2). Accept works (J2.4). An early quit with a photo uploads the photo
  before the end, and Sam gets one push (J2.5). Sam's reaction reaches Alex
  (J2.6). A decline, then a cancel and a re-request within 7 days, comes
  back to Sam silently, and pushes again after 7 days (J2.8).
- Two rapid End taps, or End plus a remote stop, give one alert and one
  history row (J3.9).
- An app killed mid-session comes back with its session and its crew session
  (J3.7). Orphan end: the server turns it into an early exit when it is early
  (J3.8). An offline end is queued with the real end time (J3.10).
- A session across midnight counts on its start day. Score and results do
  not use focus sessions (J3.6).
- The daily reminder uses one fixed id, so it cannot be scheduled twice
  (J5.3).
- No crew state leaks to the next user on the same phone (J3.11).
- Layout: no overflow on iPhone SE or Pro Max at text scale 1.0, 1.3 and 2.0,
  light and dark, with 50-character names, 20-character usernames and long
  task titles, for Today, Friends, Alerts, Alert detail and Focus, including
  their empty, error and loading states (J6, 8 runs). Screenshots:
  `/tmp/wty_shots/simulations/j6-*`.

## Top 5 to fix before the next TestFlight

1. **F1: false "never checked in" alerts.** Every crew user who locks the
   phone and does not reopen the app within 30 minutes of the end gets one.
   Fix it on the server (went-dark only when heartbeats stopped early).
2. **F2: device token kept after sign-out.** This is a privacy leak on
   shared phones. Delete the token row on sign-out.
3. **F3 + F10: inviting a friend.** Put the `/add/` link in the share text
   and show @username on Friends and in Settings. Both are small changes,
   and both block the social loop.
4. **F4: "No friends yet" when offline.** Show the error state.
5. **F5 + F6: who gets alerted.** Do not treat a sign-out as a silent quit,
   and name the crew in the Today start dialog.

F7 and F12 (wrong history times, time-zone drift) are next. Each is a
one-line fix.

## Tab order recommendation (5th tab "Crew")

Test: `test/simulations/tab_order_test.dart` (a pure scoring model; it also
writes `/tmp/wty_shots/simulations/tab_order/scores.md`). No mockups were
rendered.

**Journeys and daily tab taps** (one active user):

| Journey | Taps/day | Basis |
|---|---|---|
| Today | 3.0 | Today holds the Must-Wins, the score and, since `0321709`, the running session and the 15/25/45/60 start lane. The app opens on `/today`; opening the app (about 6 times a day) is free while Today is the first tab. |
| Focus | 2.0 | Start with a block list and a crew, or end early. Today's dialog sends early ends to the Focus tab. |
| Crew | 1.0 | Requests, alerts and exit requests behind the R6 badge. About half arrive as a push tap that skips the tab bar. |
| Tasks | 0.8 | Quick add is also on Today. |
| Settings | 0.1 | |

**Thumb model.** The phone is held in one hand, with the thumb pivot on the
edge of the dominant hand, 25 mm above the bottom (6.2 pt per mm). From the
pivot, 35-60 mm is easy (cost 1.0). Closer than 35 mm, the thumb must fold:
this is the bottom corner on the hand's side. Farther than 60 mm is a
stretch: the far bottom corner and above. This matches the usual thumb-zone
maps: bottom center is easiest.

The one-hand bubble (`corner_nav_bubble_bar.dart`) is a 2 x 3 grid in the
corner of the dominant hand, filled row by row from the top-left: index 0
top-left, 1 top-right, 2 middle-left, 3 middle-right, 4 bottom-left. So in
the bubble, the first tabs are the highest cells and the hardest to reach.
Total weights: reach 35 %, tab taps 25 %, tabs moved (muscle memory) 15 %,
Crew badge position 10 %, bubble reach 10 %, HIG fit (home first, Settings
last) 5 %.

| Order | Tabs | Bar reach 6.9" R/L | Bar reach 4.7" R/L | Bubble 6.9" R/L | Bubble 4.7" R/L | Tab taps/day | Tabs moved | Crew badge | Total (lower is better) |
|---|---|---|---|---|---|---|---|---|---|
| A | Today · Tasks · Focus · Crew · Settings | 1.194 / 1.272 | 1.040 / 1.204 | 1.580 / 1.691 | 1.567 / 1.680 | 3.9 | 1 | 0.8 | **0.470** |
| B | Today · Focus · Crew · Tasks · Settings | 1.186 / 1.318 | 1.033 / 1.244 | 1.610 / 1.653 | 1.617 / 1.662 | 3.9 | 3 | 1.0 | 0.517 |
| C | Today · Crew · Focus · Tasks · Settings | 1.186 / 1.279 | 1.033 / 1.211 | 1.579 / 1.691 | 1.570 / 1.682 | 3.9 | 2 | 0.8 | 0.508 |
| D | Focus · Today · Crew · Tasks · Settings | 1.137 / 1.278 | 1.033 / 1.219 | 1.643 / 1.620 | 1.654 / 1.625 | 10.9 | 4 | 1.0 | 0.746 |

What the scores show:

- **Taps are equal for A, B and C.** In a flat tab bar, every tab is one tap
  away. Only the launch tab differs. D breaks the iOS convention that the
  first tab is the one you land on. If D lands on Focus, each open needs a
  tap to Today: +7 taps a day. If D keeps landing on Today, the first tab is
  not the selected one at launch, which is confusing. D is out.
- **Reach differences are small** (at most 4 % on the bar). Focus in the
  center (C) or second (B) is slightly better for right-handed users. Crew
  in the center (B) is slightly worse, because the busier Focus tab moves
  left.
- **Muscle memory decides.** A moves only Settings (from slot 4 to slot 5).
  Focus stays in slot 3, which is now the exact center of five. C also keeps
  Focus in slot 3, but moves Tasks.
- **Crew badge:** slot 4 (A) and slot 2 (C) are next to the center. Both are
  visible; B's center slot is best for the badge alone.
- **HIG:** Apple asks for the most important tabs first and does not use a
  "center action" pattern. A, B and C keep Today first and Settings last.

**Recommendation: A (Today · Tasks · Focus · Crew · Settings).** It is the
smallest change for current testers. Focus lands in the center, the
easiest-to-reach slot. The Crew badge sits next to the center, right of
Focus.

**Runner-up: C (Today · Crew · Focus · Tasks · Settings).** Its total is
within 0.04 of A, and it would win if muscle memory did not count (the
reach is about equal). Pick C if crew use turns out to be higher than
Tasks use after v2 ships (Crew above about 1.5 taps a day).

## What could not be simulated without a device

- iOS suspension, background execution and the real time to wake. F1 is
  inferred from the code (nothing runs in the background) and the server
  rule; a device run should confirm it.
- The real Screen Time block, the shield, and DeviceActivity ending on its
  own schedule.
- APNs delivery, the permission prompts, lock-screen actions and
  `CXCallObserver`.
- A real clock or time-zone change inside a running process.
  `DateTime.now()` is not injectable in the app, so F12 and F14 were shown
  through the saved data and the server clock correction.
- The live Supabase RLS and SQL. `SimServer` is a model of them; its rules
  cite the migration lines and were not run against Postgres.
- Camera and clown-photo capture, and Contacts.
- The Live Activity and the widget (`16edc0f`).
- Real network latency and token expiry. The sign-out race (F5) uses a fixed
  50 ms delay.
