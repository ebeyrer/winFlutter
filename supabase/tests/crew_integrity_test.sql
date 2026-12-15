-- pgTAP tests for 20261215000001_crew_integrity.sql.
--
-- Run with: supabase test db
-- Or, with no Docker: tools/db_harness/run.sh supabase/tests/crew_integrity_test.sql
--
-- The file runs in one transaction and rolls back at the end.
-- now() is the start time of the transaction and does not change. The tests
-- move time with updates as postgres. The owner has no day_settings row, so
-- the streak day is the UTC day of the end.

begin;

create extension if not exists pgtap with schema extensions;

select plan(47);

-- Crew consent (20261215000003_crew_consent.sql) has its own tests in
-- crew_consent_test.sql. This file tests the older rules, so each invited
-- friend counts as "I'm in" here (the change rolls back with the file).
alter table public.crew_members alter column status set default 'in';

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function pg_temp.create_user(p_id uuid, p_email text, p_username text)
returns void
language sql
as $$
  insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email, '{}'::jsonb, '{}'::jsonb, now(), now());
  insert into public.profiles (user_id, username, display_name)
  values (p_id, p_username, initcap(p_username));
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

-- The number of social_push requests of one type in the pg_net queue.
create function pg_temp.push_count(p_type text)
returns int
language sql
as $$
  select count(*)::int
  from net.http_request_queue q
  where q.url like '%/functions/v1/social_push'
    and convert_from(q.body, 'UTF8')::jsonb ->> 'type' = p_type;
$$;

-- Starts a crew session of A with the members (as A), then sets its start
-- and planned end (as postgres). Leaves the role reset.
create function pg_temp.session(
  p_id text,
  p_members uuid[],
  p_started interval,
  p_planned_end interval
)
returns void
language plpgsql
as $$
begin
  perform pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
  perform public.start_crew_session(p_id, now() + interval '1 hour', p_members, null, false);
  reset role;
  update public.crew_sessions
  set started_at = now() + p_started,
      planned_end_at = now() + p_planned_end
  where session_id = p_id;
end;
$$;

-- The newest request of a kind. Security definer: a client cannot read
-- exit_requests. Only this test file uses it.
create function pg_temp.request_id(p_session_id text, p_kind text)
returns uuid
language sql
security definer
as $$
  select r.id
  from public.exit_requests r
  where r.session_id = p_session_id and r.kind = p_kind
  order by r.created_at desc
  limit 1;
$$;

grant execute on function pg_temp.request_id(text, text) to authenticated;

create function pg_temp.streak(p_other uuid)
returns table (current int, best int, last_day date)
language sql
as $$
  select s.current, s.best, s.last_day
  from public.crew_streaks s
  where s.user_low = least('aaaaaaaa-0000-0000-0000-000000000000'::uuid, p_other)
    and s.user_high = greatest('aaaaaaaa-0000-0000-0000-000000000000'::uuid, p_other);
$$;

create function pg_temp.set_streak(p_other uuid, p_current int, p_last_day date)
returns void
language sql
as $$
  insert into public.crew_streaks (user_low, user_high, current, best, last_day)
  values (
    least('aaaaaaaa-0000-0000-0000-000000000000'::uuid, p_other),
    greatest('aaaaaaaa-0000-0000-0000-000000000000'::uuid, p_other),
    p_current, p_current, p_last_day
  )
  on conflict (user_low, user_high) do update
    set current = excluded.current, best = excluded.best, last_day = excluded.last_day;
$$;

select vault.create_secret('http://localhost:54321', 'SUPABASE_URL')
where not exists (select 1 from vault.decrypted_secrets where name = 'SUPABASE_URL');
select vault.create_secret('test-service-role-key', 'SUPABASE_SERVICE_ROLE_KEY')
where not exists (select 1 from vault.decrypted_secrets where name = 'SUPABASE_SERVICE_ROLE_KEY');

-- A owns the sessions. B and C are accepted friends of A.
select pg_temp.create_user('aaaaaaaa-0000-0000-0000-000000000000', 'a@example.com', 'alice');
select pg_temp.create_user('bbbbbbbb-0000-0000-0000-000000000000', 'b@example.com', 'bob');
select pg_temp.create_user('cccccccc-0000-0000-0000-000000000000', 'c@example.com', 'carl');

insert into public.friendships (requester_id, addressee_id, status)
values
  ('aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000', 'accepted'),
  ('aaaaaaaa-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000', 'accepted');

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------

select ok(
  has_function_privilege('authenticated', 'public.end_crew_session(text, text, timestamptz, timestamptz, int)', 'execute')
  and not has_function_privilege('anon', 'public.end_crew_session(text, text, timestamptz, timestamptz, int)', 'execute')
  and not has_function_privilege('authenticated', 'public.crew_streak_eligible(public.crew_sessions)', 'execute')
  and to_regprocedure('public.end_crew_session(text, text, timestamptz, timestamptz)') is null
  and to_regprocedure('public.end_crew_session_v2(text, text, timestamptz, timestamptz)') is null,
  'one end_crew_session (5 arguments) for clients; the helper is private'
);

-- ---------------------------------------------------------------------------
-- Fix 2: the client pause time caps the credited pause
-- ---------------------------------------------------------------------------

-- p1: 30 min of focus, planned end 60 s ago. The server pause started
-- 10 min ago and never got the resume. The client paused for 60 s.
select pg_temp.session('p1', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-31 minutes', interval '-60 seconds');
update public.crew_sessions
set paused_at = now() - interval '10 minutes', pause_count = 1
where session_id = 'p1';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  public.end_crew_session('p1', 'completed', now(), now(), 60),
  null,
  'pause cap: an on-time end after a failed resume makes no alert'
);
reset role;
select results_eq(
  $$select end_reason, paused_seconds, planned_end_at, paused_at from public.crew_sessions where session_id = 'p1'$$,
  $$values ('completed'::text, 60, now(), null::timestamptz)$$,
  'pause cap: only the 60 s of the client count'
);

-- p2: the 10 minute job resumed the server pause (600 s). The client saw 90 s.
select pg_temp.session('p2', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-31 minutes', interval '+510 seconds');
update public.crew_sessions
set paused_seconds = 600, pause_count = 1
where session_id = 'p2';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  public.end_crew_session('p2', 'completed', now(), now(), 90),
  null,
  'pause cap after the job resume: no alert'
);
reset role;
select results_eq(
  $$select end_reason, paused_seconds from public.crew_sessions where session_id = 'p2'$$,
  $$values ('completed'::text, 90)$$,
  'pause cap after the job resume: completed with 90 s of pause'
);

-- p3: the client cannot add pause time. No server pause, 5 min left.
select pg_temp.session('p3', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-25 minutes', interval '+5 minutes');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  (select kind from public.end_crew_session('p3', 'completed', now(), now(), 600)),
  'early_exit',
  'pause cap: a client pause above the server pause adds nothing'
);
reset role;
select is((select paused_seconds from public.crew_sessions where session_id = 'p3'), 0, 'p3 keeps 0 s of pause');

-- p4: an old client (no pause argument) gets the server pause.
select pg_temp.session('p4', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-31 minutes', interval '-60 seconds');
update public.crew_sessions set paused_at = now() - interval '5 minutes', pause_count = 1 where session_id = 'p4';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  (select kind from public.end_crew_session('p4', 'completed', now(), now())),
  'early_exit',
  'no client pause: the open server pause (300 s) moves the planned end'
);
reset role;
select is((select paused_seconds from public.crew_sessions where session_id = 'p4'), 300, 'p4 credits 300 s');

-- p1..p4 changed the streak of A and B. Start the streak tests clean.
delete from public.crew_streaks;

-- ---------------------------------------------------------------------------
-- Fix 3: a missed day resets the streak
-- ---------------------------------------------------------------------------

select pg_temp.set_streak('bbbbbbbb-0000-0000-0000-000000000000', 5, (now() at time zone 'UTC')::date - 3);
select pg_temp.session('k1', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-20 minutes', interval '0');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.end_crew_session('k1', 'completed')$$, 'A completes k1');
reset role;
select results_eq(
  $$select * from pg_temp.streak('bbbbbbbb-0000-0000-0000-000000000000')$$,
  $$select 1, 5, (now() at time zone 'UTC')::date$$,
  'a streak with a missed day starts again at 1 and keeps best'
);

select pg_temp.set_streak('bbbbbbbb-0000-0000-0000-000000000000', 5, (now() at time zone 'UTC')::date - 1);
select pg_temp.session('k2', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-20 minutes', interval '0');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.end_crew_session('k2', 'completed')$$, 'A completes k2');
reset role;
select results_eq(
  $$select * from pg_temp.streak('bbbbbbbb-0000-0000-0000-000000000000')$$,
  $$select 6, 6, (now() at time zone 'UTC')::date$$,
  'a streak from yesterday gets one more day'
);

select pg_temp.session('k3', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-20 minutes', interval '0');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.end_crew_session('k3', 'completed')$$, 'A completes k3 the same day');
reset role;
select is(
  (select current from pg_temp.streak('bbbbbbbb-0000-0000-0000-000000000000')),
  6,
  'a second session on the same day adds nothing'
);

-- ---------------------------------------------------------------------------
-- Fix 4: 15 minutes of planned focus for a streak day
-- ---------------------------------------------------------------------------

select pg_temp.set_streak('cccccccc-0000-0000-0000-000000000000', 2, (now() at time zone 'UTC')::date - 1);
-- m1: 10 minutes of focus.
select pg_temp.session('m1', array['cccccccc-0000-0000-0000-000000000000']::uuid[],
  interval '-10 minutes', interval '0');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.end_crew_session('m1', 'completed'), null, 'a 10 minute session completes with no alert');
reset role;
select is((select end_reason from public.crew_sessions where session_id = 'm1'), 'completed', 'm1 is completed');
select results_eq(
  $$select current, last_day from pg_temp.streak('cccccccc-0000-0000-0000-000000000000')$$,
  $$select 2, (now() at time zone 'UTC')::date - 1$$,
  'a 10 minute session adds no streak day'
);

-- m2: 20 minutes from start to end, but 10 of them are a call pause.
select pg_temp.session('m2', array['cccccccc-0000-0000-0000-000000000000']::uuid[],
  interval '-20 minutes', interval '0');
update public.crew_sessions set paused_seconds = 600, pause_count = 1 where session_id = 'm2';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.end_crew_session('m2', 'completed')$$, 'A completes m2');
reset role;
select is(
  (select current from pg_temp.streak('cccccccc-0000-0000-0000-000000000000')),
  2,
  'pause time does not count as focus for the 15 minutes'
);

-- ---------------------------------------------------------------------------
-- Fix 5: unfriend leaves the open crews; crew lookups need a friendship
-- ---------------------------------------------------------------------------

-- u1: open session of A (crew B, C). u2: ended session of A (crew B).
-- u3: open session of B (crew A).
select pg_temp.session('u1',
  array['bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000']::uuid[],
  interval '-5 minutes', interval '+25 minutes');
select pg_temp.session('u2', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-40 minutes', interval '-10 minutes');
update public.crew_sessions set ended_at = now() - interval '10 minutes', end_reason = 'completed'
where session_id = 'u2';
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('u3', now() + interval '30 minutes',
      array['aaaaaaaa-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'B starts u3 with A'
);

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.remove_friend('bbbbbbbb-0000-0000-0000-000000000000')$$,
  'A removes B'
);
reset role;
select results_eq(
  $$select session_id, member_id from public.crew_members
    where session_id in ('u1', 'u2', 'u3') order by session_id, member_id$$,
  $$values
    ('u1'::text, 'cccccccc-0000-0000-0000-000000000000'::uuid),
    ('u2'::text, 'bbbbbbbb-0000-0000-0000-000000000000'::uuid)$$,
  'unfriend removes B from the open crew of A and A from the open crew of B; ended crews stay'
);

-- C stays in the crew of u1 but is no longer a friend (no remove_friend call).
delete from public.friendships
where requester_id = 'aaaaaaaa-0000-0000-0000-000000000000'
  and addressee_id = 'cccccccc-0000-0000-0000-000000000000';
select is(
  public.is_session_crew('u1', 'cccccccc-0000-0000-0000-000000000000'),
  false,
  'is_session_crew needs an accepted friendship'
);
select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select is(
  (select count(*)::int from public.crew_activity() where session_id = 'u1'),
  0,
  'crew_activity hides the open session of a former friend'
);
reset role;
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.request_exit('u1', 'emergency')$$, 'A asks the crew of u1');
select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.respond_exit_request(
      pg_temp.request_id('u1', 'emergency'), 'release')$$,
  '42501', 'not_allowed',
  'a former friend cannot answer an exit request'
);
reset role;
insert into public.friendships (requester_id, addressee_id, status)
values ('aaaaaaaa-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000', 'accepted');

-- ---------------------------------------------------------------------------
-- Fix 6: exit request cooldown and a recent approval
-- ---------------------------------------------------------------------------

select pg_temp.session('e1', array['cccccccc-0000-0000-0000-000000000000']::uuid[],
  interval '-5 minutes', interval '+40 minutes');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.request_exit('e1', 'talk_down')$$, 'A asks for a talk down');
reset role;
create temp table t_push as select pg_temp.push_count('exit_request') as n;
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.request_exit('e1', 'talk_down')$$, 'a retry while pending is fine');
reset role;
select is(
  pg_temp.push_count('exit_request'),
  (select n from t_push),
  'the retry sends no second push'
);
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.withdraw_exit_request(
      (select id from public.request_exit('e1', 'talk_down')))$$,
  'A withdraws the talk down'
);
select throws_ok(
  $$select public.request_exit('e1', 'talk_down')$$,
  'PT429', 'rate_limited',
  'withdraw and ask again within 2 minutes is rate limited'
);

-- An approval that is older than 5 minutes does not excuse the end.
select lives_ok($$select public.request_exit('e1', 'emergency')$$, 'A asks for an emergency exit');
select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select is(
  (select approved_at from public.respond_exit_request(
     pg_temp.request_id('e1', 'emergency'), 'release')),
  now(),
  'the release sets approved_at'
);
reset role;
update public.exit_requests
set created_at = now() - interval '20 minutes',
    approved_at = now() - interval '19 minutes'
where session_id = 'e1' and kind = 'emergency';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  (select kind from public.end_crew_session('e1', 'approved_exit')),
  'early_exit',
  'an approval from 19 minutes ago is not an approved exit'
);
reset role;
select is(
  (select status from public.exit_requests where session_id = 'e1' and kind = 'emergency'),
  'approved',
  'the stale approval is not used'
);

-- A recent approval still works.
select pg_temp.session('e2', array['cccccccc-0000-0000-0000-000000000000']::uuid[],
  interval '-5 minutes', interval '+40 minutes');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.request_exit('e2', 'emergency')$$, 'A asks for an emergency exit in e2');
select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.respond_exit_request(
      pg_temp.request_id('e2', 'emergency'), 'release')$$,
  'C releases A'
);
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.end_crew_session('e2', 'approved_exit'), null, 'a recent approval is an approved exit');
reset role;
select is((select end_reason from public.crew_sessions where session_id = 'e2'), 'approved_exit', 'e2 ends as approved_exit');

-- ---------------------------------------------------------------------------
-- Sim follow-up: a counted day after a break clears broken_at and broken_by
-- ---------------------------------------------------------------------------

update public.crew_streaks
set current = 0, last_day = null, broken_at = now() - interval '1 day',
    broken_by = 'aaaaaaaa-0000-0000-0000-000000000000'
where user_high = 'cccccccc-0000-0000-0000-000000000000';
select pg_temp.session('r1', array['cccccccc-0000-0000-0000-000000000000']::uuid[],
  interval '-20 minutes', interval '0');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.end_crew_session('r1', 'completed')$$, 'A completes r1 after a break');
reset role;
select results_eq(
  $$select current, broken_at, broken_by from public.crew_streaks
    where user_high = 'cccccccc-0000-0000-0000-000000000000'$$,
  $$values (1, null::timestamptz, null::uuid)$$,
  'a restarted streak is no longer marked broken'
);

-- ---------------------------------------------------------------------------
-- Fix 7: auto-completed sessions are unverified and earn no streak day
-- ---------------------------------------------------------------------------

delete from public.crew_streaks;
-- The day before the day a1 ends (40 minutes ago), not before today: near
-- midnight UTC those differ and the late report would count no new day.
select pg_temp.set_streak('bbbbbbbb-0000-0000-0000-000000000000', 3,
  ((now() - interval '40 minutes') at time zone 'UTC')::date - 1);
insert into public.friendships (requester_id, addressee_id, status)
values ('aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000', 'accepted');
-- a1: 25 minutes of focus, planned end 40 minutes ago, no report.
select pg_temp.session('a1', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  interval '-65 minutes', interval '-40 minutes');
select is(public.detect_went_dark(now()), 1, 'the job auto-completes a1');
select results_eq(
  $$select s.end_reason, s.auto_completed, s.end_verified, t.current
    from public.crew_sessions s, pg_temp.streak('bbbbbbbb-0000-0000-0000-000000000000') t
    where s.session_id = 'a1'$$,
  $$values ('completed'::text, true, false, 3)$$,
  'an auto-completed session is unverified and adds no streak day'
);

-- The queued completed report arrives late, with the planned end as its end.
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  public.end_crew_session('a1', 'completed', now() - interval '40 minutes', now(), 0),
  null,
  'a late completed report makes no alert'
);
select lives_ok(
  $$select public.end_crew_session('a1', 'completed', now() - interval '40 minutes', now(), 0)$$,
  'a second late report is fine'
);
reset role;
select results_eq(
  $$select s.end_verified, t.current
    from public.crew_sessions s, pg_temp.streak('bbbbbbbb-0000-0000-0000-000000000000') t
    where s.session_id = 'a1'$$,
  $$values (true, 4)$$,
  'the late report verifies the session and adds the streak day once'
);

select * from finish();
rollback;
