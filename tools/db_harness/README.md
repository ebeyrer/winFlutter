# Database test harness (no Docker)

This folder applies all migrations in `supabase/migrations` to a scratch
PostgreSQL 17 server and runs the SQL tests. Use it when `supabase start`
(Docker) is not available. It is not a full Supabase: it is a check of the
SQL, the RLS rules and the RPC logic.

## Run

```bash
brew install postgresql@17      # one time
tools/db_harness/run.sh         # all files in supabase/tests + scenario.sql
tools/db_harness/run.sh supabase/tests/crew_v2_test.sql   # one file
```

The script makes a new cluster in a temp folder, starts it on port 54329
(a Unix socket in that folder, no TCP), runs the files, then stops the server
and deletes the folder. Nothing stays running.

Set `PG_BIN` if `pg_ctl` and `psql` are not in
`/opt/homebrew/opt/postgresql@17/bin`.

## What is stubbed

`stubs.sql` makes only what the migrations and tests use:

| Supabase part | Stub |
|---------------|------|
| roles `anon`, `authenticated`, `service_role` | plain roles; default privileges in `public` like Supabase |
| `auth.users`, `auth.uid()` | a table; `auth.uid()` reads `request.jwt.claim.sub` or `request.jwt.claims` |
| `storage.buckets`, `storage.objects`, `storage.foldername()` | tables and the function. No files. |
| Vault | `vault.secrets` (no encryption), `vault.decrypted_secrets`, `vault.create_secret()` |
| pg_net | `net.http_post()` stores the request in `net.http_request_queue`. Nothing is sent. |
| pg_cron | `cron.job`, `cron.schedule()`, `cron.unschedule()`. No job runs. |
| pgTAP | `pgtap_shim.sql`: `plan`, `ok`, `is`, `isnt`, `lives_ok`, `throws_ok`, `results_eq`, `has_table`, `finish` |

`run.sh` comments out the lines `create extension if not exists pg_net /
supabase_vault / pg_cron / pgtap` in the migrations and tests, because the
stubs make those objects. `citext` and `pgcrypto` are real extensions.

## Limits

- The Edge Functions do not run. A test can only check that a trigger
  queued a request in `net.http_request_queue` (with Vault secrets set).
- The pgTAP shim is small. `results_eq` compares the text form of the rows.
- Storage files and the Storage API do not exist.
