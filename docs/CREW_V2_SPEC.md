# Crew accountability v2: spec and contract

Status: in progress on `feat/crew-accountability-v2` (base: `release/build-9`).

This file is the contract between the server work (Supabase), the Flutter
client and the iOS native code. Change it first if a contract must change.

## Goals

1. Social pushes reach TestFlight and App Store phones.
2. The crew is part of the whole session, not only the failure.
3. Quitting costs something real (shared streak, optional money stake,
   a clown photo), but a crash, a phone call or a real emergency does not.
4. No spiral of shame: escalation is capped, photos expire, pushes are held
   while the recipient focuses, and there is always a way back.

## Product rules

| # | Rule |
|---|------|
| R1 | Each APNs device row stores its environment (`development` or `production`). The push uses it. With no value, the push tries production, then sandbox on `BadDeviceToken`. |
| R2 | The app asks for push permission in context, with a primer sheet first: after a username is claimed, after the first friend request is sent or accepted, and when a crew is picked. Never at first launch. If denied, the primer offers Settings. |
| R3 | The clown cam ("photo check") is ON by default for sessions with a crew. An explicit user choice wins. Solo sessions never need it. |
| R4 | My @username shows at the top of the Crew tab (copy, share, QR code) and in Settings. |
| R5 | New pushes: `friend_accepted` ("Alex accepted. You are crew now."), `crew_started` (an invite, R21: "Sam wants you on a 50-min session"). |
| R6 | A new bottom tab **Crew** with a badge (incoming requests + unseen alerts + open exit requests). |
| R7 | A clown photo that arrives after the alert sends one more push (`photo_added`). |
| R8 | Talk-them-down: in a crew session, "End early" first sends an exit request to the crew (60 s window). Crew members answer Stay or Let go from the lock screen. The owner sees the answers live and can stay or end after the window. One request of each kind for each session in 2 minutes (else `rate_limited`); a retry while the same kind is pending returns that request and sends no new push. |
| R9 | Crew streaks: one streak for each pair of friends. A completed crew session with at least 15 minutes of planned focus (pause time not counted) adds one day for each pair (owner, member) once per local day. The day counts only if the last day of the pair was the day before; after a missed day the streak starts again at 1. A shorter session still completes but adds no day. A session that the server auto-completed (no end report) adds no day until a late on-time end report verifies it. Only accepted friends who said "I'm in" (R21) get the day. An early exit or a counted interruption resets the streaks of each pair (owner, 'in' member) in that session to 0 and records who broke it. |
| R10 | Lock screen actions: quit alerts have 🤡 💀 🐌 💪 buttons; exit requests have "Stay 💪" and "Let go"; friend requests have "Accept". |
| R11 | Optional money stake: $5, $10, $20 or a custom amount (USD 1-100), a charity name and a referee (a crew member who has not turned on "never make me referee", R24). The stake is live only after the referee accepts (R22). On an early exit with a live stake the server makes a pledge "owed". The owner marks it paid, the referee confirms or forgives. The app never moves money (honor system; App Store rules). |
| R12 | Pushes to a user who is in an active focus session (crew or solo) are held until that session's planned end. Time-critical pushes (`crew_started`, `exit_request`) are dropped instead of held. |
| R13 | "Start solo": when the crew is empty, the start card offers "Start solo" and "Add crew" (or "Invite a friend" with no friends). |
| R14 | Capped escalation: `escalation_level` = number of early exits by the owner in the last 7 days, max 3. Level 1: crew, normal copy. Level 2: crew, copy says "2nd quit this week". Level 3: crew plus the accepted friends who turned on "tell me when friends struggle" (R25), copy says "3rd quit this week". Never more than level 3; from the 4th quit the copy uses the real count ("4th quit this week") while the level stays 3. Per recipient: at most 6 social pushes for each actor per hour; over the cap a push waits in `push_outbox` until the hour resets (only `crew_started`, `exit_request` and `exit_response` are dropped). Reactions to one alert collapse into one push (`apns-collapse-id` `reactions.<alert_id>`) that names every reactor; the first in each 10 minutes makes a sound, later ones update it silently. |
| R15 | A crash or a lost local session ends the crew session as `interrupted`. The first interruption in 7 days makes an `interrupted` alert (feed only, no push, no streak reset). A second interruption in 7 days counts as an early exit. |
| R16 | Phone call: the owner can pause the crew session for a call (max 2 pauses, 10 min each). The planned end moves by the pause time. The end report carries the pause time that the device measured, and the server credits at most that much (a failed resume call or the 10 minute auto-resume must not turn an on-time end into an early exit). A failed resume call is retried (2 s, 10 s, 30 s). iOS auto-detects an active call (CXCallObserver) while the app runs and offers the pause. |
| R17 | Emergency exit: the owner asks the crew to excuse them (optional reason). The first crew member who taps "Let go" approves it. The session ends as `approved_exit`: no alert, no streak reset, no stake. Max 3 approved emergency exits for each 30 days. The request expires after 5 minutes. The end counts as `approved_exit` only if it comes within 5 minutes after the newest approval (`exit_requests.approved_at`); a later end is an early exit. |
| R18 | Clown photos expire 24 hours after the alert. The server deletes the file and clears `photo_path`. The UI shows "Photo expired". |
| R19 | Unfriend: `remove_friend` removes the other user from the crew of each open session of both users (ended sessions keep their crew). Crew lookups (`is_session_crew`, streaks) need an accepted friendship. |
| R21 | Crew membership is an RSVP. `start_crew_session` adds each friend as `invited`; the `crew_started` push is the invite ("Sam wants you on a 50-min session", lock screen "I'm in" / "Not tonight"). The friend answers `in` or `declined` and can change the answer while the session is open; `leave_crew` leaves an ongoing session (status `declined`, `left_at` set, no alert, no streak change). Only `in` members get exit requests, the quit alert (push, feed, reactions) and streak days or breaks. An invite nobody answers stays `invited` and counts for nothing. Rows from before this rule are `in`. |
| R22 | The referee must accept before the stake is live. A new stake is `pending` for 10 minutes (`stake_answer_by`, or the planned end if sooner). The referee's invite asks for the role too (lock screen "I'm in + referee" / "Not tonight"). Yes: `live`. No, leaving the crew, or saying "Not tonight": `declined`. No answer in time: `expired` (job each minute). Declined or expired: the session runs without a stake and the owner gets a `stake_off` push; the owner sees the answers and the stake in "Your crew" on the Crew tab. A late yes joins the crew but does not turn the stake on. |
| R23 | A pledge that nobody acts on for 14 days closes itself (`auto_closed = true`): `owed` -> `forgiven`, `paid_claimed` -> `confirmed` (the owner's word stands; honor system). |
| R24 | Per-friend settings (my settings about one friend, all off by default): **Mute** (no social push with that friend as the actor), **Only tell me if they quit** (from that friend only `quit_alert`, `photo_added`, `exit_request`, `exit_closed`, `stake_owed`, `stake_off`; the referee invite still comes so the 10-minute window can work, unless muted), **Never make me referee** (`start_crew_session` raises `referee_not_allowed`; the crew picker leaves them out of the referee list). The in-app invite list shows invites whatever the push settings. |
| R25 | Escalation level 3 reaches friends outside the crew only if they turned on "tell me when friends struggle" (`social_settings.notify_friend_struggles`, off by default). The same rule applies to reading the alert (RLS), reacting and the badge. |
| R20 | Sign-out keeps the crew outbox of the user (`social.pendingEnds.<uid>`, `social.pendingPhotos.<uid>` and the queued photo files). Sign-out tries to send it first; what is left is sent at the next sign-in of the same user. Account deletion drops it. |

## Database (migration `20261213000001_crew_v2.sql`, changed by `20261213000002_no_false_went_dark.sql`, `20261215000001_crew_integrity.sql` and `20261215000003_crew_consent.sql`)

### Changed tables

- `user_devices.apns_environment text null check in ('development','production')`
- `crew_sessions`: `stake_cents int null check between 100 and 10000`,
  `stake_charity text null (1-80 chars)`, `stake_referee_id uuid null`,
  `pause_count int not null default 0`, `paused_at timestamptz null`,
  `paused_seconds int not null default 0`. `end_reason` allows
  `completed | early_exit | approved_exit | interrupted`.
  `auto_completed boolean` (the job closed it at the planned end, no report)
  and `end_verified boolean not null default true` (false for an
  auto-completed session until a late on-time report).
- `crew_members` (R21): `status text not null default 'invited' check in ('invited','in','declined')`
  (existing rows `in`), `responded_at timestamptz null`, `left_at timestamptz null`.
- `crew_sessions` (R22): `stake_status text null check in ('pending','live','declined','expired')`
  (null with no stake; existing stakes `live`), `stake_answer_by timestamptz null`.
  A BEFORE INSERT trigger sets both and raises `referee_not_allowed` (R24).
- `stake_pledges.auto_closed boolean not null default false` (R23). A BEFORE INSERT
  trigger skips a pledge unless the session's stake is `live`.
- `quit_alerts`: `kind` allows `interrupted`; `escalation_level int not null default 1 check 1..3`;
  `photo_expires_at timestamptz null`.

### New tables (RLS on; clients read through RPCs only unless noted)

- `exit_requests(id uuid pk, session_id text fk, owner_id uuid, kind text check in ('talk_down','emergency'), reason text null (<=140), status text check in ('pending','withdrawn','approved','expired','used'), created_at, expires_at, approved_at timestamptz null)`
- `exit_request_responses(request_id uuid fk, member_id uuid, response text check in ('stay','release'), created_at, pk(request_id, member_id))`
- `crew_streaks(user_low uuid, user_high uuid, current int, best int, last_day date, broken_at timestamptz null, broken_by uuid null, pk(user_low,user_high))`
- `stake_pledges(id uuid pk, session_id text, owner_id uuid, referee_id uuid, amount_cents int, charity text, status text check in ('owed','paid_claimed','confirmed','forgiven'), created_at, updated_at)`
- `push_outbox(id uuid pk, recipient_id uuid, push_type text, ref_id text, release_after timestamptz, created_at, sent_at timestamptz null)`
- `friend_accept_events(id uuid pk, friendship_id uuid, requester_id uuid, addressee_id uuid, created_at)`
- `social_seen(user_id uuid pk, alerts_seen_at timestamptz)`
- `friend_settings(user_id uuid, friend_id uuid, muted bool, quit_only bool, never_referee bool, updated_at, pk(user_id, friend_id))` (R24; the settings of user_id about friend_id)
- `social_settings(user_id uuid pk, notify_friend_struggles bool default false, updated_at)` (R25)

### RPCs (security definer, `authenticated` only, errors as `raise exception '<code>'`)

| RPC | Args | Returns | Notes |
|-----|------|---------|-------|
| `start_crew_session` | existing args + `p_stake_cents int default null`, `p_stake_charity text default null`, `p_stake_referee uuid default null` | `crew_sessions` | Referee must be in the crew and must not have "never make me referee" for the owner (`referee_not_allowed`, 42501). Stake fields all or none; the stake starts `pending`. Members start `invited`. Fires `crew_started` (the invite). |
| `answer_crew_invite` | `p_session_id text, p_in boolean, p_referee boolean default null` | json `{session_id, status, is_referee, stake_status}` | R21, R22. Member of an open session only (`not_allowed`, `session_ended`). `p_referee` only for the referee (`not_referee`): true makes a pending stake live, false declines it. `p_in` false by the referee declines the stake. |
| `leave_crew` | `p_session_id text` | void | R21. Member only; open session only. A referee who leaves turns the stake off. Twice is fine. |
| `crew_rsvps` | `p_session_id text` | json `{session_id, stake_status, stake_answer_by, members:[{member_id, username, display_name, status, is_referee, responded_at}]}` | Owner only (`session_not_found`). |
| `my_crew_invites` | none | setof `(session_id, owner_id, username, display_name, started_at, planned_end_at, task_title, status, is_referee, stake_cents, stake_charity, stake_status, stake_answer_by)` | Open sessions where I am `invited`, or the referee of a stake that still waits. Stake fields only for the referee. |
| `my_friend_settings` | none | setof `(friend_id, muted, quit_only, never_referee)` | R24. |
| `set_friend_settings` | `p_friend uuid, p_muted bool, p_quit_only bool, p_never_referee bool` | void | Accepted friend only. All false deletes the row. |
| `referee_opt_outs` | none | setof uuid | My friends who said "never make me referee" about me. |
| `my_social_settings` | none | json `{notify_friend_struggles}` | R25. |
| `set_notify_friend_struggles` | `p_value bool` | void | R25. |
| `social_push_recipients` | `p_type text, p_ref text` | setof `(recipient_id uuid, role text)` | **service_role only.** The one place for push recipients (blocks, R21, R24, R25); see Push. |
| `end_crew_session` | `p_session_id, p_reason ('completed','early_exit','approved_exit','interrupted'), p_ended_at, p_client_now, p_client_paused_seconds int default null` | `quit_alerts` or null | `approved_exit` needs an approval from the last 5 minutes (else early_exit). Credits at most `p_client_paused_seconds` of pause (R16). A late report for an auto-completed session: an early exit opens it again (24 h); an on-time completed/interrupted report verifies it and adds the streak day (7 days). Applies R9, R11, R14, R15. |
| `request_exit` | `p_session_id text, p_kind text, p_reason text default null` | `exit_requests` | One pending request per session; a new one withdraws the old one. A pending request of the same kind is returned as is. `rate_limited` (PT429) for a second request of the same kind within 2 minutes. `emergency_limit` error at the R17 cap. |
| `respond_exit_request` | `p_request_id uuid, p_response text` | `exit_requests` | Crew member only. Emergency + release approves. |
| `withdraw_exit_request` | `p_request_id uuid` | void | Owner only. |
| `exit_request_status` | `p_request_id uuid` | json `{id, kind, status, expires_at, responses:[{member_id, username, display_name, response, created_at}]}` | Owner or crew member. Marks pending+past expiry as expired. |
| `pause_crew_session` | `p_session_id text` | `crew_sessions` | R16 limits; `pause_limit` error. |
| `resume_crew_session` | `p_session_id text` | `crew_sessions` | Adds the pause time (max 600 s) to `planned_end_at`. Auto-resume happens server-side after 10 min. |
| `my_crew_streaks` | none | setof `(friend_id uuid, username text, display_name text, current int, best int, broken_at timestamptz, broken_by uuid)` | Accepted friends only. |
| `crew_activity` | none | setof `(session_id text, owner_id uuid, username text, display_name text, started_at, planned_end_at, task_title text, paused boolean)` | Open sessions where I said "I'm in". |
| `my_stake_pledges` | none | setof `stake_pledges` + `owner_username, referee_username` | Where I am owner or referee. |
| `mark_stake_paid` | `p_pledge_id uuid` | `stake_pledges` | Owner: owed -> paid_claimed. |
| `confirm_stake_paid` | `p_pledge_id uuid` | `stake_pledges` | Referee: paid_claimed -> confirmed. |
| `forgive_stake` | `p_pledge_id uuid` | `stake_pledges` | Referee: owed/paid_claimed -> forgiven. |
| `social_badge_counts` | none | json `{incoming_requests int, unseen_alerts int, open_exit_requests int, crew_invites int}` | `crew_invites` = rows of `my_crew_invites`. |
| `mark_alerts_seen` | none | void | |
| `emergency_exits_left` | none | int | 3 minus approved emergencies in the last 30 days. |

## Push (`social_push` Edge Function)

Body: `{ "type": <type>, "id": <ref> }`.

| type | id | recipients | category | route |
|------|----|-----------|----------|-------|
| `friend_request` | friend_request_events.id | addressee | `FRIEND_REQUEST` | `/social/friends` |
| `friend_accepted` | friend_accept_events.id | requester | none | `/social/friends` |
| `crew_started` | crew_sessions.session_id | `invited` members (role `crew`; the referee of a pending stake has role `referee`) | `CREW_INVITE` (`REFEREE_INVITE` for role `referee`) | `/crew` |
| `quit_alert` | quit_alerts.id | `in` crew (+ opted-in friends at level 3, R25; lost_day: friends; interrupted: nobody) | `QUIT_ALERT` | `/social/alerts/<id>` |
| `photo_added` | quit_alerts.id | same as quit_alert | `QUIT_ALERT` | `/social/alerts/<id>` |
| `reaction` | `<alert_id>:<reactor_id>` | alert owner | none | `/social/alerts/<id>` |
| `exit_request` | exit_requests.id | `in` crew members | `EXIT_REQUEST` | `/crew/exit/<id>` |
| `exit_response` | `<request_id>:<member_id>` | owner | none | `/focus` |
| `stake_owed` | stake_pledges.id | referee | none | `/crew` |
| `exit_closed` | exit_requests.id | crew members | none | `/crew/exit/<id>` |
| `outbox` | push_outbox.id | stored recipient | as stored | as stored |
| `stake_off` | crew_sessions.session_id | owner (only while the session is open) | none | `/crew` |

Payload adds: `aps.category` (when set), `aps.interruption-level`
(`time-sensitive` only for an emergency `exit_request`, `passive` for
`exit_closed`, else `active`), and top-level ids `alert_id`, `request_id`,
`friendship_id`, `session_id` (for `crew_started`) when they apply. Pushes are text only: no clown photo or
photo URL (the photo expires after 24 h; the app shows it while valid). The
emergency reason never goes into push text.

Exit requests: `apns-expiration` = `expires_at`, `apns-collapse-id` =
`exit.<id>`. When the request stops being pending, a trigger sends
`exit_closed` with the same collapse id, which replaces it on the lock screen.
A lock screen answer that fails with `request_closed` posts a local notice
("That exit request is already over. Your answer was not sent.").

Quiet hours: 22:00 to 08:00 in the recipient's `day_settings.timezone`.
`friend_request`, `friend_accepted`, `quit_alert`, `photo_added`, `reaction`
and `stake_owed` are held in `push_outbox` until 08:00; `crew_started` is
dropped. Exit pushes ignore quiet hours. No time zone: no quiet hours.

Recipients (R21, R24, R25): the function gets them from
`social_push_recipients(type, id)` (service role). It applies blocks, the
RSVP status, mute and "only quits", and the level 3 opt-in. The function
must not read `crew_members` or `friendships` itself to pick recipients.
Suggested copy: `crew_started` "Sam wants you on a 50-min session" (role
`referee`: "...and as referee for $10"); `stake_off` "No stake this time:
Bo said no" / "...did not answer".

R12 hold: before sending, the function checks each recipient. Active focus =
an open `crew_sessions` row they own with `planned_end_at > now()`, or a
`focus_active_sessions` row with `planned_end_at > now()`. Held pushes go to
`push_outbox` (release at planned end + 60 s); `crew_started` and
`exit_request` are dropped. pg_cron `flush_push_outbox` runs each minute.

Consent jobs (pg_cron): `expire_stake_invites` each minute (R22; the update
fires `stake_off`), `close_stale_pledges` hourly (R23).

R1 environment: use `user_devices.apns_environment` when set; else
`APNS_USE_SANDBOX` (default now **false**); on HTTP 400 `BadDeviceToken`
retry the other host once and store the working environment.

## iOS native contract (`win_flutter/push_notifications` channel)

Dart -> native: `register`, `getToken`, `requestAlertPermission`,
`getAuthorizationStatus` -> `notDetermined|denied|authorized|provisional|ephemeral`,
`openNotificationSettings`, `getApnsEnvironment` -> `development|production`,
`getPendingNotificationActions` -> `[{action, alert_id?, request_id?, friendship_id?, session_id?}]`,
`clearPendingNotificationActions`, `startCallObserver`, `stopCallObserver`.

Native -> Dart: `onToken`, `onNotificationTap`, `onRemoteFocusCommand`,
`onNotificationAction {action, alert_id?, request_id?, friendship_id?, session_id?}`,
`onCallStateChanged {active: bool}`.

Action ids: `REACT_CLOWN`, `REACT_SKULL`, `REACT_SNAIL`, `REACT_TRY_AGAIN`
(💪 maps to reaction key `try_again`), `EXIT_STAY`, `EXIT_RELEASE`,
`FRIEND_ACCEPT`, `CREW_IN`, `CREW_DECLINE`, `CREW_REFEREE` (categories
`CREW_INVITE`: I'm in / Not tonight; `REFEREE_INVITE`: I'm in + referee /
Not tonight; they carry `session_id`). Actions run in the background (no `.foreground`);
native stores each action, then delivers it to Dart (live engine) or keeps
it for `getPendingNotificationActions` on the next start.

## Client routes

- `/crew` (tab), `/crew/exit/:id` (crew member answers an exit request),
  existing `/social/*` stay valid.
