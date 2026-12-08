-- pgTAP tests for 20261209000001_apple_siwa_tokens.sql.
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end.
--
-- Users:
--   A = aaaa... signed in with Apple and deletes the account.
--   B = bbbb... signed in with Apple and stays.

begin;

create extension if not exists pgtap with schema extensions;

select plan(17);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function pg_temp.create_user(p_id uuid, p_email text)
returns void
language sql
as $$
  insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email,
          '{"provider":"apple","providers":["apple"]}'::jsonb, '{}'::jsonb, now(), now());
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

create function pg_temp.login_as_service_role()
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'service_role', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------

select pg_temp.create_user('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a1b2c3@privaterelay.appleid.com');
select pg_temp.create_user('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'siwa-b@example.com');

-- ---------------------------------------------------------------------------
-- Table shape and privileges
-- ---------------------------------------------------------------------------

select has_table('public', 'apple_siwa_tokens', 'apple_siwa_tokens exists');

select ok(
  (select c.relrowsecurity and c.relforcerowsecurity
   from pg_class c
   where c.oid = 'public.apple_siwa_tokens'::regclass),
  'RLS is on and forced'
);

select is(
  (select count(*)::int from pg_policies
   where schemaname = 'public' and tablename = 'apple_siwa_tokens'),
  0,
  'the table has no RLS policy'
);

select ok(
  not has_table_privilege('authenticated', 'public.apple_siwa_tokens', 'select')
  and not has_table_privilege('authenticated', 'public.apple_siwa_tokens', 'insert')
  and not has_table_privilege('authenticated', 'public.apple_siwa_tokens', 'update')
  and not has_table_privilege('authenticated', 'public.apple_siwa_tokens', 'delete'),
  'authenticated has no privilege on the table'
);

select ok(
  not has_table_privilege('anon', 'public.apple_siwa_tokens', 'select')
  and not has_table_privilege('anon', 'public.apple_siwa_tokens', 'insert'),
  'anon has no privilege on the table'
);

select ok(
  has_table_privilege('service_role', 'public.apple_siwa_tokens', 'select')
  and has_table_privilege('service_role', 'public.apple_siwa_tokens', 'insert')
  and has_table_privilege('service_role', 'public.apple_siwa_tokens', 'update')
  and has_table_privilege('service_role', 'public.apple_siwa_tokens', 'delete'),
  'service_role can read and write the table'
);

-- ---------------------------------------------------------------------------
-- The service role writes the tokens (as the Edge Function does)
-- ---------------------------------------------------------------------------

select pg_temp.login_as_service_role();

select lives_ok(
  $$insert into public.apple_siwa_tokens (user_id, apple_sub, refresh_token)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'apple.sub.a', 'refresh-a'),
           ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'apple.sub.b', 'refresh-b')$$,
  'service_role inserts the tokens'
);

select lives_ok(
  $$insert into public.apple_siwa_tokens (user_id, apple_sub, refresh_token)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'apple.sub.a', 'refresh-a2')
    on conflict (user_id) do update
      set refresh_token = excluded.refresh_token, updated_at = now()$$,
  'service_role replaces the token of a user (upsert)'
);

select is(
  (select refresh_token from public.apple_siwa_tokens
   where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  'refresh-a2',
  'the upsert keeps one row with the new token'
);

reset role;

-- ---------------------------------------------------------------------------
-- A client cannot read or write a token, also not its own
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');

select throws_ok(
  $$select refresh_token from public.apple_siwa_tokens$$,
  '42501',
  null,
  'authenticated cannot read the tokens'
);

select throws_ok(
  $$insert into public.apple_siwa_tokens (user_id, apple_sub, refresh_token)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'x', 'y')$$,
  '42501',
  null,
  'authenticated cannot write a token'
);

select throws_ok(
  $$delete from public.apple_siwa_tokens$$,
  '42501',
  null,
  'authenticated cannot delete a token'
);

-- ---------------------------------------------------------------------------
-- delete_my_account
-- ---------------------------------------------------------------------------

select lives_ok(
  $$select public.delete_my_account()$$,
  'A deletes the account'
);

reset role;

select is(
  (select count(*)::int from public.apple_siwa_tokens
   where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  0,
  'the token of A is gone'
);

select is(
  (select refresh_token from public.apple_siwa_tokens
   where user_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'),
  'refresh-b',
  'the token of B stays'
);

select ok(
  (select p.prosrc like '%app.skip_task_ledger%'
   from pg_proc p
   where p.oid = 'public.delete_my_account()'::regprocedure),
  'delete_my_account still sets app.skip_task_ledger'
);

-- ---------------------------------------------------------------------------
-- Cascade from auth.users
-- ---------------------------------------------------------------------------

delete from auth.users where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

select is(
  (select count(*)::int from public.apple_siwa_tokens),
  0,
  'a delete of the auth user also deletes the token'
);

select * from finish();

rollback;
