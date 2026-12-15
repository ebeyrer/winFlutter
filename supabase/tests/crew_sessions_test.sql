-- pgTAP tests for crew sessions, quit alerts, reactions and the went-dark job (Task 2, check-in rule).
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end.
-- The helpers below live in pg_temp. Thus the file needs no extra extension.
--
-- Time: now() is the start time of the transaction and does not change.
-- The tests move time with updates on crew_sessions (as postgres) and with
-- the p_now argument of detect_went_dark. In this file, T = now().

begin;

create extension if not exists pgtap with schema extensions;

select plan(85);

-- Crew consent (20261215000003_crew_consent.sql) has its own tests in
-- crew_consent_test.sql. This file tests the older rules, so each invited
-- friend counts as "I'm in" here (the change rolls back with the file).
alter table public.crew_members alter column status set default 'in';

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- Make a user in auth.users with a fixed id.
create function pg_temp.create_user(p_id uuid, p_email text)
returns void
language sql
as $$
  insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email, '{}'::jsonb, '{}'::jsonb, now(), now());
$$;

-- Act as a signed-in user until the next "reset role" or the next call.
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

-- Count the alerts of one session (call as postgres).
create function pg_temp.alert_count(p_session_id text)
returns bigint
language sql
as $$
  select count(*) from public.quit_alerts where session_id = p_session_id;
$$;

-- Users:
--   A = 1111... owner of all sessions
--   B = 2222... accepted friend of A
--   C = 3333... not a friend of A
--   D = 4444... accepted friend of A, but D blocks A
select pg_temp.create_user('11111111-1111-1111-1111-111111111111', 'alice@example.com');
select pg_temp.create_user('22222222-2222-2222-2222-222222222222', 'bob@example.com');
select pg_temp.create_user('33333333-3333-3333-3333-333333333333', 'carl@example.com');
select pg_temp.create_user('44444444-4444-4444-4444-444444444444', 'dana@example.com');

-- The rows go in directly. Thus the A-D friendship stays while D blocks A.
insert into public.friendships (requester_id, addressee_id, status)
values
  ('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 'accepted'),
  ('11111111-1111-1111-1111-111111111111', '44444444-4444-4444-4444-444444444444', 'accepted');

insert into public.blocks (blocker_id, blocked_id)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111');

-- ---------------------------------------------------------------------------
-- start_crew_session: validation
-- ---------------------------------------------------------------------------
set local role anon;
select throws_ok(
  $$select public.start_crew_session('s0', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222']::uuid[], null, false)$$,
  '42501', null::text,
  'anon cannot call start_crew_session'
);
reset role;

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');

select throws_ok(
  $$select public.start_crew_session('s_nf', now() + interval '60 minutes',
      array['33333333-3333-3333-3333-333333333333']::uuid[], 'Task', false)$$,
  '42501', 'member_not_allowed',
  'start_rejects_non_friend_member: C is not an accepted friend of A'
);
select throws_ok(
  $$select public.start_crew_session('s_bl', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222', '44444444-4444-4444-4444-444444444444']::uuid[], 'Task', false)$$,
  '42501', 'member_not_allowed',
  'start rejects a friend who blocks the owner'
);
select throws_ok(
  $$select public.start_crew_session('s_em', now() + interval '60 minutes',
      array[]::uuid[], 'Task', false)$$,
  '22023', 'empty_crew',
  'start rejects an empty member list'
);
select throws_ok(
  $$select public.start_crew_session('s_nu', now() + interval '60 minutes',
      null, 'Task', false)$$,
  '22023', 'empty_crew',
  'start rejects a null member list'
);
select throws_ok(
  $$select public.start_crew_session('s_me', now() + interval '60 minutes',
      array['11111111-1111-1111-1111-111111111111']::uuid[], 'Task', false)$$,
  '22023', 'invalid_member',
  'start rejects the owner as a member'
);
select throws_ok(
  $$select public.start_crew_session('s_pa', now() - interval '1 minute',
      array['22222222-2222-2222-2222-222222222222']::uuid[], 'Task', false)$$,
  '22023', 'invalid_planned_end',
  'start rejects a planned end in the past'
);

reset role;
select is(
  (select count(*) from public.crew_sessions),
  0::bigint,
  'a rejected start makes no session row'
);

-- ---------------------------------------------------------------------------
-- hidden_task_not_stored (session s1; B is in the list two times)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.start_crew_session('s1', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222', '22222222-2222-2222-2222-222222222222']::uuid[],
      'Write Q1 plan', true)$$,
  'A starts s1 with B as crew and a hidden task'
);

reset role;
select is(
  (select task_title from public.crew_sessions where session_id = 's1'),
  null::text,
  'hidden_task_not_stored: task_title is null'
);
select is(
  (select hide_task_name from public.crew_sessions where session_id = 's1'),
  true,
  'hide_task_name is stored'
);
select is(
  (select count(*) from public.crew_members where session_id = 's1'),
  1::bigint,
  'start removes duplicate members'
);

-- A second start with the same id by the same owner returns the row and changes nothing.
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select s.hide_task_name
   from public.start_crew_session('s1', now() + interval '90 minutes',
     array['22222222-2222-2222-2222-222222222222']::uuid[], 'Other', false) s),
  true,
  'a second start with the same id returns the stored row'
);

reset role;
select is(
  (select planned_end_at from public.crew_sessions where session_id = 's1'),
  now() + interval '60 minutes',
  'a second start with the same id does not change the row'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select throws_ok(
  $$select public.start_crew_session('s1', now() + interval '60 minutes',
      array['11111111-1111-1111-1111-111111111111']::uuid[], null, false)$$,
  '42501', 'not_allowed',
  'another user cannot use the session id of A'
);

-- ---------------------------------------------------------------------------
-- Session s2 with a visible task
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.start_crew_session('s2', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222']::uuid[], '  Write Q1 plan  ', false)$$,
  'A starts s2 with a visible task'
);

reset role;
select is(
  (select task_title from public.crew_sessions where session_id = 's2'),
  'Write Q1 plan',
  'a visible task_title is stored trimmed'
);

-- ---------------------------------------------------------------------------
-- crew_session_heartbeat
-- ---------------------------------------------------------------------------
update public.crew_sessions
set last_heartbeat_at = now() - interval '10 minutes'
where session_id = 's2';

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.crew_session_heartbeat('s2')$$,
  'A sends a heartbeat for s2'
);

reset role;
select is(
  (select last_heartbeat_at from public.crew_sessions where session_id = 's2'),
  now(),
  'the heartbeat sets last_heartbeat_at to now()'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select throws_ok(
  $$select public.crew_session_heartbeat('s2')$$,
  'P0002', 'session_not_found',
  'a crew member cannot send a heartbeat for the session of A'
);

-- ---------------------------------------------------------------------------
-- RLS on crew_sessions and crew_members
-- ---------------------------------------------------------------------------
select is(
  (select count(*) from public.crew_sessions),
  2::bigint,
  'the member B sees s1 and s2'
);
select is(
  (select count(*) from public.crew_members),
  2::bigint,
  'the member B sees the crew rows of s1 and s2'
);

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select is(
  (select count(*) from public.crew_sessions),
  0::bigint,
  'C sees no crew sessions'
);
select is(
  (select count(*) from public.crew_members),
  0::bigint,
  'C sees no crew rows'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select count(*) from public.crew_sessions),
  2::bigint,
  'the owner A sees s1 and s2'
);
select throws_ok(
  $$insert into public.crew_sessions (session_id, owner_id, planned_end_at)
    values ('s_direct', '11111111-1111-1111-1111-111111111111', now() + interval '1 hour')$$,
  '42501', null::text,
  'a client cannot insert into crew_sessions directly'
);

-- ---------------------------------------------------------------------------
-- end_early_exit_creates_alert (s2: 20.5 min left, 10 min in)
-- ---------------------------------------------------------------------------
reset role;
update public.crew_sessions
set planned_end_at = now() + interval '20 minutes 30 seconds',
    started_at = now() - interval '10 minutes'
where session_id = 's2';

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select a.kind from public.end_crew_session('s2', 'early_exit') a),
  'early_exit',
  'end_early_exit_creates_alert: the RPC returns an early_exit alert'
);

reset role;
select is(
  (select minutes_left from public.quit_alerts where session_id = 's2'),
  21,
  'end_early_exit_creates_alert: minutes_left is ceil(20.5) = 21'
);
select is(
  (select minutes_in from public.quit_alerts where session_id = 's2'),
  10,
  'end_early_exit_creates_alert: minutes_in is 10'
);
select is(
  (select task_title from public.quit_alerts where session_id = 's2'),
  'Write Q1 plan',
  'the alert copies the visible task_title'
);
select ok(
  exists (
    select 1
    from public.crew_sessions s
    join public.quit_alerts a on a.id = s.alert_id
    where s.session_id = 's2'
      and s.ended_at is not null
      and s.end_reason = 'early_exit'
      and a.session_id = 's2'
  ),
  'the session has ended_at, end_reason and alert_id'
);

-- ---------------------------------------------------------------------------
-- second_end_is_noop
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select ok(
  public.end_crew_session('s2', 'completed') is null,
  'second_end_is_noop: the second end returns null'
);

reset role;
select is(
  pg_temp.alert_count('s2'),
  1::bigint,
  'second_end_is_noop: the alert count stays 1'
);
select is(
  (select end_reason from public.crew_sessions where session_id = 's2'),
  'early_exit',
  'the second end does not change end_reason'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select throws_ok(
  $$select public.end_crew_session('s2', 'paused')$$,
  '22023', 'invalid_reason',
  'end rejects an unknown reason'
);

-- ---------------------------------------------------------------------------
-- RLS on quit_alerts
-- ---------------------------------------------------------------------------
select is(
  (select count(*) from public.quit_alerts),
  1::bigint,
  'the owner A sees the alert'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select is(
  (select count(*) from public.quit_alerts),
  1::bigint,
  'the member B sees the alert'
);

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select is(
  (select count(*) from public.quit_alerts),
  0::bigint,
  'C does not see the alert'
);

-- ---------------------------------------------------------------------------
-- end_completed_before_planned_end_is_early_exit (s3: 5 min left)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.start_crew_session('s3', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222']::uuid[], null, false)$$,
  'A starts s3'
);

reset role;
update public.crew_sessions
set planned_end_at = now() + interval '5 minutes',
    started_at = now() - interval '20 minutes'
where session_id = 's3';

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select a.kind from public.end_crew_session('s3', 'completed') a),
  'early_exit',
  'end_completed_before_planned_end_is_early_exit: kind is early_exit'
);

reset role;
select is(
  (select minutes_left from public.quit_alerts where session_id = 's3'),
  5,
  'end_completed_before_planned_end_is_early_exit: minutes_left is 5'
);
select is(
  (select end_reason from public.crew_sessions where session_id = 's3'),
  'early_exit',
  'an early completed end is stored as early_exit'
);

-- ---------------------------------------------------------------------------
-- end_completed_within_grace_no_alert (s4: 30 s left)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.start_crew_session('s4', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222']::uuid[], null, false)$$,
  'A starts s4'
);

reset role;
update public.crew_sessions
set planned_end_at = now() + interval '30 seconds'
where session_id = 's4';

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select ok(
  public.end_crew_session('s4', 'completed') is null,
  'end_completed_within_grace_no_alert: the RPC returns null'
);

reset role;
select is(
  pg_temp.alert_count('s4'),
  0::bigint,
  'end_completed_within_grace_no_alert: no alert row'
);
select is(
  (select end_reason from public.crew_sessions where session_id = 's4'),
  'completed',
  'a completed end within the grace is stored as completed'
);

-- ---------------------------------------------------------------------------
-- late_completed_within_grace_sends_no_alert (s5: end 20 min ago, no end report yet)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.start_crew_session('s5', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222']::uuid[], null, false)$$,
  'A starts s5'
);

reset role;
update public.crew_sessions
set started_at = now() - interval '80 minutes',
    planned_end_at = now() - interval '20 minutes',
    last_heartbeat_at = now() - interval '75 minutes'
where session_id = 's5';

-- Open sessions now: s1 (end in the future) and s5 (end 20 min ago, inside the 30 min grace).
select is(
  public.detect_went_dark(now()),
  0,
  'detect_went_dark ignores s1 (end in the future) and s5 (inside the 30 min grace)'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select ok(
  public.end_crew_session('s5', 'completed') is null,
  'late_completed_within_grace_sends_no_alert: the RPC returns null'
);

reset role;
select is(
  pg_temp.alert_count('s5'),
  0::bigint,
  'late_completed_within_grace_sends_no_alert: no alert row'
);

-- ---------------------------------------------------------------------------
-- 20261213000002: the job auto-completes a session with no report (no alert)
-- s1: started T-20 min, end T+60 min
-- ---------------------------------------------------------------------------
update public.crew_sessions
set started_at = now() - interval '20 minutes',
    last_heartbeat_at = now(),
    planned_end_at = now() + interval '60 minutes'
where session_id = 's1';

select is(
  public.detect_went_dark(now() + interval '89 minutes'),
  0,
  'the job does nothing 29 min after the planned end'
);
select is(
  public.detect_went_dark(now() + interval '91 minutes'),
  1,
  'auto_complete_30_min_after_planned_end: returns 1'
);
select is(
  pg_temp.alert_count('s1'),
  0::bigint,
  'auto_complete_30_min_after_planned_end: no went_dark alert (F1)'
);
select ok(
  exists (
    select 1 from public.crew_sessions
    where session_id = 's1'
      and end_reason = 'completed'
      and auto_completed
      and ended_at = planned_end_at
  ),
  'auto_complete_30_min_after_planned_end: completed at the planned end'
);
select is(
  (select end_verified from public.crew_sessions where session_id = 's1'),
  false,
  'auto_complete_30_min_after_planned_end: unverified (no streak day, 20261215000001)'
);

-- ---------------------------------------------------------------------------
-- auto_complete_once_only
-- ---------------------------------------------------------------------------
select is(
  public.detect_went_dark(now() + interval '92 minutes'),
  0,
  'auto_complete_once_only: a second run returns 0'
);

-- ---------------------------------------------------------------------------
-- late_completed_report_after_auto_complete: no alert, no change
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select ok(
  public.end_crew_session('s1', 'completed') is null,
  'late_completed_after_auto_complete: the RPC returns null'
);

reset role;
select is(
  pg_temp.alert_count('s1'),
  0::bigint,
  'late_completed_after_auto_complete: still no alert'
);
select is(
  (select end_verified from public.crew_sessions where session_id = 's1'),
  false,
  'late_completed_after_auto_complete: an end before the planned end does not verify it'
);

-- ---------------------------------------------------------------------------
-- late_early_exit_report_still_counts (s6: queued offline early exit)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.start_crew_session('s6', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222']::uuid[], null, false)$$,
  'A starts s6'
);

reset role;
update public.crew_sessions
set started_at = now() - interval '100 minutes',
    planned_end_at = now() - interval '40 minutes'
where session_id = 's6';

select is(
  public.detect_went_dark(now()),
  1,
  'late_early_exit: the job auto-completes s6'
);

-- The phone was offline. Its queued early exit (70 min before now) arrives late.
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select ok(
  (public.end_crew_session('s6', 'early_exit', now() - interval '70 minutes', now())).kind = 'early_exit',
  'late_early_exit_report_still_counts: the RPC returns an early_exit alert'
);

reset role;
select ok(
  exists (
    select 1 from public.crew_sessions
    where session_id = 's6'
      and end_reason = 'early_exit'
      and not auto_completed
      and alert_id is not null
  ),
  'late_early_exit_report_still_counts: the session is an early exit'
);

-- ---------------------------------------------------------------------------
-- old_sessions_end_without_streak (s7: planned end 2 days ago)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.start_crew_session('s7', now() + interval '60 minutes',
      array['22222222-2222-2222-2222-222222222222']::uuid[], null, false)$$,
  'A starts s7'
);

reset role;
update public.crew_sessions
set started_at = now() - interval '3 days',
    last_heartbeat_at = now() - interval '3 days',
    planned_end_at = now() - interval '2 days'
where session_id = 's7';

select is(
  public.detect_went_dark(now()),
  1,
  'old_sessions_end: an abandoned session ends'
);
select is(
  pg_temp.alert_count('s7'),
  0::bigint,
  'old_sessions_end: no alert'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select throws_ok(
  $$select public.detect_went_dark()$$,
  '42501', null::text,
  'a client cannot call detect_went_dark'
);

-- ---------------------------------------------------------------------------
-- only_members_react and bad_reaction_key_rejected (alert of s2)
-- ---------------------------------------------------------------------------
reset role;
select set_config('test.alert_s2', (select id::text from public.quit_alerts where session_id = 's2'), true);
select set_config('test.alert_s3', (select id::text from public.quit_alerts where session_id = 's3'), true);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select lives_ok(
  $$select public.react_to_alert(current_setting('test.alert_s2')::uuid, 'clown')$$,
  'the member B reacts with clown'
);
select is(
  (select r.reaction_key from public.react_to_alert(current_setting('test.alert_s2')::uuid, 'skull') r),
  'skull',
  'only_members_react: a second react by B returns the new key'
);

reset role;
select is(
  (select reaction_key from public.reactions
   where alert_id = current_setting('test.alert_s2')::uuid
     and reactor_id = '22222222-2222-2222-2222-222222222222'),
  'skull',
  'only_members_react: the second react replaces the key'
);
select is(
  (select count(*) from public.reactions where alert_id = current_setting('test.alert_s2')::uuid),
  1::bigint,
  'only_members_react: B has one reaction row'
);

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select throws_ok(
  $$select public.react_to_alert(current_setting('test.alert_s2')::uuid, 'clown')$$,
  '42501', 'not_allowed',
  'only_members_react: the non-member C cannot react'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select throws_ok(
  $$select public.react_to_alert(current_setting('test.alert_s2')::uuid, 'clown')$$,
  '42501', 'not_allowed',
  'the owner A cannot react to the own alert'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select throws_ok(
  $$select public.react_to_alert(current_setting('test.alert_s2')::uuid, 'poop')$$,
  '22023', 'invalid_reaction',
  'bad_reaction_key_rejected: poop throws'
);
select throws_ok(
  $$insert into public.reactions (alert_id, reactor_id, reaction_key)
    values (current_setting('test.alert_s2')::uuid, '22222222-2222-2222-2222-222222222222', 'yawn')$$,
  '42501', null::text,
  'a client cannot insert into reactions directly'
);

-- ---------------------------------------------------------------------------
-- RLS on reactions
-- ---------------------------------------------------------------------------
select is(
  (select count(*) from public.reactions),
  1::bigint,
  'the reactor B sees the own reaction'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select count(*) from public.reactions),
  1::bigint,
  'the alert owner A sees the reaction'
);

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select is(
  (select count(*) from public.reactions),
  0::bigint,
  'C sees no reactions'
);

-- ---------------------------------------------------------------------------
-- A block stops reactions and hides the session (A blocks B; alert of s3)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select is(
  (select count(*) from public.quit_alerts where session_id = 's3'),
  1::bigint,
  'before the block, the member B sees the alert of s3'
);

reset role;
insert into public.blocks (blocker_id, blocked_id)
values ('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222');

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select throws_ok(
  $$select public.react_to_alert(current_setting('test.alert_s3')::uuid, 'clown')$$,
  '42501', 'not_allowed',
  'a member cannot react when a block exists between the member and the owner'
);
select is(
  (select count(*) from public.crew_sessions where session_id = 's3'),
  0::bigint,
  'blocked_member_cannot_read: B sees no row of s3 after A blocks B'
);
select is(
  (select count(*) from public.crew_members where session_id = 's3'),
  0::bigint,
  'blocked_member_cannot_read: B sees no crew row of s3'
);
select is(
  (select count(*) from public.quit_alerts where session_id = 's3'),
  0::bigint,
  'blocked_member_cannot_read: B sees no alert of s3'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select count(*) from public.quit_alerts where session_id = 's3'),
  1::bigint,
  'the owner A still sees the alert of s3 after the block'
);

-- The anon role cannot read alerts.
reset role;
set local role anon;
select throws_ok(
  $$select count(*) from public.quit_alerts$$,
  '42501', null::text,
  'anon cannot read quit_alerts'
);
reset role;

select * from finish();

rollback;
