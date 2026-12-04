# Social Accountability Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Users add friends, pick a crew for each focus session, and the crew gets a push alert (and can react with an image) when the user quits early or goes dark.

**Architecture:** Supabase holds the social graph and the crew sessions. Postgres functions (`security definer` RPCs) own each state change, so the server decides what is an early exit. Triggers call one Edge Function, `social_push`, through `pg_net`, which sends visible APNs pushes. A `pg_cron` job finds sessions that went dark. The Flutter app adds a `social` data layer and a `features/social` UI, and hooks into `ActiveFocusSessionController`.

**Tech Stack:** Flutter, Riverpod 2, go_router 14, supabase_flutter 2, Supabase Postgres (RLS, pgTAP, pg_cron, pg_net, Vault), Deno Edge Functions, APNs, `flutter_contacts`.

**Spec:** `docs/superpowers/specs/2026-12-04-social-accountability-design.md`

## Global Constraints

- iOS-only push for this version. Other platforms must no-op, not crash.
- Username: 3–20 characters, regex `^[a-z0-9_]{3,20}$`, unique case-insensitive.
- Reactions come from a fixed set of 8 keys only: `clown`, `sad_trophy`, `weak`, `facepalm`, `snail`, `yawn`, `skull`, `try_again`. No user uploads.
- Alert kinds: `early_exit`, `went_dark`. Emergency unlocks are out of scope.
- Heartbeat interval: 5 minutes. Went-dark threshold: 15 minutes with no heartbeat.
- Declined request: no push for a new request from the same requester for 7 days.
- Contacts match: emails only, normalized (trim, lowercase); server stores nothing; only profiles with `discoverable_by_email = true`; rate limit 5 calls per 3600 s per user.
- Push copy (exact):
  - early exit: `"{name} quit focus {n} min early."` plus `" Task: {task}."` if the task is not hidden.
  - went dark: `"{name} went dark {n} min into focus."` plus the same task suffix.
  - reaction: `"{name} reacted to your quit: {label}"`.
  - friend request: `"{name} wants to be your accountability friend."`
- `{name}` is `display_name` if set, else `@username`.
- A crew of zero is valid. Then no server session row is made.
- Do not commit the uncommitted iOS/focus files that exist in the working tree at plan start. Stage only the files of each task.

## Review Focus

1. **Early "completed" claim:** the app calls end with `completed` before `planned_end_at` (clock skew or a hacked client). Expect the server to treat it as `early_exit` (grace: 60 s). Test: Task 2, `end_completed_before_planned_end_is_early_exit`.
2. **Offline at the planned end:** the phone is offline at the end and reports `completed` hours later. Expect no alert. Test: Task 2, `late_completed_sends_no_alert` and `detect_went_dark_ignores_gap_after_planned_end`.
3. **Remote stop from the Mac:** a stop command ends the iPhone session with `userEarlyExit`. Expect one alert, not zero and not two. Test: Task 8, `remote_stop_sends_one_early_exit`.
4. **A blocked user in a crew or a search:** expect a blocked user to not show in search or contacts match, and the server to reject them as a crew member. Test: Task 1, `blocked_user_hidden_from_search_and_match`; Task 2, `start_rejects_non_friend_member`.
5. **Double end:** `endSession` runs twice (UI tap plus remote stop). Expect one alert. Test: Task 2, `second_end_is_noop`.

---

## File Structure

```
supabase/migrations/
  20261204_000001_social_graph.sql         # profiles, friendships, blocks, RPCs
  20261204_000002_crew_sessions.sql        # crew_sessions, crew_members, quit_alerts, reactions, RPCs, cron
  20261204_000003_social_push_triggers.sql # pg_net triggers -> social_push
supabase/tests/
  social_graph_test.sql                    # pgTAP
  crew_sessions_test.sql                   # pgTAP
supabase/functions/social_push/
  index.ts                                 # HTTP handler, APNs send
  messages.ts                              # pure push-copy builder
  messages_test.ts                         # deno test
lib/data/social/
  social_models.dart                       # Profile, FriendEdge, QuitAlert, Reaction, ReactionKey, AlertKind
  social_repository.dart                   # interface
  supabase_social_repository.dart          # RPC/table calls
  social_providers.dart                    # Riverpod providers
lib/features/social/
  crew_session_service.dart                # start/heartbeat/end/offline queue
  crew_preferences.dart                    # last crew + hide-task (SharedPreferences)
  ui/username_screen.dart
  ui/friends_screen.dart
  ui/user_profile_sheet.dart               # add / block / report
  ui/crew_picker_sheet.dart
  ui/alerts_screen.dart
  ui/alert_detail_screen.dart
assets/reactions/<key>.png                 # 8 placeholder images
web_invite/
  index.html                               # invite landing page
  .well-known/apple-app-site-association
test/social/
  fake_social_repository.dart
  social_models_test.dart
  crew_session_service_test.dart
  crew_preferences_test.dart
  username_screen_test.dart
  friends_screen_test.dart
  crew_picker_sheet_test.dart
  alert_detail_screen_test.dart
```

---

### Task 1: Social graph schema (profiles, friendships, blocks)

**Files:**
- Create: `supabase/migrations/20261204_000001_social_graph.sql`
- Test: `supabase/tests/social_graph_test.sql`

**Interfaces:**
- Produces tables:
  - `profiles(user_id uuid pk → auth.users, username citext unique check ~ '^[a-z0-9_]{3,20}$', display_name text, discoverable_by_email bool default true, created_at)`
  - `friendships(id uuid pk, requester_id, addressee_id, status text check in ('pending','accepted','declined'), declined_at timestamptz, created_at, updated_at)`, unique on `(least(requester_id,addressee_id), greatest(...))`
  - `blocks(blocker_id, blocked_id, created_at, pk(blocker_id, blocked_id))`
- Produces RPCs (all `security definer`, `search_path = public`, use `auth.uid()`):
  - `claim_username(p_username text, p_display_name text) returns profiles`
  - `search_profiles(p_query text) returns setof profiles` — prefix match on username, limit 20, excludes self and blocks in either direction
  - `send_friend_request(p_addressee uuid) returns friendships` — sets `notify` flag (see below)
  - `respond_friend_request(p_friendship uuid, p_accept bool) returns friendships`
  - `remove_friend(p_other uuid) returns void`
  - `block_user(p_other uuid) returns void` — also deletes the friendship
  - `unblock_user(p_other uuid) returns void`
  - `match_contacts(p_emails text[]) returns setof profiles`
  - `are_friends(a uuid, b uuid) returns bool` (stable, used by Task 2)
- Modifies `user_feedback`: extend the `kind` check constraint to `('bug', 'improvement', 'user_report')`.
- Produces table `friend_request_events(id, friendship_id, requester_id, addressee_id, created_at)`. `send_friend_request` inserts one row only when a push must go out. Task 3 triggers on this table.

- [ ] **Step 1: Write the failing pgTAP tests**

Use `tests.create_supabase_user` / `tests.authenticate_as` helpers from `basejump-supabase_test_helpers` (install the extension in the test file header), or write equivalent `set local request.jwt.claims` helpers at the top of the file.

Tests (one `ok`/`is`/`throws_ok` each):
- `claim_username_rejects_bad_format`: `'Ab'`, `'evan!'` and a 21-char name throw.
- `claim_username_is_case_insensitive_unique`: user B claims `'EVAN'` after A claims `'evan'` → throws.
- `send_then_accept_makes_friends`: `are_friends(a,b)` is true after accept.
- `only_addressee_can_respond`: A responds to own request → throws.
- `decline_suppresses_push_for_7_days`: after decline, a new `send_friend_request` from A sets status `pending` and inserts 0 rows in `friend_request_events`. With `declined_at` set to `now() - interval '8 days'`, it inserts 1 row.
- `blocked_user_hidden_from_search_and_match`: B blocks A → `search_profiles('a')` as A does not return B; `match_contacts` as A with B's email returns 0 rows; `send_friend_request(B)` as A throws.
- `match_contacts_respects_discoverable`: B sets `discoverable_by_email = false` → 0 rows.
- `match_contacts_rate_limited`: the 6th call within 3600 s throws (use `rate_limit_check('match_contacts:'||auth.uid(), 3600, 5)`).
- `rls_friendships_visible_to_parties_only`: user C selects from `friendships` → 0 rows.

- [ ] **Step 2: Run to verify failure**

Run: `supabase start && supabase test db`
Expected: FAIL (`function claim_username does not exist`).

- [ ] **Step 3: Write the migration**

Enable `citext`. RLS as in spec §7.10: `profiles` select for `authenticated`, write only through `claim_username` or own-row update of `display_name` / `discoverable_by_email`. `friendships` and `blocks`: select only for the parties; no direct insert/update/delete policies (RPCs only). `match_contacts` joins `auth.users` on `lower(email) = any(normalized input)`, caps input at 2000 emails, and returns only `user_id, username, display_name`.

- [ ] **Step 4: Run to verify pass**

Run: `supabase db reset && supabase test db`
Expected: all `social_graph_test.sql` tests PASS.

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20261204_000001_social_graph.sql supabase/tests/social_graph_test.sql
git commit -m "feat(social): add profiles, friendships and blocks schema"
```

---

### Task 2: Crew sessions, quit alerts, reactions and the went-dark job

**Files:**
- Create: `supabase/migrations/20261204_000002_crew_sessions.sql`
- Test: `supabase/tests/crew_sessions_test.sql`

**Interfaces:**
- Consumes: `are_friends`, `blocks` (Task 1).
- Produces tables:
  - `crew_sessions(session_id text pk, owner_id uuid, planned_end_at timestamptz, task_title text null, hide_task_name bool, started_at, last_heartbeat_at, ended_at null, end_reason text null check in ('completed','early_exit'), alert_id uuid null)`
  - `crew_members(session_id → crew_sessions, member_id uuid, pk(session_id, member_id))`
  - `quit_alerts(id uuid pk, session_id, owner_id, kind text check in ('early_exit','went_dark'), minutes_left int null, minutes_in int, task_title text null, created_at)`
  - `reactions(alert_id → quit_alerts, reactor_id, reaction_key text check in (the 8 keys), created_at, updated_at, pk(alert_id, reactor_id))`
- Produces RPCs:
  - `start_crew_session(p_session_id text, p_planned_end_at timestamptz, p_member_ids uuid[], p_task_title text, p_hide_task_name bool) returns crew_sessions` — rejects members that are not accepted friends or are blocked; stores `task_title` as null when hidden.
  - `crew_session_heartbeat(p_session_id text) returns void`
  - `end_crew_session(p_session_id text, p_reason text) returns quit_alerts` (null if no alert)
  - `react_to_alert(p_alert_id uuid, p_key text) returns reactions` — caller must be a crew member; upsert.
  - `detect_went_dark(p_now timestamptz default now()) returns int` — count of alerts made.
- RLS: owner and members select `crew_sessions`, `crew_members`, `quit_alerts`; owner and reactor select `reactions`. No direct writes (RPCs only).

- [ ] **Step 1: Write the failing pgTAP tests**

- `start_rejects_non_friend_member`: throws when a member is not an accepted friend.
- `hidden_task_not_stored`: `p_hide_task_name = true` → `task_title` is null.
- `end_early_exit_creates_alert`: `minutes_left` = ceil of remaining minutes, `kind = 'early_exit'`.
- `end_completed_before_planned_end_is_early_exit`: `completed` at `planned_end_at - 5 min` → alert with `kind = 'early_exit'`.
- `end_completed_within_grace_no_alert`: `completed` at `planned_end_at - 30 s` → no alert.
- `late_completed_sends_no_alert`: `completed` 3 hours after `planned_end_at`, heartbeat stopped 1 min before end → no alert.
- `second_end_is_noop`: second `end_crew_session` returns null and the alert count stays 1.
- `detect_went_dark_fires_after_15_min_gap`: heartbeat at T, planned end T+60 min, `detect_went_dark(T+16 min)` returns 1; alert `kind = 'went_dark'`, `minutes_in` = minutes from `started_at` to `last_heartbeat_at`.
- `detect_went_dark_ignores_gap_after_planned_end`: heartbeat at planned_end − 5 min, `detect_went_dark(planned_end + 20 min)` returns 0.
- `detect_went_dark_once_only`: a second run returns 0.
- `end_after_went_dark_keeps_alert`: `end_crew_session(..., 'early_exit')` after a went-dark alert returns null and makes no second alert.
- `only_members_react`: a non-member `react_to_alert` throws; a second react by a member replaces the key.
- `bad_reaction_key_rejected`: `'poop'` throws.

- [ ] **Step 2: Run to verify failure**

Run: `supabase test db`
Expected: FAIL (`function start_crew_session does not exist`).

- [ ] **Step 3: Write the migration**

The went-dark condition (the one algorithm the tests do not fully pin):

```sql
ended_at is null
and alert_id is null
and p_now >= last_heartbeat_at + interval '15 minutes'
and last_heartbeat_at + interval '15 minutes' <= planned_end_at
```

`end_crew_session`: lock the row `for update`; if `ended_at` is not null return null. Treat `completed` as `early_exit` if `now() < planned_end_at - interval '60 seconds'`. Insert an alert only for `early_exit` and only if `alert_id` is null. Set `ended_at`, `end_reason`, `alert_id`.

Schedule: `select cron.schedule('detect_went_dark', '* * * * *', $$select public.detect_went_dark()$$);` with `create extension if not exists pg_cron;`.

- [ ] **Step 4: Run to verify pass**

Run: `supabase db reset && supabase test db`
Expected: all tests PASS.

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20261204_000002_crew_sessions.sql supabase/tests/crew_sessions_test.sql
git commit -m "feat(social): add crew sessions, quit alerts, reactions and went-dark job"
```

---

### Task 3: `social_push` Edge Function and triggers

**Files:**
- Create: `supabase/functions/social_push/messages.ts`, `supabase/functions/social_push/messages_test.ts`, `supabase/functions/social_push/index.ts`
- Create: `supabase/migrations/20261204_000003_social_push_triggers.sql`

**Interfaces:**
- Consumes: tables from Tasks 1–2; `user_devices`; Vault secrets `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`; APNs env vars (same names as `remote_focus_push`).
- Request body: `{ "type": "friend_request" | "quit_alert" | "reaction", "id": "<uuid>" }` (`id` is the `friend_request_events.id`, `quit_alerts.id`, or `"<alert_id>:<reactor_id>"`).
- Push payload: `aps.alert.body` = copy from Global Constraints, `aps.sound = "default"`, custom key `route`:
  - friend request → `/social/friends`
  - quit alert → `/social/alerts/<alert_id>`
  - reaction → `/social/alerts/<alert_id>`
- `messages.ts` exports `buildMessage(input: MessageInput): string` where `MessageInput = { type, actorName, kind?, minutes?, taskTitle?, reactionKey? }`, and `REACTION_LABELS: Record<ReactionKey, string>` (`clown: "Clown"`, `sad_trophy: "Sad trophy"`, `weak: "Weak"`, `facepalm: "Facepalm"`, `snail: "Snail"`, `yawn: "Yawn"`, `skull: "Skull"`, `try_again: "Try again"`).

- [ ] **Step 1: Write the failing Deno tests**

If `deno` is not installed, run `brew install deno` first.

```ts
assertEquals(buildMessage({type:"quit_alert",actorName:"Evan",kind:"early_exit",minutes:18,taskTitle:"Write Q1 plan"}),
  "Evan quit focus 18 min early. Task: Write Q1 plan.");
assertEquals(buildMessage({type:"quit_alert",actorName:"@evan",kind:"went_dark",minutes:25}),
  "@evan went dark 25 min into focus.");
assertEquals(buildMessage({type:"reaction",actorName:"Sam",reactionKey:"clown"}),
  "Sam reacted to your quit: Clown");
assertEquals(buildMessage({type:"friend_request",actorName:"Sam"}),
  "Sam wants to be your accountability friend.");
```

- [ ] **Step 2: Run to verify failure**

Run: `deno test supabase/functions/social_push/messages_test.ts`
Expected: FAIL (module not found).

- [ ] **Step 3: Implement `messages.ts`, then `index.ts`**

`index.ts`: copy the auth check, env reads and APNs JWT signing from `supabase/functions/remote_focus_push/index.ts`. Use `apns-push-type: alert`, `apns-priority: 10`. Look up recipients:
- quit alert → all `crew_members.member_id` of the session
- reaction → the alert `owner_id`
- friend request → the `addressee_id`

Send to each `user_devices` row with `push_provider = 'apns'`. If APNs returns 410, delete that device row.

- [ ] **Step 4: Write the trigger migration**

Copy the Vault + `pg_net` pattern from `20260131_000001_remote_focus_push_trigger.sql`. Make one function `notify_social_push(p_type text, p_id text)` and three `after insert` triggers: on `friend_request_events`, on `quit_alerts`, and on `reactions` (insert **or update of reaction_key**). If the Vault secrets are missing, return without an error.

- [ ] **Step 5: Verify**

Run: `deno test supabase/functions/social_push/messages_test.ts && supabase db reset && supabase test db`
Expected: all PASS. Then run `supabase functions serve social_push` and `curl` it with a known `quit_alerts` id and the service role key. Expected: HTTP 200 with `{ "sent": <n> }`.

- [ ] **Step 6: Commit**

```bash
git add supabase/functions/social_push supabase/migrations/20261204_000003_social_push_triggers.sql
git commit -m "feat(social): send visible APNs pushes for requests, alerts and reactions"
```

---

### Task 4: Dart models and repository

**Files:**
- Create: `lib/data/social/social_models.dart`, `lib/data/social/social_repository.dart`, `lib/data/social/supabase_social_repository.dart`, `lib/data/social/social_providers.dart`
- Create: `test/social/fake_social_repository.dart`, `test/social/social_models_test.dart`

**Interfaces:**
- Produces in `social_models.dart`:
  - `class Profile { String userId; String username; String? displayName; bool discoverableByEmail; String get label; factory Profile.fromJson(Map<String, dynamic>); }` — `label` is `displayName ?? '@$username'`.
  - `enum FriendStatus { pending, accepted, declined }`
  - `class FriendEdge { String id; Profile other; FriendStatus status; bool incoming; }`
  - `enum AlertKind { earlyExit, wentDark }` with `fromWire('early_exit' | 'went_dark')`
  - `enum ReactionKey { clown, sadTrophy, weak, facepalm, snail, yawn, skull, tryAgain }` with `wire` (snake_case), `label` (same labels as Task 3), `assetPath` = `'assets/reactions/${wire}.png'`.
  - `class QuitAlert { String id; String sessionId; Profile owner; AlertKind kind; int? minutesLeft; int minutesIn; String? taskTitle; DateTime createdAt; }`
  - `class Reaction { String alertId; Profile reactor; ReactionKey key; DateTime createdAt; }`
  - `bool isValidUsername(String s)` — the Global Constraints regex.
- Produces `abstract interface class SocialRepository` with:
  - `Future<Profile?> myProfile()`
  - `Future<Profile> claimUsername(String username, {String? displayName})`
  - `Future<void> setDiscoverable(bool value)`
  - `Future<List<Profile>> search(String query)`
  - `Future<Profile?> profileByUsername(String username)`
  - `Future<List<FriendEdge>> friendEdges()`
  - `Future<void> sendRequest(String userId)`, `respond(String friendshipId, {required bool accept})`, `removeFriend(String userId)`, `block(String userId)`, `unblock(String userId)`
  - `Future<void> report(String userId, String reason)` — inserts into `user_feedback` with `kind = 'user_report'`, `description` = reason, `context = {"reported_user_id": userId}`
  - `Future<List<Profile>> matchContacts(List<String> normalizedEmails)`
  - `Future<void> startCrewSession({required String sessionId, required DateTime plannedEndAt, required List<String> memberIds, String? taskTitle, required bool hideTaskName})`
  - `Future<void> heartbeat(String sessionId)`
  - `Future<void> endCrewSession(String sessionId, {required bool completed})`
  - `Future<List<QuitAlert>> alerts()` — alerts where I am owner or crew, newest first
  - `Future<QuitAlert?> alert(String id)`
  - `Future<List<Reaction>> reactions(String alertId)`
  - `Future<void> react(String alertId, ReactionKey key)`
- Produces providers: `socialRepositoryProvider`, `myProfileProvider` (`FutureProvider<Profile?>`), `friendEdgesProvider`, `acceptedFriendsProvider` (`FutureProvider<List<Profile>>`), `alertsProvider`, `alertProvider.family<QuitAlert?, String>`, `reactionsProvider.family<List<Reaction>, String>`.
- `FakeSocialRepository` (test only): in-memory, records each call in `List<String> calls` (for example `'start:s1'`, `'heartbeat:s1'`, `'end:s1:completed'`, `'end:s1:early'`, `'react:<alertId>:clown'`, `'report:<userId>:<reason>'`), with a `bool offline` switch that makes each method throw `SocketException`.

- [ ] **Step 1: Write failing tests** — `social_models_test.dart`:
  - `isValidUsername` true for `'evan_1'`; false for `'Ev'`, `'evan!'`, `'a' * 21`.
  - `ReactionKey.sadTrophy.wire == 'sad_trophy'`, `.assetPath == 'assets/reactions/sad_trophy.png'`.
  - `AlertKind.fromWire('went_dark') == AlertKind.wentDark`.
  - `Profile(..., displayName: null, username: 'evan').label == '@evan'`.
- [ ] **Step 2: Run** `flutter test test/social/social_models_test.dart` → FAIL (missing imports).
- [ ] **Step 3: Implement** the models, the interface, `SupabaseSocialRepository` (RPC names from Tasks 1–2), the providers and the fake. Follow `lib/data/notes/notes_providers.dart` for the provider wiring.
- [ ] **Step 4: Run** `flutter test test/social && flutter analyze lib/data/social` → PASS, no issues.
- [ ] **Step 5: Commit** `feat(social): add social models and repository`.

---

### Task 5: Username screen with "Invited by"

**Files:**
- Create: `lib/features/social/ui/username_screen.dart`, `test/social/username_screen_test.dart`
- Modify: `lib/app/router.dart` (add `/social/username`, `/social/friends`, `/social/alerts`, `/social/alerts/:id`, `/add/:username`)

**Interfaces:**
- Consumes: `SocialRepository.claimUsername`, `profileByUsername`, `sendRequest`, `setDiscoverable`; `myProfileProvider`.
- Produces: `UsernameScreen({String? invitedBy})`. Route `/add/:username` → if no profile, `/social/username?invitedBy=<username>`; else opens `UserProfileSheet` (Task 6) for that username.
- Redirect rule: any `/social/*` route except `/social/username` redirects to `/social/username` when `myProfileProvider` is null. Non-social routes are not gated.

- [ ] **Step 1: Write failing widget tests** (with `FakeSocialRepository`):
  - `rejects_invalid_username`: enter `'Ev'` → the Save button is disabled and the helper text shows `3–20 characters: a–z, 0–9, _`.
  - `claims_and_sends_invite_request`: `invitedBy: 'sam'`, field prefilled `sam`, enter `evan`, tap Save → `calls` contains `'claim:evan'` then `'request:<sam id>'`.
  - `unknown_inviter_shows_error_but_keeps_profile`: inviter `ghost` not found → profile is claimed, a SnackBar shows `Could not find @ghost`.
  - `discoverable_switch_defaults_on`: the switch "Let friends find me by email" is on.
- [ ] **Step 2: Run** `flutter test test/social/username_screen_test.dart` → FAIL.
- [ ] **Step 3: Implement.** The "Invited by?" field has a Paste button that uses `Clipboard.getData` only on tap.
- [ ] **Step 4: Run** → PASS. Run `flutter analyze` → no new issues.
- [ ] **Step 5: Commit** `feat(social): add username screen and social routes`.

---

### Task 6: Friends screen, profile sheet, block and report

**Files:**
- Create: `lib/features/social/ui/friends_screen.dart`, `lib/features/social/ui/user_profile_sheet.dart`, `test/social/friends_screen_test.dart`
- Modify: `lib/features/settings/settings_screen.dart` (add a "Friends" entry → `/social/friends`)
- Modify: `pubspec.yaml` (add `share_plus`)

**Interfaces:**
- Consumes: `friendEdgesProvider`, `SocialRepository` methods from Task 4.
- Produces: `inviteLinkFor(String username) → Uri` in `friends_screen.dart`, from env `INVITE_BASE_URL` (in `lib/app/env.dart`), default `https://example.invalid/add/` until the owner gives the domain. `UserProfileSheet.show(BuildContext, Profile)`.

- [ ] **Step 1: Write failing widget tests:**
  - `shows_sections`: with one incoming, one outgoing and one accepted edge, the screen shows the headers `Requests`, `Sent`, `Friends` and each label.
  - `accept_calls_respond`: tap Accept → `calls` contains `'respond:<id>:true'`.
  - `search_debounces_and_lists`: type `sa` → after 300 ms, `calls` contains `'search:sa'` once.
  - `block_from_sheet_removes_friend`: open the sheet, tap Block, confirm → `calls` contains `'block:<id>'` and the friend leaves the list.
  - `report_from_sheet`: tap Report, pick "Offensive name" → `calls` contains `'report:<id>:Offensive name'`.
  - `invite_link_format`: `inviteLinkFor('evan').toString() == '<INVITE_BASE_URL>evan'`.
- [ ] **Step 2: Run** `flutter test test/social/friends_screen_test.dart` → FAIL.
- [ ] **Step 3: Implement.** "Share invite link" calls `Share.share('Hold me accountable on Win the Year: <link>')`.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(social): add friends screen with block and report`.

---

### Task 7: Contacts match

**Files:**
- Modify: `lib/features/social/ui/friends_screen.dart` (add "Find friends from contacts")
- Create: `lib/features/social/contacts_reader.dart`
- Modify: `pubspec.yaml` (add `flutter_contacts`), `ios/Runner/Info.plist` (`NSContactsUsageDescription` = `"Win the Year checks which of your contacts use the app. Contacts are not stored."`)
- Test: add to `test/social/friends_screen_test.dart`

**Interfaces:**
- Produces: `abstract interface class ContactsReader { Future<List<String>?> readEmails(); }` (null = permission denied), `FlutterContactsReader` implementation, `contactsReaderProvider`, and `List<String> normalizeEmails(Iterable<String>)` (trim, lowercase, drop empties and strings with no `@`, dedupe).

- [ ] **Step 1: Write failing tests:**
  - `normalizeEmails([' A@B.com', 'a@b.com', '', 'nope'])` equals `['a@b.com']`.
  - `contacts_match_lists_results`: fake reader returns 2 emails, fake repo matches 1 → the result list shows that profile with an "Add" button.
  - `contacts_permission_denied_shows_settings_hint`: reader returns null → text `Allow Contacts access in Settings to find friends.`
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** Ask for permission only on the button tap.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(social): find friends from contacts by email`.

---

### Task 8: Crew session service (start, heartbeat, end, offline queue)

**Files:**
- Create: `lib/features/social/crew_preferences.dart`, `lib/features/social/crew_session_service.dart`
- Modify: `lib/features/focus/focus_session_controller.dart` (`startSession`, `endSession`)
- Modify: `lib/features/focus/remote_focus_command_handler.dart` (local notification on remote start)
- Test: `test/social/crew_preferences_test.dart`, `test/social/crew_session_service_test.dart`, `test/focus/focus_session_controller_test.dart`

**Interfaces:**
- Consumes: `SocialRepository.startCrewSession`, `heartbeat`, `endCrewSession`; `notificationServiceProvider`; `restrictionEngineProvider.getPermissions()`.
- Produces:
  - `class CrewChoice { List<String> memberIds; bool hideTaskName; }`
  - `CrewPreferences` with `Future<CrewChoice> load()` and `Future<void> save(CrewChoice)` (SharedPreferences keys `social.lastCrew`, `social.hideTaskName`); `crewPreferencesProvider`.
  - `pendingCrewChoiceProvider` (`StateProvider<CrewChoice?>`): the UI (Task 9) sets it before start. If null at start, the service uses `CrewPreferences.load()` (this covers remote start).
  - `CrewSessionService` with:
    - `Future<void> onSessionStarted(FocusSession s, {String? taskTitle})` — no-op when the crew is empty; else calls `startCrewSession`, saves the choice, starts a 5-minute `Timer.periodic` heartbeat.
    - `Future<void> onAppResumed()` — sends one heartbeat. If `getPermissions()` shows Screen Time access is not granted and a session is active, it ends the session with `FocusSessionEndReason.userEarlyExit`.
    - `Future<void> onSessionEnded(FocusSession s, FocusSessionEndReason r)` — stops the timer, calls `endCrewSession(id, completed: r == FocusSessionEndReason.completed)`.
    - Offline queue: a failed `endCrewSession` is saved in SharedPreferences key `social.pendingEnds` and retried on the next `onAppResumed()` and on the next app start.
  - `crewSessionServiceProvider`.
- `ActiveFocusSessionController.startSession` calls `onSessionStarted` after the session persists (pass `_topTaskTitleForShield()`). `endSession` calls `onSessionEnded` for any active session. Neither call may block or fail the focus session: wrap in `try/catch` and use `unawaited` where the result is not needed.
- `remote_focus_command_handler.dart`: after a remote `start` with a non-empty crew, show a local notification `"Crew: {names} will know if you quit."`

- [ ] **Step 1: Write failing tests** (`fake_async` for timers):
  - `empty_crew_makes_no_server_call`.
  - `start_uses_pending_choice_then_saves_it`: `calls` has `'start:s1'`; `CrewPreferences.load()` returns the same member ids.
  - `remote_start_uses_last_crew`: `pendingCrewChoiceProvider` is null, prefs have `['u2']` → `start` is called with `['u2']`.
  - `heartbeat_every_5_minutes`: after 11 minutes, `calls` has 2 `'heartbeat:s1'` entries.
  - `end_completed_and_early`: `calls` ends with `'end:s1:completed'` or `'end:s1:early'`.
  - `offline_end_is_queued_and_retried`: `offline = true` at end → `social.pendingEnds` has `s1`; `offline = false`, `onAppResumed()` → `calls` has `'end:s1:early'` and the queue is empty.
  - `revoked_screen_time_ends_session_early`: the fake engine reports no permission on resume → the active session ends with `userEarlyExit`.
  - In `test/focus/focus_session_controller_test.dart`, `remote_stop_sends_one_early_exit`: start with a crew, call `endSession(userEarlyExit)` twice → exactly one `'end:...'` call.
  - Keep the existing test `startSession persists active and endSession moves it to history` passing, with `crewSessionServiceProvider` overridden by a fake.
- [ ] **Step 2: Run** `flutter test test/social test/focus` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter test` → all PASS.
- [ ] **Step 5: Commit** only the files of this task. `focus_session_controller.dart` and its test have uncommitted changes from before this plan. Use `git add -p` and stage only the crew hunks. If that is not possible, stop and ask the owner. Message: `feat(social): report crew sessions, heartbeats and ends to the server`.

---

### Task 9: Crew picker on the session start screen

**Files:**
- Create: `lib/features/social/ui/crew_picker_sheet.dart`, `test/social/crew_picker_sheet_test.dart`
- Modify: `lib/features/focus/ui/focus_dashboard_screen.dart` (the start flow near line 769)

**Interfaces:**
- Consumes: `acceptedFriendsProvider`, `CrewPreferences`, `pendingCrewChoiceProvider`.
- Produces: `CrewRow` widget (shows `"{n} friends will know if you quit."`, or `"No crew. Quits stay private."` when n = 0) and `CrewPickerSheet.show(context) → Future<CrewChoice?>` with friend checkboxes and the switch "Hide task name".

- [ ] **Step 1: Write failing widget tests:**
  - `row_defaults_to_last_crew`: prefs have 3 ids → the text is `3 friends will know if you quit.`
  - `zero_crew_text`: `No crew. Quits stay private.`
  - `picker_updates_pending_choice`: uncheck one friend, toggle Hide task name, tap Done → `pendingCrewChoiceProvider` holds 2 ids and `hideTaskName == true`.
  - `no_profile_hides_row`: with no profile the row shows `Set up a username to add a crew` and taps go to `/social/username`.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement**, and put `CrewRow` above the start button in the dashboard.
- [ ] **Step 4: Run** `flutter test` → PASS.
- [ ] **Step 5: Commit.** `focus_dashboard_screen.dart` has no uncommitted changes before this plan; check with `git diff --stat` first. Message: `feat(social): pick a crew before a focus session`.

---

### Task 10: Visible push permission and tap routing (iOS)

**Files:**
- Modify: `ios/Runner/PushNotificationsPlugin.swift`, `ios/Runner/AppDelegate.swift`
- Modify: `lib/platform/push/push_notification_service.dart`
- Test: manual on a device (APNs does not work in the simulator for remote pushes; use the simulator `xcrun simctl push` with a `.apns` file for the tap route).

**Interfaces:**
- New channel methods on `win_flutter/push_notifications`:
  - Dart → native `requestAlertPermission` → `bool`
  - native → Dart `onNotificationTap` with `{ "route": String }`
- `PushNotificationService.requestAlertPermission()`: call it when the user first saves a crew or accepts a friend. Do not call it on app start.
- A tap sets `pendingDeepLinkRouteProvider` (from `lib/platform/deep_link/deep_link_handler.dart`) to the `route`. Show the push as a banner when the app is in the foreground (`willPresent` → `[.banner, .sound]`).
- Do not change the silent-push path for `remote_focus_command_id`.

- [ ] **Step 1:** Add the native methods and the `UNUserNotificationCenterDelegate` handlers. Store a cold-start tap route and return it from a `getPendingNotificationRoute` method, as `getPendingRemoteFocusCommandId` does.
- [ ] **Step 2: Verify** with `xcrun simctl push booted <bundle id> tools/push_samples/quit_alert.apns` (create the sample with `"route": "/social/alerts/test"`). Expected: the banner shows; a tap opens the alert route (a "not found" state is fine at this point).
- [ ] **Step 3: Verify** that the remote focus silent push still works: insert a `remote_focus_commands` row and see the command run.
- [ ] **Step 4: Commit.** The Swift files in `ios/Runner/` may have earlier uncommitted changes (`RestrictionEnginePlugin.swift` does). Stage only `PushNotificationsPlugin.swift`, `AppDelegate.swift`, the Dart file and the sample. Message: `feat(push): show visible social pushes and route taps`.

---

### Task 11: Alerts list, alert detail and reactions

**Files:**
- Create: `lib/features/social/ui/alerts_screen.dart`, `lib/features/social/ui/alert_detail_screen.dart`, `test/social/alert_detail_screen_test.dart`
- Create: `assets/reactions/{clown,sad_trophy,weak,facepalm,snail,yawn,skull,try_again}.png` (placeholder art: a 256×256 PNG with the label text; generate with a script in `tools/`)
- Modify: `pubspec.yaml` (add `assets/reactions/`)

**Interfaces:**
- Consumes: `alertsProvider`, `alertProvider`, `reactionsProvider`, `SocialRepository.react`, `myProfileProvider`.
- Produces: `AlertsScreen` at `/social/alerts` (two tabs: `Mine`, `Friends`), `AlertDetailScreen(alertId)` at `/social/alerts/:id`.

- [ ] **Step 1: Write failing widget tests:**
  - `member_sees_grid_and_reacts`: as a crew member, the screen shows 8 images; tap `clown` → `calls` has `'react:<id>:clown'` and the clown tile is selected.
  - `owner_sees_reactions_not_grid`: as the owner, the screen shows the reactions list (`Sam · Clown`) and no grid.
  - `hidden_task_not_shown`: `taskTitle == null` → no `Task:` line.
  - `went_dark_copy`: `kind = wentDark, minutesIn = 25` → header `@evan went dark 25 min into focus.`
  - `missing_alert_shows_not_found`: `alert()` returns null → `This alert is no longer available.`
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement**, and add an "Alerts" entry beside "Friends" in settings.
- [ ] **Step 4: Run** `flutter test` → PASS.
- [ ] **Step 5: Commit** `feat(social): add alerts and image reactions`.

---

### Task 12: Invite links (Universal Links and landing page)

**Files:**
- Create: `web_invite/index.html`, `web_invite/.well-known/apple-app-site-association`
- Modify: `ios/Runner/Runner.entitlements` (`applinks:<domain>`), `ios/Runner/SceneDelegate.swift` (forward `NSUserActivity` web URLs to the deep link channel as route `/add/<username>`)

**Interfaces:**
- Consumes: route `/add/:username` (Task 5).
- The landing page reads the username from the path, shows `Invited by @<username>`, a "Copy invite" button that copies `<username>`, and the App Store button. The App Store URL and the domain are placeholders (`APP_STORE_URL`, `INVITE_DOMAIN`) at the top of the file.

- [ ] **Step 1:** Write the page and the AASA file (`paths: ["/add/*"]`, the app ID from the Xcode team and bundle ID).
- [ ] **Step 2: Verify** in the simulator: `xcrun simctl openurl booted wintheyear://add/sam` (custom scheme path, which works with no domain) → the app opens `/add/sam`.
- [ ] **Step 3: Commit** only the files above. Message: `feat(social): add invite landing page and link handling`.
- [ ] **Step 4:** Tell the owner that a real domain is needed to finish Universal Links. This is an open item in spec §9.

---

### Task 13: End-to-end check and docs

- [ ] **Step 1:** Run `supabase test db`, `deno test supabase/functions/social_push`, `flutter analyze` and `flutter test`. Expected: all PASS, no new analyzer issues.
- [ ] **Step 2:** On two devices (or one device and SQL as the second user): add a friend, start a 10-minute session with that friend as crew, quit early. Expected: the friend gets `"… quit focus N min early."`; a reaction comes back to the first device.
- [ ] **Step 3:** Start a session with a crew, then put the phone in airplane mode for 16 minutes. Expected: the friend gets `"… went dark N min into focus."`
- [ ] **Step 4:** Add a "Social accountability" section to `README.md` and the Supabase setup steps (enable `pg_cron`, deploy `social_push`, Vault secrets) to `docs/REMOTE_FOCUS_PUSH_SETUP.md`.
- [ ] **Step 5: Commit** `docs(social): document setup and the social feature`.
