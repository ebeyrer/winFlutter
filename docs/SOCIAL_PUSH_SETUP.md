# Social push setup (crew v2)

This is the checklist that makes the social pushes reach TestFlight and
App Store phones. The rules are in `docs/CREW_V2_SPEC.md` (R1, R5, R7, R12,
R14, R18). Do the steps in order. Each step has a check.

The chain of one push:

1. A database row changes (for example, a new `quit_alerts` row).
2. A trigger calls `public.notify_social_push(type, id)`.
3. That function reads two **Vault** secrets and calls the Edge Function
   `social_push` through **pg_net**.
4. `social_push` reads the **Edge Function secrets** `APNS_*` and sends the
   push to Apple.

A missing link stops the push with no error in the app. Steps 1 to 4 below
set each link. Step 5 checks them all.

## 0. Link the project

```bash
supabase login
supabase link --project-ref YOUR_PROJECT_REF
```

## 1. Edge Function secrets (APNs)

Supabase sets `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` for each Edge
Function. Do not set them. Set only the APNs secrets:

| Secret | Value |
|--------|-------|
| `APNS_TEAM_ID` | Apple Team ID (10 characters) |
| `APNS_KEY_ID` | Key ID of the APNs auth key (.p8) |
| `APNS_PRIVATE_KEY_P8` | The full content of the `.p8` file, with the BEGIN and END lines |
| `APNS_BUNDLE_ID` | The bundle ID of the app that gets the pushes (the APNs topic) |
| `APNS_USE_SANDBOX` | **Do not set it** (or set `false`). TestFlight and App Store use production. |

```bash
supabase secrets set APNS_TEAM_ID=XXXXXXXXXX
supabase secrets set APNS_KEY_ID=YYYYYYYYYY
supabase secrets set APNS_PRIVATE_KEY_P8="$(cat AuthKey_YYYYYYYYYY.p8)"
supabase secrets set APNS_BUNDLE_ID=YOUR_RELEASE_BUNDLE_ID
supabase secrets unset APNS_USE_SANDBOX   # an old "true" breaks TestFlight
supabase secrets list
```

Environments (R1): each `user_devices` row can store `apns_environment`
(`development` for a build from Xcode, `production` for TestFlight and the
App Store). The push uses it. A row with no value gets production first; on
`BadDeviceToken` the function tries sandbox once and stores the environment
that worked. Thus Xcode builds and TestFlight builds can share one project.

Check: `supabase secrets list` shows the four `APNS_*` names, and
`APNS_USE_SANDBOX` is absent or `false`.

## 2. Vault secrets (database to Edge Function)

The triggers and the cron jobs read these two Vault secrets. They are not
the Edge Function secrets from step 1.

| Vault name | Value |
|------------|-------|
| `SUPABASE_URL` | `https://YOUR_PROJECT_REF.supabase.co` (no final `/`) |
| `SUPABASE_SERVICE_ROLE_KEY` | The service_role key (Project Settings, API) |

In the SQL editor (run each statement one time; replace the values):

```sql
select vault.create_secret('https://YOUR_PROJECT_REF.supabase.co', 'SUPABASE_URL');
select vault.create_secret('YOUR_SERVICE_ROLE_KEY', 'SUPABASE_SERVICE_ROLE_KEY');
```

To change a value later:

```sql
select vault.update_secret(id, 'NEW_VALUE')
from vault.secrets where name = 'SUPABASE_URL';
```

Check: step 5, `vault_supabase_url` and `vault_service_role_key` are `true`.
If a secret is missing, each push writes a `WARNING` line
(`call_edge_function(social_push): missing Vault secret(s) ...`) to the
Postgres log (Dashboard, Logs, Postgres).

## 3. Deploy the Edge Functions

```bash
deno test supabase/functions/social_push supabase/functions/clown_photo_expiry
supabase functions deploy social_push clown_photo_expiry remote_focus_push
```

- `social_push`: all social pushes.
- `clown_photo_expiry`: removes clown photos 24 hours after the alert (R18).
- `remote_focus_push`: the silent remote focus push. It uses the same APNs
  environment rules.

Check: `supabase functions list` shows the three functions.

## 4. Apply the migrations

```bash
supabase db push
```

The migration `20261213000001_crew_v2.sql` adds the crew v2 tables and
RPCs, the push triggers and four pg_cron jobs:

| Job | Schedule | Work |
|-----|----------|------|
| `flush_push_outbox` | each minute | sends the held pushes (R12) |
| `resume_paused_crew_sessions` | each minute | ends a call pause after 10 minutes (R16) |
| `expire_exit_requests` | each minute | marks old exit requests expired (R8, R17) |
| `expire_clown_photos` | each 15 minutes | calls `clown_photo_expiry` when a photo is due (R18) |

To test the SQL without Docker first: `tools/db_harness/run.sh` (see
`tools/db_harness/README.md`).

## 5. Verify

Run in the SQL editor:

```sql
-- 1. Vault and extensions (booleans only, never a value).
--    In the SQL editor this works with no login. From the app, only an
--    admin (public.admin_users) can call it.
select public.social_push_config_status();
-- Want: {"vault_supabase_url": true, "vault_service_role_key": true,
--        "pg_net": true, "pg_cron": true}

-- 2. The jobs.
select jobname, schedule, active from cron.job order by jobname;
-- Want: detect_went_dark, expire_clown_photos, expire_exit_requests,
--       flush_push_outbox, resume_paused_crew_sessions, settle_day_results.

-- 3. The last runs of the jobs.
select j.jobname, d.status, d.return_message, d.start_time
from cron.job_run_details d join cron.job j using (jobid)
order by d.start_time desc limit 20;

-- 4. The last answers of the Edge Functions (pg_net keeps them about 6 hours).
select id, status_code, content, error_msg, created
from net._http_response
order by created desc limit 20;
-- Want: status_code 200 (or 404 "not_found" for a deleted row).
-- 401: the Vault key is not the service_role key of this project.
-- 500 "APNs env not configured": step 1 is missing.
-- error_msg not null: the Vault URL is wrong.

-- 5. Devices and their APNs environment.
select platform, apns_environment, count(*)
from public.user_devices group by 1, 2;

-- 6. Held pushes (R12).
select push_type, count(*) filter (where sent_at is null) as waiting,
       count(*) filter (where sent_at is not null) as sent
from public.push_outbox group by 1;
```

The function answers also show in the Dashboard: Edge Functions,
`social_push`, Logs. A failed APNs call logs `social_push: APNs <status>
<reason>`.

## 6. End-to-end test with two phones

Use two TestFlight builds with two accounts (A and B).

1. A sends a friend request to B. B gets "A wants to be your accountability friend."
2. B accepts. A gets "B accepted. You are crew now." (`friend_accepted`)
3. A starts a crew session with B. B gets "A started N min of focus." (`crew_started`)
4. A taps End early. B gets the exit request on the lock screen with
   "Stay" and "Let go" (`exit_request`; time-sensitive only for an emergency). B taps Stay.
   A gets "B says: stay." (`exit_response`)
5. A quits. B gets the quit alert (`quit_alert`). A late clown photo sends
   `photo_added`.
6. While B is in a focus session, B gets no social push. The pushes arrive
   about one minute after the planned end of B's session.

If a step fails, run the queries of step 5 and read `net._http_response`.

## Notes

- `APNS_USE_SANDBOX` was `true` by default before crew v2. If the project
  still has `APNS_USE_SANDBOX=true`, TestFlight pushes go to the sandbox
  host first and need the `BadDeviceToken` retry. Unset it.
- Time-sensitive pushes (`exit_request`) need the Time Sensitive
  Notifications capability in the iOS app. Without it, iOS shows them as
  normal pushes.
- Rate caps (R14): at most 6 pushes from one person to one recipient each
  hour, and one reaction push for each alert each 10 minutes. The counters
  are in `public.rate_limits` (keys `social_push:*`).
