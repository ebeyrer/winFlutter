# Social Accountability: Friends, Crews and Quit Alerts — Design

Date: 2026-12-04
Status: Draft, for approval

## 1. Intent

Win the Year has focus sessions ("Dumb Phone Mode"). Today, a user can quit a session early. The app adds friction before the quit (the shame delay and the clown cam), but the quit stays private.

This feature makes an early quit social. Users sign up, connect with friends, and pick a "crew" before each session. If the user quits early, the app sends a push alert to each crew member. The crew can then react with an image. The fear of that alert is a social punishment that stops users from quitting early.

The feature also has marketing value. Each quit alert and each invite link shows the app to new people.

## 2. Goals

- A user can create a unique `@username`.
- A user can find friends by username, by an invite link, and by a contacts match.
- A user can send, accept, decline and remove friend requests.
- Before a session, a user can pick a crew of friends. The crew is optional.
- If the session ends early, each crew member gets a visible push alert.
- A crew member can react to the alert with one image from a fixed app set. The user who quit gets each reaction as a push.
- An invite link from a non-user opens the App Store. After sign-up, the new user gets a friend request with the inviter.

## 3. Non-goals (this version)

- SMS alerts to contacts who do not use the app. (Deferred. See section 10.)
- Phone-number contacts match. (Deferred with SMS, because both need verified phone numbers and Twilio.)
- Android push (FCM). The `user_devices.push_provider` column already permits `fcm` later.
- User-uploaded images, selfie reactions, GIFs, or free-text comments.
- A public feed, leaderboards or streak comparisons.
- Alerts to all friends. Alerts go only to the session crew.

## 4. Anti-goals

The feature fails, even if it works technically, if:

- Friends mute the alerts because they get too many or the alerts are noise.
- A user can quit early with no alert through a back door (an emergency unlock, a remote stop from the Mac, a force-quit of the app).
- The app leaks private data: a full contacts list on the server, task names to people outside the crew, or which contacts use the app to a person who does not have those contacts.
- The user-generated content in the feature triggers App Store moderation rules. (This is why reactions come from a fixed set only.)

## 5. Constraints and current state

- Stack: Flutter, Riverpod, go_router, Supabase (Postgres with RLS, Edge Functions in Deno, Vault, `pg_net`).
- Sign-in: email (password or magic link) in `lib/features/auth/auth_screen.dart`. There is no `profiles` table and no phone number.
- Push: `user_devices` stores APNs tokens per user. The Edge Function `remote_focus_push` signs an APNs JWT and sends a **silent** push. A trigger (`notify_remote_focus_command`) calls it through `pg_net` with secrets from Vault. The new alerts reuse this pattern but send **visible** pushes.
- Session end: `ActiveFocusSessionController.endSession(reason:)` in `lib/features/focus/focus_session_controller.dart`. Session history is local. The active session syncs to `focus_active_sessions`.
- End reasons: `completed`, `userEarlyExit`, `emergencyException`, `engineFailure`. A remote stop from another device (`remote_focus_command_handler.dart`) ends with `userEarlyExit`.
- `emergencyException` is an end reason in the enum, and the controller also has an `emergencyException()` method for a temporary unlock. No UI calls that method today, so users cannot use an emergency unlock.
- The quit gates (shame delay, clown cam) run in `lib/features/focus/ui/focus_dashboard_screen.dart` before the quit.
- Focus restrictions (Screen Time Shield) are iOS-only.

## 6. Approaches

| | Approach | Trade-off | Decision |
|---|---|---|---|
| A | Supabase tables and RLS, a DB trigger, and an Edge Function that sends visible APNs pushes | Builds on the push path that exists. iOS-only push. | **Picked** |
| B | Same as A, but push through Firebase Cloud Messaging | Android is easier later. Adds Firebase and replaces APNs code that works. | Rejected |
| C | A hosted social service (Stream, OneSignal) | A second backend and a monthly cost for features that Supabase already gives. | Rejected |

The user picked A.

## 7. Decided design

### 7.1 Profiles and usernames

- New table `profiles`: `user_id` (PK, FK to `auth.users`), `username` (unique, case-insensitive), `display_name`, `created_at`.
- Username rules: 3–20 characters, lowercase letters, digits and `_`.
- After sign-in, if the user has no profile, the app shows a "pick your username" screen. The user cannot use the social features until they pick one. The rest of the app works without a profile.

### 7.2 Friends

- New table `friendships`: `requester_id`, `addressee_id`, `status` (`pending`, `accepted`, `declined`), timestamps. One row per pair.
- A user can send, accept, decline, cancel and remove. A remove deletes the row.
- A new friend request sends a visible push to the addressee.
- A Friends screen shows: the friends list, incoming requests, outgoing requests, a username search, the "Share invite link" button and the "Find friends from contacts" button.

### 7.3 Invite link

- Each user has an invite link of the form `https://<domain>/add/<username>`.
- The "Share invite link" button opens the iOS share sheet.
- If the app is installed, the link opens the app (iOS Universal Link) and shows the inviter's profile with an "Add friend" button.
- If the app is not installed, the link opens a web page that sends the user to the App Store.
- iOS does not carry the link through an App Store install. Thus the web page shows "Invited by @evan" and a "Copy invite" button that copies the inviter's username.
- The "pick your username" screen has an optional "Invited by?" field with a Paste button (the iOS paste control, which shows no paste prompt). (Owner decision.)
- If the user fills in the field, the app sends a friend request from the new user to the inviter.
- If the app is installed and opens from the link, the app fills in the field from the link.

### 7.4 Contacts match (email only)

- The user taps "Find friends from contacts". The app asks for contacts permission at that point, not before.
- The app reads the email addresses from the contacts. It normalizes each email (trim, lowercase) and hashes it with SHA-256 on the device.
- The app sends the hashes to an RPC function. The function compares them with the hashes of the sign-in emails of other users, and returns the matched profiles (username and display name only).
- The server does not store the contact hashes.
- The RPC has a rate limit. Use the `rate_limits` table that exists.

### 7.5 Crew per session

- On the session start screen, a "Crew" row shows the selected friends: "3 friends will know if you quit."
- The default crew is the crew from the last session. One tap opens a picker to change it.
- A crew of zero is permitted. Then the session works as it does today, with no alert.
- A per-session switch "Hide task name" removes the task name from the alert.
- When the session starts, the app writes a `session_crews` row set: `session_id`, `owner_id`, `member_id`, `hide_task_name`, `task_title` (null if hidden), `planned_end_at`.

### 7.6 Quit alert

- The alert fires when a session ends with `userEarlyExit`. This includes a remote stop from another device.
- Emergency unlocks are out of scope, because no UI exists for them today. (Builder's call, see section 7.9.) If a later change adds an emergency unlock UI, that change must also send an alert.
- The alert fires after the shame delay and the clown cam, when the quit is final.
- On the alert, the app writes one `quit_alerts` row: `id`, `session_id`, `owner_id`, `kind` (`early_exit` or `went_dark`), `minutes_left`, `task_title` (null if hidden), `created_at`.
- A DB trigger on `quit_alerts` calls a new Edge Function `social_push`. The function sends a visible APNs push to each crew member device.
- Push text example: "Evan quit focus 18 min early. Task: Write Q1 plan."
- A tap on the push opens the alert screen in the app.

### 7.6a Server check for silent quits (owner decision)

The app cannot send an alert in some cases: the phone is offline, the user signs out, the user deletes the app, or the user turns off Screen Time access. The server must catch these cases.

- During a session with a crew, the app sends a heartbeat to the server every 5 minutes (builder can tune the interval). The heartbeat updates `focus_active_sessions` or a new `last_heartbeat_at` column.
- The app also sends the heartbeat when it comes to the foreground, and it reports when Screen Time access is revoked.
- A `pg_cron` job runs each minute. If a session with a crew has no heartbeat for 15 minutes, the session is before its `planned_end_at`, and no `completed` end arrived, the job inserts a `quit_alerts` row with `kind` = `went_dark`.
- Push text: "Evan went dark 25 min into focus."
- If the app comes back and the session is still active and valid, no alert goes out for that gap. If the alert already went out, it stays.
- If the app reports `completed` late (for example, the phone was offline at the planned end), the server accepts it when the end time is at or after `planned_end_at`, and no alert fires.
- The server inserts these rows with the service role. The RLS rule "only the owner can insert" applies to the app only.
- If the app cannot write an early-exit alert (no network), it keeps the alert in a local queue and retries. If the retry fails, the `went_dark` check sends an alert.

### 7.7 Reactions

- The alert screen shows the quit details and a grid of 8 reaction images.
- A crew member taps one image to react. Each member can send one reaction per alert. A new tap replaces the old one.
- New table `reactions`: `alert_id`, `reactor_id`, `reaction_key`, `created_at`. Unique on (`alert_id`, `reactor_id`).
- An insert on `reactions` triggers the `social_push` function. The function sends a visible push to the user who quit: "Sam reacted to your quit 🤡" with the image name.
- The images ship in the app as assets. The database stores only a `reaction_key` (for example `clown`, `sad_trophy`, `weak`).
- Use placeholder art for the first build. The final art will replace it later.
- The user who quit can see all reactions on their alert in an "Alerts" list.

### 7.8 Block, report and declined requests

- A user can block another user from that user's profile or from a request. A block removes the friendship, hides each user from the other in search and contacts match, and stops new requests in both directions. New table `blocks`: `blocker_id`, `blocked_id`.
- A user can report a username or display name. The report goes to the `user_feedback` table that exists, with a `type` of `user_report`. The admin dashboard shows it.
- A declined request deletes the row. The addressee gets no push for a new request from the same requester for 7 days.

### 7.9 Calls made after the builder check

These are the builder's calls. The owner can change them:

- **Emergency unlocks:** out of scope (no UI exists).
- **Remote start:** a session that starts from another device (`remote_focus_command_handler.dart`) uses the last crew and the last "Hide task name" value. When the session starts, the iPhone shows a local notification: "Crew: Sam, Jo will know if you quit." This closes the back door and the user still knows who is on the crew.
- **Contacts match privacy:** a "Let friends find me by email" setting on `profiles`, on by default. The username screen explains it in one line. The match RPC returns only users with the setting on. Hashes use a server-side pepper (a Vault secret) in addition to SHA-256: the app sends normalized emails over TLS, and the RPC hashes them with the pepper, compares, and stores nothing. The `rate_limits` table limits calls.
- **Block and report:** in scope (section 7.8), because App Store Guideline 1.2 expects them for user-generated names.

### 7.10 Security (RLS)

- `profiles`: any signed-in user can read username and display name. Only the owner can write.
- `friendships`: only the two users in a row can read it. Only the requester can insert. Only the addressee can accept or decline. Either user can delete.
- `session_crews`: only the owner can insert, and only with accepted friends as members. The owner and the members can read.
- `quit_alerts`: only the owner can insert. The owner and the crew members of that session can read.
- `blocks`: only the blocker can insert, read and delete.
- `reactions`: only crew members of the alert session can insert, as themselves. The owner of the alert and the reactor can read.
- The push function uses the service role key from Vault, as `remote_focus_push` does.

## 8. Left to the builder

- Exact table columns, indexes and the names of RLS policies.
- Riverpod provider structure and file layout under `lib/features/social/`.
- The UI layout of the Friends, Alerts and crew picker screens. Use the existing design system (`lib/ui/design_system.dart`).
- Whether `social_push` is one function with a `type` field or two functions.
- The text of empty states and error messages.
- APNs payload details (category, sound, badge).
- The test plan.

## 9. Open items for the owner

These need an answer from the owner before release (not before the plan):

- The domain for the invite link and the Universal Links file (`apple-app-site-association`).
- The final art for the 8 reaction images.
- An update to the privacy policy for the contacts match.

## 10. Later

- SMS alerts and SMS invites to contacts who do not use the app, through Twilio, with an opt-in text ("Reply YES") and A2P 10DLC registration.
- Verified phone numbers and phone-number contacts match (shares the Twilio work).
- Android push through FCM.
