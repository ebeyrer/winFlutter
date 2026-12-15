-- pgTAP tests for the security audit (SECURITY_AUDIT_REPORT.md,
-- "security risks.md") and 20261217000001_security_hardening.sql.
--
-- Run with: supabase test db (or tools/db_harness/run.sh)
--
-- The file runs in one transaction and rolls back at the end.
--
-- Users:
--   A = aaaa... owns rows in every core table.
--   B = bbbb... tries to read and change the rows of A.
--   M = cccc... is an admin.

begin;

create extension if not exists pgtap with schema extensions;

select plan(37);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function pg_temp.create_user(p_id uuid, p_email text)
returns void
language sql
as $$
  insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email, '{}'::jsonb, '{}'::jsonb, now(), now());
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

create function pg_temp.login_anon()
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'anon', true);
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

create function pg_temp.logout()
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

grant execute on all functions in schema pg_temp to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Catalog guards: every table in public has RLS, every SECURITY DEFINER
-- function in public pins its search_path.
-- ---------------------------------------------------------------------------

select is(
  (select coalesce(string_agg(c.relname, ', ' order by c.relname), '')
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relkind in ('r', 'p')
     and not c.relrowsecurity),
  '',
  'every table in public has row level security on'
);

select is(
  (select coalesce(string_agg(p.proname, ', ' order by p.proname), '')
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.prosecdef
     and not exists (
       select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%'
     )),
  '',
  'every SECURITY DEFINER function in public sets search_path'
);

select is(
  (select coalesce(string_agg(tablename || '.' || policyname, ', ' order by tablename), '')
   from pg_policies
   where schemaname = 'public'
     and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')
     and (qual = 'true' or with_check = 'true')),
  '',
  'no write policy in public is unconditional (using/with check true)'
);

-- ---------------------------------------------------------------------------
-- Setup: rows of A in each core table
-- ---------------------------------------------------------------------------

select pg_temp.create_user('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a@example.com');
select pg_temp.create_user('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b@example.com');
select pg_temp.create_user('cccccccc-cccc-cccc-cccc-cccccccccccc', 'm@example.com');
insert into public.admin_users (user_id) values ('cccccccc-cccc-cccc-cccc-cccccccccccc');

insert into public.tasks (id, user_id, title, type, date)
values ('a0000000-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'A secret task', 'must-win', '2026-12-15');
insert into public.task_subtasks (id, task_id, title)
values ('a0000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000001', 'A subtask');
insert into public.habits (id, user_id, name)
values ('a0000000-0000-0000-0000-000000000003', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'A habit');
insert into public.habit_completions (id, habit_id, date, completed)
values ('a0000000-0000-0000-0000-000000000004', 'a0000000-0000-0000-0000-000000000003', '2026-12-15', true);
insert into public.daily_reflections (id, user_id, date, note)
values ('a0000000-0000-0000-0000-000000000005', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '2026-12-15', 'A private reflection');
insert into public.scoring_settings (user_id, categories)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '{}'::jsonb);

-- ---------------------------------------------------------------------------
-- Core tables (the "critical" finding): B cannot see or change rows of A
-- ---------------------------------------------------------------------------

select pg_temp.login_as('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');

select is((select count(*)::int from public.tasks), 0, 'B sees no tasks of A');
select is((select count(*)::int from public.task_subtasks), 0, 'B sees no subtasks of A');
select is((select count(*)::int from public.habits), 0, 'B sees no habits of A');
select is((select count(*)::int from public.habit_completions), 0, 'B sees no habit completions of A');
select is((select count(*)::int from public.daily_reflections), 0, 'B sees no reflections of A');
select is((select count(*)::int from public.scoring_settings), 0, 'B sees no scoring settings of A');

update public.tasks set title = 'pwned' where id = 'a0000000-0000-0000-0000-000000000001';
update public.task_subtasks set title = 'pwned' where id = 'a0000000-0000-0000-0000-000000000002';
update public.habits set name = 'pwned' where id = 'a0000000-0000-0000-0000-000000000003';
update public.habit_completions set completed = false where id = 'a0000000-0000-0000-0000-000000000004';
update public.daily_reflections set note = 'pwned' where id = 'a0000000-0000-0000-0000-000000000005';
update public.scoring_settings set categories = '{"x":1}' where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
delete from public.tasks;
delete from public.task_subtasks;
delete from public.habits;
delete from public.habit_completions;
delete from public.daily_reflections;
delete from public.scoring_settings;

select throws_ok(
  $$insert into public.tasks (user_id, title, type, date)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'planted', 'must-win', '2026-12-15')$$,
  '42501', null,
  'B cannot insert a task for A'
);
select throws_ok(
  $$insert into public.task_subtasks (task_id, title)
    values ('a0000000-0000-0000-0000-000000000001', 'planted')$$,
  '42501', null,
  'B cannot add a subtask to a task of A'
);
select throws_ok(
  $$insert into public.habit_completions (habit_id, date, completed)
    values ('a0000000-0000-0000-0000-000000000003', '2026-12-16', true)$$,
  '42501', null,
  'B cannot add a completion to a habit of A'
);
select throws_ok(
  $$insert into public.daily_reflections (user_id, date, note)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '2026-12-16', 'planted')$$,
  '42501', null,
  'B cannot insert a reflection for A'
);

-- B cannot move an own row to A (update with check).
insert into public.tasks (id, user_id, title, type, date)
values ('b0000000-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'B task', 'nice-to-do', '2026-12-15');
select throws_ok(
  $$update public.tasks set user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
    where id = 'b0000000-0000-0000-0000-000000000001'$$,
  '42501', null,
  'B cannot hand an own task to A'
);

select pg_temp.logout();

select is(
  (select title from public.tasks where id = 'a0000000-0000-0000-0000-000000000001'),
  'A secret task', 'the task of A is unchanged'
);
select is(
  (select title from public.task_subtasks where id = 'a0000000-0000-0000-0000-000000000002'),
  'A subtask', 'the subtask of A is unchanged'
);
select is(
  (select name from public.habits where id = 'a0000000-0000-0000-0000-000000000003'),
  'A habit', 'the habit of A is unchanged'
);
select is(
  (select completed from public.habit_completions where id = 'a0000000-0000-0000-0000-000000000004'),
  true, 'the completion of A is unchanged'
);
select is(
  (select note from public.daily_reflections where id = 'a0000000-0000-0000-0000-000000000005'),
  'A private reflection', 'the reflection of A is unchanged'
);
select is(
  (select categories from public.scoring_settings where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  '{}'::jsonb, 'the scoring settings of A are unchanged'
);
select is(
  (select count(*)::int from public.tasks where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  1, 'no task was planted for A'
);

-- A still has full access to the own rows.
select pg_temp.login_as('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select is((select count(*)::int from public.tasks), 1, 'A sees the own task');
select is((select count(*)::int from public.habit_completions), 1, 'A sees the own completion');
select lives_ok(
  $$update public.daily_reflections set note = 'edited' where id = 'a0000000-0000-0000-0000-000000000005'$$,
  'A can edit the own reflection'
);
select pg_temp.logout();

-- ---------------------------------------------------------------------------
-- is_admin(uuid): no admin enumeration
-- ---------------------------------------------------------------------------

select pg_temp.login_as('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
select is(public.is_admin('cccccccc-cccc-cccc-cccc-cccccccccccc'), false, 'B cannot find out that M is an admin');
select is(public.is_admin('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'), false, 'B is not an admin');
select is(public.is_admin(), false, 'is_admin() is false for B');
select throws_ok('select * from public.admin_list_users()', 'P0001', 'Access denied. Admin privileges required.', 'B cannot list users');
select pg_temp.logout();

select pg_temp.login_as('cccccccc-cccc-cccc-cccc-cccccccccccc');
select is(public.is_admin('cccccccc-cccc-cccc-cccc-cccccccccccc'), true, 'M sees the own admin status (the app check)');
select is(public.is_admin(), true, 'is_admin() is true for M');
select is(public.is_admin('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'), false, 'an admin can check another user');
select lives_ok('select * from public.admin_list_users()', 'M can list users');
select pg_temp.logout();

-- ---------------------------------------------------------------------------
-- Execute privileges
-- ---------------------------------------------------------------------------

select is(has_function_privilege('anon', 'public.is_admin(uuid)', 'execute'), false, 'anon cannot call is_admin(uuid)');
select is(has_function_privilege('anon', 'public.admin_list_users()', 'execute'), false, 'anon cannot call admin_list_users()');
select is(has_function_privilege('authenticated', 'public.is_admin(uuid)', 'execute'), true, 'authenticated can call is_admin(uuid)');
select is(
  has_function_privilege('authenticated', 'public.notify_remote_focus_command()', 'execute'),
  false,
  'authenticated cannot call the remote focus trigger function'
);

-- The trigger still fires for an insert by a user without execute on it.
select pg_temp.login_as('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select lives_ok(
  $$insert into public.remote_focus_commands (user_id, command, duration_minutes, source_platform, target_platform)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'start', 25, 'macos', 'ios')$$,
  'a user can still insert a remote focus command (trigger fires)'
);
select pg_temp.logout();

select * from finish();

rollback;
