-- pgTAP tests for 20261208000001_delete_my_account.sql.
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end.
--
-- Users:
--   A = aaaa... deletes the account.
--   B = bbbb... stays. B is a friend of A, is in a crew of A and has A in a crew.

begin;

create extension if not exists pgtap with schema extensions;

select plan(15);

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

-- Act as the authenticated role, but with no user id in the JWT.
create function pg_temp.login_without_sub()
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', '{"role":"authenticated"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

-- Each user table and the filter that finds the rows of one user (%1$L = user id).
create function pg_temp.user_tables()
returns table (table_name text, filter text)
language sql
as $$
  values
    ('tasks', 'user_id = %1$L'),
    ('task_subtasks', 'task_id in (select id from public.tasks where user_id = %1$L)'),
    ('habits', 'user_id = %1$L'),
    ('habit_completions', 'habit_id in (select id from public.habits where user_id = %1$L)'),
    ('daily_reflections', 'user_id = %1$L'),
    ('scoring_settings', 'user_id = %1$L'),
    ('trackers', 'user_id = %1$L'),
    ('tracker_tallies', 'user_id = %1$L'),
    ('note_templates', 'user_id = %1$L'),
    ('notes', 'user_id = %1$L'),
    ('note_tags', 'user_id = %1$L'),
    ('note_links', 'user_id = %1$L'),
    ('focus_active_sessions', 'user_id = %1$L'),
    ('remote_focus_commands', 'user_id = %1$L'),
    ('user_devices', 'user_id = %1$L'),
    ('user_feedback', 'user_id = %1$L'),
    ('profiles', 'user_id = %1$L'),
    ('crew_sessions', 'owner_id = %1$L'),
    ('crew_members', 'member_id = %1$L'),
    ('quit_alerts', 'owner_id = %1$L'),
    ('reactions', 'reactor_id = %1$L'),
    ('friendships', 'requester_id = %1$L or addressee_id = %1$L'),
    ('friend_request_events', 'requester_id = %1$L or addressee_id = %1$L'),
    ('blocks', 'blocker_id = %1$L or blocked_id = %1$L'),
    ('admin_users', 'user_id = %1$L or created_by = %1$L'),
    ('rate_limits', 'key like ''%%:user:'' || %1$L')
$$;

-- The names of the user tables that hold one or more rows of p_id, in list order.
create function pg_temp.tables_with_rows(p_id uuid)
returns text[]
language plpgsql
as $$
declare
  v_row record;
  v_found boolean;
  v_out text[] := array[]::text[];
begin
  for v_row in select * from pg_temp.user_tables() loop
    execute format('select exists (select 1 from public.%I where %s)',
                   v_row.table_name, format(v_row.filter, p_id))
      into v_found;
    if v_found then
      v_out := v_out || v_row.table_name;
    end if;
  end loop;
  return v_out;
end;
$$;

-- Rows that each user owns alone.
create function pg_temp.seed_user(p_id uuid, p_username text)
returns void
language plpgsql
as $$
declare
  v_task uuid;
  v_habit uuid;
  v_tracker uuid;
  v_template uuid;
  v_note uuid;
begin
  insert into public.tasks (user_id, title, type, date)
  values (p_id, 'Task', 'must-win', current_date) returning id into v_task;
  insert into public.task_subtasks (task_id, title) values (v_task, 'Step');

  insert into public.habits (user_id, name) values (p_id, 'Walk') returning id into v_habit;
  insert into public.habit_completions (habit_id, date, completed) values (v_habit, current_date, true);
  insert into public.daily_reflections (user_id, date, note) values (p_id, current_date, 'Good day');
  insert into public.scoring_settings (user_id, categories) values (p_id, '[]'::jsonb);

  insert into public.trackers (user_id, name, items)
  values (p_id, 'Water', '[]'::jsonb) returning id into v_tracker;
  insert into public.tracker_tallies (user_id, tracker_id, item_key, date, count)
  values (p_id, v_tracker, 'glass', to_char(current_date, 'YYYY-MM-DD'), 1);

  insert into public.note_templates (user_id, name, content)
  values (p_id, 'Template', '') returning id into v_template;
  insert into public.notes (user_id, title, template_id)
  values (p_id, 'Note', v_template) returning id into v_note;
  insert into public.note_tags (user_id, note_id, tag) values (p_id, v_note, 'tag');
  insert into public.note_links (user_id, source_type, source_id, target_type, target_id)
  values (p_id, 'note', v_note, 'task', v_task);

  insert into public.focus_active_sessions (user_id, session_id, policy_id, started_at, planned_end_at)
  values (p_id, 'focus-' || p_username, 'policy', now(), now() + interval '25 minutes');
  insert into public.remote_focus_commands (user_id, command, status, source_platform)
  values (p_id, 'start', 'completed', 'macos');
  insert into public.user_devices (user_id, platform, push_token)
  values (p_id, 'ios', 'token-' || p_username);

  insert into public.user_feedback (user_id, kind, description) values (p_id, 'bug', 'Bug');
  insert into public.profiles (user_id, username) values (p_id, p_username);

  insert into public.rate_limits (key, bucket, count)
  values ('assistant:user:' || p_id::text, 1, 1), ('prd:user:' || p_id::text, 1, 1);
end;
$$;

-- ---------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------

select pg_temp.create_user('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'del-a@example.com');
select pg_temp.create_user('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'del-b@example.com');

select pg_temp.seed_user('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'del_a');
select pg_temp.seed_user('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'del_b');

-- Social graph: A and B are friends. A blocks B (direct rows; the RPCs do not allow both).
with f as (
  insert into public.friendships (requester_id, addressee_id, status)
  values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'accepted')
  returning id
)
insert into public.friend_request_events (friendship_id, requester_id, addressee_id)
select f.id, 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' from f;

insert into public.blocks (blocker_id, blocked_id)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');

-- Crews: session del_sa of A with B as member, session del_sb of B with A as member.
-- Each session has an alert. Each user reacts to the alert of the other user.
insert into public.crew_sessions (session_id, owner_id, planned_end_at)
values
  ('del_sa', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', now() + interval '1 hour'),
  ('del_sb', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', now() + interval '1 hour');
insert into public.crew_members (session_id, member_id)
values
  ('del_sa', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'),
  ('del_sb', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
insert into public.quit_alerts (session_id, owner_id, kind, minutes_left, minutes_in)
values
  ('del_sa', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'early_exit', 10, 15),
  ('del_sb', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'early_exit', 10, 15);
update public.crew_sessions s
set alert_id = a.id
from public.quit_alerts a
where a.session_id = s.session_id and s.session_id in ('del_sa', 'del_sb');
insert into public.reactions (alert_id, reactor_id, reaction_key)
select a.id, 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'clown' from public.quit_alerts a where a.session_id = 'del_sa';
insert into public.reactions (alert_id, reactor_id, reaction_key)
select a.id, 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'snail' from public.quit_alerts a where a.session_id = 'del_sb';

-- Admin: A is an admin. A gave admin access to B (created_by has no "on delete" action).
insert into public.admin_users (user_id, created_by)
values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', null),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');

select is(
  pg_temp.tables_with_rows('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  (select array_agg(table_name) from pg_temp.user_tables()),
  'before the call, each user table holds rows of A'
);

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------

select ok(
  not has_function_privilege('anon', 'public.delete_my_account()', 'execute'),
  'anon has no execute privilege'
);
select ok(
  has_function_privilege('authenticated', 'public.delete_my_account()', 'execute'),
  'authenticated has the execute privilege'
);

set local role anon;
select throws_ok(
  $$select public.delete_my_account()$$,
  '42501', null::text,
  'anon cannot call delete_my_account'
);
reset role;

-- Authenticated role, but no user id in the JWT.
select pg_temp.login_without_sub();
select throws_ok(
  $$select public.delete_my_account()$$,
  '42501', 'not_authenticated',
  'a call with no user id raises not_authenticated'
);
reset role;

select is(
  (select count(*) from auth.users where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  1::bigint,
  'a rejected call deletes nothing'
);

-- ---------------------------------------------------------------------------
-- A deletes the account
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select lives_ok(
  $$select public.delete_my_account()$$,
  'A calls delete_my_account'
);
reset role;

select is(
  (select count(*) from auth.users where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  0::bigint,
  'the auth.users row of A is gone'
);
select is(
  pg_temp.tables_with_rows('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  array[]::text[],
  'no user table holds rows of A'
);

-- ---------------------------------------------------------------------------
-- B stays
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from auth.users where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'),
  1::bigint,
  'the auth.users row of B stays'
);
-- The shared rows (friendship, request event, block, crew memberships and
-- reactions) are gone. All other rows of B stay.
select is(
  pg_temp.tables_with_rows('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'),
  array[
    'tasks', 'task_subtasks', 'habits', 'habit_completions', 'daily_reflections',
    'scoring_settings', 'trackers', 'tracker_tallies', 'note_templates', 'notes',
    'note_tags', 'note_links', 'focus_active_sessions', 'remote_focus_commands',
    'user_devices', 'user_feedback', 'profiles', 'crew_sessions', 'quit_alerts',
    'admin_users', 'rate_limits'
  ]::text[],
  'the rows that B owns alone stay'
);
select is(
  (select created_by from public.admin_users where user_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'),
  null::uuid,
  'B stays an admin; created_by is null'
);
select isnt(
  (select alert_id from public.crew_sessions where session_id = 'del_sb'),
  null::uuid,
  'the session of B keeps its alert'
);
select is(
  (select count(*) from public.crew_members where session_id = 'del_sb'),
  0::bigint,
  'A is no longer a member of the crew of B'
);
select is(
  (select count(*) from public.reactions r
   join public.quit_alerts a on a.id = r.alert_id
   where a.session_id = 'del_sb'),
  0::bigint,
  'the reaction of A on the alert of B is gone'
);

select * from finish();

rollback;
