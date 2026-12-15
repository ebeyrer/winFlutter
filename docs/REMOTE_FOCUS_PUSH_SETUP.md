# Remote Focus Push Notifications – Supabase Setup

For remote focus commands to trigger silent APNs pushes to the iPhone, you need to finish configuring Supabase and Apple.

## 0. Link the repo to your Supabase project (required for `db push`)

`supabase db push` only works after the CLI knows which remote project to use.

1. **Log in** (if needed):  
   `supabase login`

2. **Link this repo** to your project:  
   `supabase link --project-ref YOUR_PROJECT_REF`

   **Where to get the project ref**
   - Supabase Dashboard → your project → **Settings** → **General** → “Reference ID”, or  
   - From your project URL: `https://YOUR_PROJECT_REF.supabase.co` → the subdomain is the ref.

3. Then run:  
   `supabase db push`

**If you see “Remote migration versions not found in local migrations directory”:**  
The remote DB has a migration version that no longer matches a local file (e.g. after renaming a migration). Repair it, then push again:

```bash
supabase migration repair --status reverted 20260112
supabase db push
```

Use the version the CLI printed (e.g. `20260112`). If it lists several, run `repair --status reverted <version>` for each, then `db push`.

## 1. Database

- Migrations are in place: `user_devices`, `remote_focus_commands`, and the trigger that calls the Edge Function.
- Apply them (after linking):  
  `supabase db push`

## 2. Apple (APNs)

1. In [Apple Developer](https://developer.apple.com/account/resources/authkeys/list):
   - Create an **APNs Auth Key** (Keys → + → Apple Push Notifications service).
   - Download the `.p8` file once (you can’t download it again).
   - Note: **Key ID**, **Team ID**, and your app’s **Bundle ID** (e.g. `com.yourcompany.winFlutter`).

2. APNs has two environments. The build decides which one its device token belongs to:

   | Build | APNs environment |
   |-------|------------------|
   | Run from Xcode (debug, development signing) | **sandbox** (`development`) |
   | **TestFlight** | **production** |
   | **App Store** | **production** |

   TestFlight builds are signed for distribution, so their tokens work only with production. A sandbox setting breaks every TestFlight push with `BadDeviceToken`.

   Since crew v2 (`docs/CREW_V2_SPEC.md`, rule R1) each `user_devices` row can store its own environment (`apns_environment`). The app sends it with the token. When it is set, the push uses it. When it is not set, the functions use `APNS_USE_SANDBOX` (default: production), and on `BadDeviceToken` they try the other host once and store the environment that worked. Thus one project serves Xcode builds and TestFlight builds at the same time.

## 3. Supabase Edge Function secrets

The `remote_focus_push` Edge Function needs these **secrets** (Supabase Dashboard → Project Settings → Edge Functions → Secrets, or `supabase secrets set`):

| Secret | Description |
|--------|-------------|
| `SUPABASE_URL` | Your project URL (e.g. `https://xxx.supabase.co`) |
| `SUPABASE_SERVICE_ROLE_KEY` | Service role key from Project Settings → API |
| `APNS_TEAM_ID` | Apple Team ID (10-character) |
| `APNS_KEY_ID` | APNs key ID (from the key you created) |
| `APNS_PRIVATE_KEY_P8` | **Full contents** of the `.p8` file (including `-----BEGIN PRIVATE KEY-----` / `-----END PRIVATE KEY-----`) |
| `APNS_BUNDLE_ID` | Your iOS app bundle ID (used as APNs topic) |
| `APNS_USE_SANDBOX` | Optional. Leave it unset (or `false`) for TestFlight and App Store. Set `true` only for a project that serves Xcode builds only. A device row with `apns_environment` ignores it. |

Example (CLI), for TestFlight and App Store builds:

```bash
supabase secrets set APNS_TEAM_ID=XXXXXXXXXX
supabase secrets set APNS_KEY_ID=YYYYYYYYYY
supabase secrets set APNS_PRIVATE_KEY_P8="$(cat AuthKey_XXXXX.p8)"
supabase secrets set APNS_BUNDLE_ID=com.yourcompany.winFlutter
# Do not set APNS_USE_SANDBOX=true for TestFlight: TestFlight uses production.
supabase secrets unset APNS_USE_SANDBOX
```

`SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are often already set; if not, add them the same way.

## 4. Database trigger → Edge Function (Vault)

The trigger that runs when a `remote_focus_commands` row is inserted calls the Edge Function via **pg_net**. It reads two values from **Supabase Vault** (`vault.decrypted_secrets`), **not** from Edge Function secrets:

- **Name:** `SUPABASE_URL` → value: your project URL
- **Name:** `SUPABASE_SERVICE_ROLE_KEY` → value: your service role key

If these are not in Vault, the trigger sends nothing (inserts still succeed; no push is sent). The social push triggers raise a `WARNING` in the database log in that case. Check the setup with `select public.social_push_config_status();` (see `docs/SOCIAL_PUSH_SETUP.md`).

### Step 1: Get the two values

1. **SUPABASE_URL**
   - Open [Supabase Dashboard](https://supabase.com/dashboard) → your project.
   - Go to **Project Settings** (gear icon in the left sidebar) → **API**.
   - Under **Project URL**, copy the URL (e.g. `https://mytllkdpadrwapwxytca.supabase.co`). No trailing slash.

2. **SUPABASE_SERVICE_ROLE_KEY**
   - Same page: **Project Settings** → **API**.
   - Under **Project API keys**, find **service_role** (labeled “secret”).
   - Click **Reveal** and copy the key. Treat it as a password; it bypasses RLS.

### Step 2: Add them to Vault

You can use either the **Dashboard** or **SQL**.

#### Option A: Dashboard

1. In the left sidebar, open **Database** → **Vault** (or **Integrations** → **Vault**, depending on your dashboard).
2. Click **Create new secret** (or **Add secret**).
3. **First secret:**
   - **Name:** `SUPABASE_URL` (exactly, no spaces).
   - **Secret value:** paste your Project URL (e.g. `https://xxxx.supabase.co`).
   - Save.
4. **Second secret:**
   - **Name:** `SUPABASE_SERVICE_ROLE_KEY` (exactly).
   - **Secret value:** paste your service_role key.
   - Save.

If the UI has a “Description” field, you can use it (e.g. “URL for remote_focus_push trigger”) but the **Name** must be exactly as above.

#### Option B: SQL (if Vault UI is hard to find)

1. Go to **SQL Editor** in the dashboard.
2. Run two statements (replace the placeholder values with your real URL and service_role key):

```sql
-- Replace the first argument with your Project URL, e.g. https://mytllkdpadrwapwxytca.supabase.co
select vault.create_secret(
  'https://YOUR_PROJECT_REF.supabase.co',
  'SUPABASE_URL',
  'Project URL for remote_focus_push trigger'
);

-- Replace the first argument with your service_role key (the long JWT)
select vault.create_secret(
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...',  -- your full service_role key
  'SUPABASE_SERVICE_ROLE_KEY',
  'Service role key for remote_focus_push trigger'
);
```

3. Run each `select vault.create_secret(...);` once. You should see a result row with an `id` or `create_secret` UUID.

### Step 3: Confirm

In **SQL Editor**, run:

```sql
select name, description from vault.decrypted_secrets where name in ('SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY');
```

You should see two rows with names `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`. (Do not paste the query result anywhere; it may expose the key.)

After that, when you insert a row into `remote_focus_commands`, the trigger will POST to `/functions/v1/remote_focus_push`, which will send the silent push to the user’s iOS devices.

## 5. App side (already implemented)

- The app registers for remote notifications and gets the APNs device token.
- It upserts the token into `user_devices` (via `PushNotificationService`).
- So once the app has run on a **real device** with a **signed-in user**, that device’s token should be in `user_devices`. The Edge Function looks up tokens there to send the push.

## 6. Social accountability setup

> Crew v2: the current checklist for the social pushes is `docs/SOCIAL_PUSH_SETUP.md`. This section stays for the history of the v1 setup.

The social feature (friends, crews, quit alerts, reactions, invite links) needs its own setup.
It reuses the APNs secrets and the Vault secrets from sections 3 and 4.
The feature sends visible pushes. It does not use silent pushes.

### 6.1 Apply the three migrations

The migrations are:
- `supabase/migrations/20261204000001_social_graph.sql`
- `supabase/migrations/20261204000002_crew_sessions.sql`
- `supabase/migrations/20261204000003_social_push_triggers.sql`

1. Link the repo (see section 0).
2. Run `supabase db push`.
3. Read the output. Make sure all three migrations apply with no error.

The migrations enable these extensions:
- `citext` (migration 1)
- `pg_net` and `supabase_vault` (migration 3)

File names: the four files use the version prefix `20261204`, followed by `_00000N`. The existing files `20260131_000001` and `20260131_000002` use the same form.
At the first `supabase db reset` (or `db push`), make sure that the CLI accepts these names and applies the files in the correct order. If the CLI rejects a name, rename the files.

### 6.2 The `detect_went_dark` job (check-in rule)

The migration `20261204000004_went_dark_check_in.sql` enables `pg_cron` and schedules the job `detect_went_dark` each minute.

Rule: if a crew session has no end report 30 minutes after its planned end, the crew gets "NAME never checked in from focus." This catches a deleted app, a sign-out, Screen Time access that is off, and a phone that stays offline.

The server does not use the heartbeat for this rule. iOS suspends the app when the phone locks, so a heartbeat gap is not a reliable signal.

Known limit: if the phone is offline for more than 30 minutes after the planned end, the crew gets the alert even if the session completed. The late "completed" report ends the session, but the alert stays.

Make sure that the job is active:

```sql
select jobname, schedule, active from cron.job where jobname = 'detect_went_dark';
```

### 6.3 Vault secrets

The push triggers read two Vault secrets. The names are the same as in section 4:
- `SUPABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY`

1. If you did section 4, do nothing. The secrets exist.
2. If the secrets do not exist, create them as in section 4, Step 2.
3. Run the query from section 4, Step 3. Make sure it returns two rows.

If a secret is missing, the trigger does nothing. Inserts still succeed, but no push is sent.

### 6.4 Function secrets for `social_push`

Supabase injects `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` into each Edge Function automatically. Do not set them as function secrets.
The function accepts only a request that has the service role key as its bearer token.
You must set only the Vault copies (section 6.3) and the `APNS_*` secrets below:

| Secret | Description |
|--------|-------------|
| `APNS_TEAM_ID` | Apple Team ID |
| `APNS_KEY_ID` | APNs key ID |
| `APNS_PRIVATE_KEY_P8` | Full contents of the `.p8` file |
| `APNS_BUNDLE_ID` | iOS bundle ID. It is the APNs topic. |
| `APNS_USE_SANDBOX` | Optional. Unset or `false` = production (TestFlight, App Store). See section 2. |

These are the same `APNS_*` secrets as in section 3. Edge Function secrets are shared by all functions in the project.
If the secrets from section 3 exist, do nothing. If not, set them with `supabase secrets set` as in section 3.

Device rows: a sign-out does not delete the `user_devices` row. Thus one push token can have rows for more than one user on the same iPhone.
`social_push` sends to a token only if the recipient has the newest row for that token. Owner follow-up: delete the device row at sign-out.

### 6.5 Deploy `social_push`

The owner runs this command. It is not part of the repo scripts.

```bash
supabase functions deploy social_push
```

Run the unit tests of the message text and the recipient rules first:

```bash
deno test supabase/functions/social_push
```

### 6.6 Run the pgTAP tests

The pgTAP tests were never run. Docker did not work on the build machine.
The tests are in `supabase/tests/social_graph_test.sql` and `supabase/tests/crew_sessions_test.sql`.

1. Start Docker.
2. If `supabase/config.toml` does not exist, run `supabase init`.
3. Run `supabase start`.
4. Run `supabase db reset`.
5. Run `supabase test db`.
6. Make sure all tests pass. If a test fails, fix the SQL before you push the migrations.

The tests do not need `pg_cron`. They call `detect_went_dark` directly.

### 6.7 Build the iOS app

The Swift changes were never compiled. They are in `ios/Runner/PushNotificationsPlugin.swift`, `ios/Runner/AppDelegate.swift` and `ios/Runner/SceneDelegate.swift`.

1. Run `cd ios && pod install`.
2. Open `ios/Runner.xcworkspace` in Xcode and build the Runner scheme.
3. Fix any compile error before you continue. The most likely cause is the `SocialNotificationDelegate` class.

### 6.8 Simulator checks

Run these checks after the build passes. Sign in to the app first.

Push banner and tap routing (Task 10):

1. Run the app in the simulator.
2. Run this command:

```bash
xcrun simctl push booted com.wintheyear.winFlutter.dev tools/push_samples/quit_alert.apns
```

3. Make sure a banner shows and a sound plays.
4. Tap the banner. Make sure the app opens `/social/alerts/test`. A "not found" screen is correct for this test id.
5. Repeat steps 2 to 4 with the app in the foreground.
6. Repeat steps 2 to 4 with the app killed (cold start).
7. Make sure the system alert permission prompt shows only once. The crew sheet and **Accept** ask for it.
8. Silent push regression: insert a `remote_focus_commands` row. Make sure the command still runs in the background and in the foreground.
9. Local notification regression: finish a focus session. Make sure the completion notification still shows and its tap still routes.

Invite link routing (Task 12):

1. Run this command with the app in the foreground:

```bash
xcrun simctl openurl booted wintheyear://add/sam
```

2. Make sure the app opens `/add/sam`.
3. Kill the app. Run the same command. Make sure the app opens `/add/sam` after a cold start.
4. After the domain exists (section 6.9), run `xcrun simctl openurl booted https://YOUR_DOMAIN/add/sam`. Make sure the app opens `/add/sam`.

### 6.9 Associated Domains and hosting for `web_invite/`

The folder `web_invite/` holds the invite page (`index.html`) and the Universal Links file (`.well-known/apple-app-site-association`).

1. Host the folder on a domain that you own. Use HTTPS.
2. Serve `/.well-known/apple-app-site-association` with the content type `application/json`.
3. Do not redirect that URL. Do not add a file extension.
4. Rewrite every `/add/*` path to `index.html`. The page reads the username from the path.
5. Make sure your host serves the dot folder `.well-known`. Some hosts hide it.
6. In the Apple Developer portal, add the **Associated Domains** capability to the App ID.
7. Regenerate the provisioning profile. Without the capability, signing fails or Universal Links do not work.
8. In Xcode, make sure the Runner target has the **Associated Domains** capability.

Apple caches the file on its CDN. A change can take time to show.

### 6.10 Replace the placeholders

| Placeholder | Where | Replace with |
|-------------|-------|--------------|
| `INVITE_BASE_URL` | `assets/env.example` (commented line), `assets/env`, or `--dart-define=INVITE_BASE_URL=...`. The default is in `lib/app/env.dart`. | `https://YOUR_DOMAIN/add/` (with the final `/`) |
| (no entry yet) | `ios/Runner/Runner.entitlements` | Add the `com.apple.developer.associated-domains` key with `applinks:YOUR_DOMAIN` |
| `INVITE_DOMAIN` | `web_invite/index.html` | `YOUR_DOMAIN` |
| `APP_STORE_URL` | `web_invite/index.html` (it holds `idAPP_STORE_ID`) | The App Store link of the app |
| App ID in the AASA file | `web_invite/.well-known/apple-app-site-association` | `TEAMID.RELEASE_BUNDLE_ID`. The file now holds the dev bundle ID `com.wintheyear.winFlutter.dev`. |
| Reaction art | `assets/reactions/*.png` (8 files). `tools/gen_reaction_placeholders.py` made the placeholders. | Final art with the same file names |

Run `python3 tools/gen_reaction_placeholders.py` from the repo root only if you want to make the placeholders again. It overwrites the final art.

### 6.11 Privacy policy

`web_invite/` is published to GitHub Pages by `.github/workflows/pages.yml` on each push to `main` that changes it:

- Privacy policy: https://ebeyrer.github.io/winFlutter/privacy/
- Terms of use: https://ebeyrer.github.io/winFlutter/terms/
- Invite page: https://ebeyrer.github.io/winFlutter/add/USERNAME (served through `404.html`, so the status is 404 but the page works)

Universal Links need the `apple-app-site-association` file at the root of a domain, so they do not work under `/winFlutter/`. For them, add a custom domain in the repository's Pages settings.

The policy is `web_invite/privacy/index.html`. It is served with the invite page at `https://YOUR_DOMAIN/privacy/`.

The terms of use are `web_invite/terms/index.html`, at `https://YOUR_DOMAIN/terms/`. Have a lawyer review both pages before release.

1. Replace `CONTACT_EMAIL` (both pages) with an address that someone reads. In the terms, also replace `OWNER_NAME` (the person or company that runs the app) and `GOVERNING_STATE`.
2. Set `PRIVACY_POLICY_URL=https://YOUR_DOMAIN/privacy/` and `TERMS_URL=https://YOUR_DOMAIN/terms/` in `assets/env` (or `--dart-define`). A release build does not start without the privacy URL.
3. Use the same URL in App Store Connect.
4. When the app starts to collect new data or uses a new service, update the page and its date.

The contacts match reads the email addresses in the phone contacts. The policy must say:
- The app asks for the contacts permission only when the user starts the match.
- The app sends normalized email addresses (trimmed, lowercase) to the server.
- The server stores nothing from the match.
- The server returns only profiles with `discoverable_by_email` turned on.
- The server accepts at most 2000 email addresses for each call.
- The server limits the match to 5 calls for each user in 3600 seconds.

### 6.12 Manual two-device checklist

Nobody ran these tests. Use two iPhones with two accounts. You can use one iPhone and SQL for the second user.

Quit alert and reaction:

1. On both devices, sign in, choose a username and allow alerts.
2. On device A, add device B as a friend. On device B, accept the request.
3. On device A, start a 10-minute focus session. Choose device B as crew.
4. On device A, quit the session early.
5. Make sure device B gets "NAME quit focus N min early." (with the task suffix if the task is not hidden).
6. On device B, open the alert and send a reaction.
7. Make sure device A gets "NAME reacted to your quit: LABEL".

Never checked in (section 6.2):

1. On device A, start a 5-minute focus session with device B as crew.
2. Put device A in airplane mode before the session ends. Keep it offline for 36 minutes.
3. Make sure device B gets "NAME never checked in from focus."
4. If no push arrives, run this query to check the job:

```sql
select status, return_message, start_time from cron.job_run_details order by start_time desc limit 5;
```

## Quick checklist

- [ ] Migrations applied: `supabase db push`
- [ ] APNs key created in Apple Developer; Key ID, Team ID, Bundle ID noted
- [ ] Edge Function secrets set for `remote_focus_push` (all `APNS_*` and Supabase URL/key)
- [ ] Vault secrets `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` set (so the DB trigger can call the Edge Function)
- [ ] App run on a real device and user signed in (so `user_devices` has a row with `push_token`)

Once all of the above are done, inserting a `remote_focus_commands` row for that user will cause a silent push to be sent to their iPhone.

Social accountability (section 6):

- [ ] Five social migrations applied (`20261204000001` to `20261204000005`). Each file has a unique version.
- [ ] Job `detect_went_dark` is active (section 6.2)
- [ ] `social_push` deployed: `supabase functions deploy social_push`
- [ ] pgTAP tests pass: `supabase test db`
- [ ] `pod install` and Xcode build pass
- [ ] Simulator checks pass (push banner, tap routing, `wintheyear://add/sam`)
- [ ] Invite domain hosted; AASA served as `application/json`; Associated Domains enabled
- [ ] Placeholders replaced; privacy policy updated
- [ ] Two-device checklist done
