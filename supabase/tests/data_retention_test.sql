-- pgTAP tests for 20261216000001_data_retention.sql.
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end. now() is the
-- same value in the whole transaction, also inside delete_my_account.
--
-- Users:
--   A = aaaa... deletes the account.
--   B = bbbb... stays. B reported photos of A.

begin;

create extension if not exists pgtap with schema extensions;

select plan(36);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function pg_temp.create_user(p_id uuid, p_email text)
returns void
language sql
as $$
  insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email,
          '{}'::jsonb, '{}'::jsonb, now(), now());
$$;

create function pg_temp.login_as(p_id uuid)
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_id::text, true);
end;
$$;

-- The due time of a path in clown_photo_removals (null: no row).
create function pg_temp.remove_after(p_path text)
returns timestamptz
language sql
as $$
  select remove_after from public.clown_photo_removals where path = p_path
$$;

create function pg_temp.has_object(p_name text)
returns boolean
language sql
as $$
  select exists (select 1 from storage.objects where bucket_id = 'clown-photos' and name = p_name)
$$;

-- ---------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------

-- call_edge_function needs these secrets to queue a request.
select vault.create_secret('http://localhost:54321', 'SUPABASE_URL')
where not exists (select 1 from vault.decrypted_secrets where name = 'SUPABASE_URL');
select vault.create_secret('test-service-role-key', 'SUPABASE_SERVICE_ROLE_KEY')
where not exists (select 1 from vault.decrypted_secrets where name = 'SUPABASE_SERVICE_ROLE_KEY');

select pg_temp.create_user('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'dr-a@example.com');
select pg_temp.create_user('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'dr-b@example.com');

-- Sessions and alerts of A:
--   dr_a1: review copy, report 10 days ago   -> kept until report + 90 days
--   dr_a2: review copy, report 100 days ago  -> removed now
--   dr_a3: reported 1 hour ago, not moved yet -> kept until report + 90 days
--   dr_a4: photo, no report                  -> removed with the account
-- Session dr_b1 of B: review copy, report 10 days ago (B stays).
insert into public.crew_sessions (session_id, owner_id, planned_end_at)
values
  ('dr_a1', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', now() + interval '1 hour'),
  ('dr_a2', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', now() + interval '1 hour'),
  ('dr_a3', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', now() + interval '1 hour'),
  ('dr_a4', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', now() + interval '1 hour'),
  ('dr_b1', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', now() + interval '1 hour');

insert into public.quit_alerts (session_id, owner_id, kind, minutes_left, minutes_in, photo_path)
values
  ('dr_a1', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'early_exit', 10, 15, null),
  ('dr_a2', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'early_exit', 10, 15, null),
  ('dr_a3', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'early_exit', 10, 15,
   'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a3.png'),
  ('dr_a4', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'early_exit', 10, 15,
   'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a4.png'),
  ('dr_b1', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'early_exit', 10, 15, null);

update public.quit_alerts
set review_photo_path = 'review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a1.png',
    photo_reported_at = now() - interval '10 days'
where session_id = 'dr_a1';
update public.quit_alerts
set review_photo_path = 'review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a2.png',
    photo_reported_at = now() - interval '100 days'
where session_id = 'dr_a2';
update public.quit_alerts
set photo_reported_at = now() - interval '1 hour'
where session_id = 'dr_a3';
update public.quit_alerts
set review_photo_path = 'review/bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb/dr_b1.png',
    photo_reported_at = now() - interval '10 days'
where session_id = 'dr_b1';

insert into storage.objects (bucket_id, name, owner)
values
  ('clown-photos', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a3.png', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  ('clown-photos', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a4.png', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  ('clown-photos', 'review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a1.png', null),
  ('clown-photos', 'review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a2.png', null),
  -- A review copy of A whose alert is already gone.
  ('clown-photos', 'review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/orphan.png', null),
  ('clown-photos', 'review/bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb/dr_b1.png', null);

-- Rate limit counters.
insert into public.rate_limits (key, bucket, count)
select 'social_push:reaction:' || a.id::text, 1, 1
from public.quit_alerts a where a.session_id in ('dr_a1', 'dr_b1');
insert into public.rate_limits (key, bucket, count)
values
  ('assistant:user:aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 1, 1),
  ('social_push:pair:aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa:bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 1, 1),
  ('social_push:pair:bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb:aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 1, 1),
  ('match_contacts:aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 1, 1),
  ('assistant:user:bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 1, 1),
  ('assistant:ip:203.0.113.7', 1, 1);

-- Apple tokens.
insert into public.apple_siwa_tokens (user_id, apple_sub, refresh_token)
values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'apple.sub.a', 'refresh-a'),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'apple.sub.b', 'refresh-b');

-- ---------------------------------------------------------------------------
-- clown_photo_removals: shape and privileges
-- ---------------------------------------------------------------------------

select has_table('public', 'clown_photo_removals', 'clown_photo_removals exists');

select ok(
  (select c.relrowsecurity and c.relforcerowsecurity
   from pg_class c where c.oid = 'public.clown_photo_removals'::regclass),
  'RLS is on and forced on clown_photo_removals'
);

select ok(
  not has_table_privilege('authenticated', 'public.clown_photo_removals', 'select')
  and not has_table_privilege('authenticated', 'public.clown_photo_removals', 'insert')
  and not has_table_privilege('anon', 'public.clown_photo_removals', 'select'),
  'clients have no privilege on clown_photo_removals'
);

select ok(
  has_table_privilege('service_role', 'public.clown_photo_removals', 'select')
  and has_table_privilege('service_role', 'public.clown_photo_removals', 'delete'),
  'service_role can read and delete clown_photo_removals'
);

select ok(
  not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'clown_photo_removals'
      and column_name like '%user%'
  ),
  'clown_photo_removals stores no user id'
);

-- ---------------------------------------------------------------------------
-- Review copies expire 90 days after the report
-- ---------------------------------------------------------------------------

select ok(
  not has_function_privilege('authenticated', 'public.expire_clown_photos(timestamptz)', 'execute'),
  'authenticated cannot call expire_clown_photos'
);

-- Before the deletion: dr_a2 (report 100 days ago) is due now.
-- dr_a1 and dr_b1 are due 80 days from now.
select is(public.expire_clown_photos(now()), 2, 'reported originals and overdue review copies are due');
select is(
  (select count(*)::int from net.http_request_queue where url like '%/functions/v1/clown_photo_expiry'),
  1,
  'a due review copy calls clown_photo_expiry'
);
-- From +24 hours, the photos of dr_a3 and dr_a4 (photo_path) are due too.
select is(public.expire_clown_photos(now() + interval '79 days'), 3, 'a review copy with a younger report is not due');
select is(public.expire_clown_photos(now() + interval '81 days'), 5, 'review copies are due 90 days after the report');

-- ---------------------------------------------------------------------------
-- rate_limits purge
-- ---------------------------------------------------------------------------

select ok(
  not has_function_privilege('authenticated', 'public.purge_rate_limits(timestamptz)', 'execute')
  and not has_function_privilege('anon', 'public.purge_rate_limits(timestamptz)', 'execute'),
  'clients cannot call purge_rate_limits'
);

select is(
  (select schedule from cron.job where jobname = 'purge_rate_limits'),
  '23 * * * *',
  'purge_rate_limits runs each hour'
);
select is(
  (select command from cron.job where jobname = 'purge_rate_limits'),
  'select public.purge_rate_limits()',
  'the job calls purge_rate_limits'
);

insert into public.rate_limits (key, bucket, count, created_at, updated_at)
values
  ('dr:old', 1, 1, now() - interval '3 days', now() - interval '49 hours'),
  ('dr:recent', 1, 1, now() - interval '3 days', now() - interval '47 hours');

select is(public.purge_rate_limits(now()), 1, 'purge_rate_limits deletes one row');
select ok(
  not exists (select 1 from public.rate_limits where key = 'dr:old')
  and exists (select 1 from public.rate_limits where key = 'dr:recent'),
  'a counter not updated for 2 days goes; a newer counter stays'
);

-- ---------------------------------------------------------------------------
-- delete_my_account
-- ---------------------------------------------------------------------------

create temp table t_ids as
select session_id, id from public.quit_alerts where session_id in ('dr_a1', 'dr_b1');
grant select on t_ids to authenticated;

select pg_temp.login_as('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select lives_ok($$select public.delete_my_account()$$, 'A deletes the account');
reset role;

select is(
  (select count(*)::int from public.quit_alerts where owner_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  0,
  'the alerts of A are gone'
);

-- Reported photos.
select is(
  pg_temp.remove_after('review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a1.png'),
  now() + interval '80 days',
  'a review copy with a report less than 90 days old is kept until report + 90 days'
);
select is(
  pg_temp.remove_after('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a3.png'),
  now() - interval '1 hour' + interval '90 days',
  'a reported photo not moved yet is kept until report + 90 days'
);
select is(
  pg_temp.remove_after('review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a2.png'),
  now(),
  'a review copy with an old report is removed now'
);
select is(
  pg_temp.remove_after('review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/orphan.png'),
  now(),
  'a review copy of the user with no alert is removed now'
);
select is(
  (select count(*)::int from public.clown_photo_removals),
  5,
  'all A photos and no B photos are queued'
);

select ok(
  pg_temp.has_object('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a3.png'),
  'the kept reported photo stays in storage'
);
select ok(
  pg_temp.has_object('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a4.png')
  and pg_temp.remove_after('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a4.png') = now(),
  'the unreported photo waits for immediate API deletion'
);
select ok(
  pg_temp.has_object('review/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/dr_a2.png'),
  'the review copies wait for the Storage API delete (no orphaned file)'
);
select is(
  (select review_photo_path from public.quit_alerts where session_id = 'dr_b1'),
  'review/bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb/dr_b1.png',
  'the review copy of B stays'
);

-- The job: dr_a2 and orphan are due now; dr_a1 and dr_b1 at +80 days;
-- dr_a3 at +90 days - 1 hour.
select is(public.expire_clown_photos(now()), 3, 'the photos queued for now are due');
select is(public.expire_clown_photos(now() + interval '81 days'), 5, 'the kept review copies are due after 90 days');
select is(public.expire_clown_photos(now() + interval '91 days'), 6, 'the kept reported photo is due after 90 days');

select is((select refresh_token from public.apple_revoke_queue), 'refresh-a',
  'a token left by a failed revoke survives deletion for the worker');

-- Rate limits.
select is(
  (select count(*)::int from public.rate_limits
   where strpos(key, 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') > 0),
  0,
  'every counter whose key contains the id of A is gone'
);
select ok(
  not exists (
    select 1 from public.rate_limits
    where key = 'social_push:reaction:' || (select id::text from t_ids where session_id = 'dr_a1')
  ),
  'the reaction counter of an alert of A is gone'
);
select is(
  (select count(*)::int from public.rate_limits
   where key in ('assistant:user:bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                 'assistant:ip:203.0.113.7',
                 'social_push:reaction:' || (select id::text from t_ids where session_id = 'dr_b1'))),
  3,
  'the counters of B and the IP counters stay'
);

-- Apple tokens.
select ok(
  not exists (select 1 from public.apple_siwa_tokens where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  'the Apple token of A is gone'
);
select ok(
  exists (select 1 from public.apple_siwa_tokens where user_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'),
  'the Apple token of B stays'
);

-- Clients cannot read the kept paths.
select pg_temp.login_as('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
select throws_ok(
  $$select * from public.clown_photo_removals$$,
  '42501', null::text,
  'a client cannot read clown_photo_removals'
);
reset role;

select * from finish();

rollback;
