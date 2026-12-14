-- pgTAP tests for crew consent (20261215000003_crew_consent.sql).
--
-- R21 the crew RSVP, R22 the referee answer, R23 stale pledges,
-- R24 per-friend settings, R25 level 3 opt-in. See docs/CREW_V2_SPEC.md.
--
-- The file runs in one transaction and rolls back at the end. now() is the
-- start time of the transaction. Pushes are checked in the pg_net queue
-- (stub) and with social_push_recipients.

begin;

create extension if not exists pgtap with schema extensions;

select plan(67);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function pg_temp.create_user(p_id uuid, p_username text)
returns void
language sql
as $$
  insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
    p_username || '@example.com', '{}'::jsonb, '{}'::jsonb, now(), now());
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

-- The number of social_push requests of one type (and one id) in the queue.
create function pg_temp.push_count(p_type text, p_id text default null)
returns int
language sql
as $$
  select count(*)::int
  from net.http_request_queue q
  where q.url like '%/functions/v1/social_push'
    and convert_from(q.body, 'UTF8')::jsonb ->> 'type' = p_type
    and (p_id is null or convert_from(q.body, 'UTF8')::jsonb ->> 'id' = p_id);
$$;

-- "username:role,..." of the recipients of a push (as postgres).
create function pg_temp.rcpt(p_type text, p_ref text)
returns text
language sql
as $$
  select coalesce(string_agg(p.username::text || ':' || r.role, ',' order by p.username::text), '')
  from public.social_push_recipients(p_type, p_ref) r
  join public.profiles p on p.user_id = r.recipient_id;
$$;

-- The status of a crew member (as postgres).
create function pg_temp.status(p_session text, p_member uuid)
returns text
language sql
as $$
  select status from public.crew_members where session_id = p_session and member_id = p_member;
$$;

create function pg_temp.stake(p_session text)
returns text
language sql
as $$
  select stake_status from public.crew_sessions where session_id = p_session;
$$;

-- A starts a session (50 minutes). Leaves the role reset.
create function pg_temp.start(p_id text, p_members uuid[], p_referee uuid default null)
returns void
language plpgsql
as $$
begin
  perform pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
  perform public.start_crew_session(
    p_id, now() + interval '50 minutes', p_members, 'Deep work', false, null,
    case when p_referee is not null then 1000 end,
    case when p_referee is not null then 'Red Cross' end,
    p_referee
  );
  reset role;
end;
$$;

-- A ends a session early (as A). Leaves the role reset.
create function pg_temp.quit(p_id text)
returns void
language plpgsql
as $$
begin
  perform pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
  perform public.end_crew_session(p_id, 'early_exit', now(), now());
  reset role;
end;
$$;

-- Answers an invite as p_user. Returns the json of answer_crew_invite.
create function pg_temp.answer(p_user uuid, p_id text, p_in boolean, p_referee boolean default null)
returns json
language plpgsql
as $$
declare
  v json;
begin
  perform pg_temp.login_as(p_user);
  v := public.answer_crew_invite(p_id, p_in, p_referee);
  reset role;
  return v;
end;
$$;

select vault.create_secret('http://localhost:54321', 'SUPABASE_URL')
where not exists (select 1 from vault.decrypted_secrets where name = 'SUPABASE_URL');
select vault.create_secret('test-service-role-key', 'SUPABASE_SERVICE_ROLE_KEY')
where not exists (select 1 from vault.decrypted_secrets where name = 'SUPABASE_SERVICE_ROLE_KEY');

-- Users:
--   A = owner of all sessions
--   B, C, D = friends of A (crew)
--   E = friend of A, opted in to "tell me when friends struggle"
--   F = friend of A, default settings
--   G = not a friend of A
select pg_temp.create_user('aaaaaaaa-0000-0000-0000-000000000000', 'alice');
select pg_temp.create_user('bbbbbbbb-0000-0000-0000-000000000000', 'bob');
select pg_temp.create_user('cccccccc-0000-0000-0000-000000000000', 'cara');
select pg_temp.create_user('dddddddd-0000-0000-0000-000000000000', 'dan');
select pg_temp.create_user('eeeeeeee-0000-0000-0000-000000000000', 'eve');
select pg_temp.create_user('ffffffff-0000-0000-0000-000000000000', 'fay');
select pg_temp.create_user('99999999-0000-0000-0000-000000000000', 'gus');

insert into public.friendships (requester_id, addressee_id, status)
select 'aaaaaaaa-0000-0000-0000-000000000000', u::uuid, 'accepted'
from unnest(array[
  'bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000',
  'dddddddd-0000-0000-0000-000000000000', 'eeeeeeee-0000-0000-0000-000000000000',
  'ffffffff-0000-0000-0000-000000000000'
]) as u;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------

select ok(
  not has_table_privilege('authenticated', 'public.friend_settings', 'select')
  and not has_table_privilege('authenticated', 'public.social_settings', 'select'),
  'clients cannot read friend_settings or social_settings'
);
select ok(
  not has_function_privilege('authenticated', 'public.social_push_recipients(text, text)', 'execute')
  and has_function_privilege('service_role', 'public.social_push_recipients(text, text)', 'execute'),
  'only the service role runs social_push_recipients'
);
select ok(
  has_function_privilege('authenticated', 'public.answer_crew_invite(text, boolean, boolean)', 'execute')
  and has_function_privilege('authenticated', 'public.leave_crew(text)', 'execute')
  and not has_function_privilege('anon', 'public.leave_crew(text)', 'execute'),
  'answer_crew_invite and leave_crew are for signed-in users'
);

-- ---------------------------------------------------------------------------
-- R21, R22: invites and the referee
-- ---------------------------------------------------------------------------

select pg_temp.start('s1', array[
  'bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000',
  'dddddddd-0000-0000-0000-000000000000'
]::uuid[], 'bbbbbbbb-0000-0000-0000-000000000000');

select is(
  (select string_agg(status, ',' order by member_id) from public.crew_members where session_id = 's1'),
  'invited,invited,invited',
  'each friend starts as invited'
);
select results_eq(
  $$select stake_status, stake_answer_by - started_at from public.crew_sessions where session_id = 's1'$$,
  $$values ('pending'::text, interval '10 minutes')$$,
  'the stake waits 10 minutes for the referee'
);
select is(pg_temp.push_count('crew_started', 's1'), 1, 'the start queues one crew_started push (the invite)');
select is(pg_temp.rcpt('crew_started', 's1'), 'bob:referee,cara:crew,dan:crew',
  'the invite goes to each invited friend; the referee has its own role');

select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select results_eq(
  $$select session_id, username, status, is_referee, stake_cents, stake_charity, stake_status
    from public.my_crew_invites()$$,
  $$values ('s1'::text, 'alice'::text, 'invited'::text, true, 1000, 'Red Cross'::text, 'pending'::text)$$,
  'B sees the invite with the stake to referee'
);
select is((public.social_badge_counts() ->> 'crew_invites')::int, 1, 'the badge counts the invite');
reset role;

select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select results_eq(
  $$select is_referee, stake_cents, stake_status from public.my_crew_invites()$$,
  $$values (false, null::int, null::text)$$,
  'C sees the invite without the stake details'
);
select is((select count(*)::int from public.crew_activity()), 0, 'an invite is not crew activity yet');
select throws_ok(
  $$select public.answer_crew_invite('s1', true, true)$$,
  '22023', 'not_referee',
  'C cannot accept the referee role'
);
reset role;

select is(pg_temp.answer('cccccccc-0000-0000-0000-000000000000', 's1', true) ->> 'status', 'in', 'C says I am in');
select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select is((select count(*)::int from public.crew_activity()), 1, 'after I am in, C sees the session as activity');
select is((select count(*)::int from public.my_crew_invites()), 0, 'and the invite is gone');
reset role;

select is(pg_temp.answer('dddddddd-0000-0000-0000-000000000000', 's1', false) ->> 'status', 'declined', 'D says not tonight');

select pg_temp.login_as('99999999-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.answer_crew_invite('s1', true)$$,
  '42501', 'not_allowed',
  'G (not on the crew) cannot answer'
);
reset role;

select is(
  pg_temp.answer('bbbbbbbb-0000-0000-0000-000000000000', 's1', true, true) ->> 'stake_status',
  'live',
  'B is in and accepts the referee role: the stake is live'
);
select is(pg_temp.push_count('stake_off', 's1'), 0, 'a live stake sends no stake_off push');

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select results_eq(
  $$select x ->> 'username', x ->> 'status', (x ->> 'is_referee')::boolean
    from json_array_elements(public.crew_rsvps('s1') -> 'members') as x$$,
  $$values ('bob'::text, 'in'::text, true), ('cara', 'in', false), ('dan', 'declined', false)$$,
  'the owner sees each answer'
);
select is(public.crew_rsvps('s1') ->> 'stake_status', 'live', 'the owner sees the live stake');
select (public.request_exit('s1', 'talk_down')).id is not null;
reset role;

create temp table t_req as
  select id from public.exit_requests where session_id = 's1' and status = 'pending';
grant select on t_req to authenticated;

select is(pg_temp.rcpt('exit_request', (select id::text from t_req)), 'bob:crew,cara:crew',
  'the exit request goes to the in members only');

select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.respond_exit_request((select id from t_req), 'stay')$$,
  '42501', 'not_allowed',
  'a declined member cannot answer the exit request'
);
reset role;

select pg_temp.quit('s1');

select is(
  (select count(*)::int from public.stake_pledges where session_id = 's1' and status = 'owed'),
  1,
  'an early exit with a live stake makes a pledge'
);
select is(
  pg_temp.rcpt('quit_alert', (select alert_id::text from public.crew_sessions where session_id = 's1')),
  'bob:crew,cara:crew',
  'the quit alert goes to the in members only'
);
select is(
  (select string_agg(least(user_low, user_high)::text || '/' || current, ',')
   from public.crew_streaks where user_high = 'dddddddd-0000-0000-0000-000000000000'),
  null,
  'the declined member D gets no streak break'
);
select is(
  (select count(*)::int from public.crew_streaks
   where user_low = 'aaaaaaaa-0000-0000-0000-000000000000'
     and user_high in ('bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000')
     and broken_by = 'aaaaaaaa-0000-0000-0000-000000000000'),
  2,
  'the in members B and C get the streak break'
);

create temp table t_alert1 as select alert_id from public.crew_sessions where session_id = 's1';
grant select on t_alert1 to authenticated;

select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select is(
  (select count(*)::int from public.quit_alerts where id = (select alert_id from t_alert1)),
  0,
  'D (declined) cannot read the quit alert'
);
select throws_ok(
  $$select public.react_to_alert((select alert_id from t_alert1), 'clown')$$,
  '42501', 'not_allowed',
  'D (declined) cannot react'
);
reset role;
select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select is(
  (select count(*)::int from public.quit_alerts where id = (select alert_id from t_alert1)),
  1,
  'C (in) reads the quit alert'
);
reset role;

-- ---------------------------------------------------------------------------
-- R22: the referee says no, does not answer, or leaves
-- ---------------------------------------------------------------------------

select pg_temp.start('s2', array['cccccccc-0000-0000-0000-000000000000']::uuid[],
  'cccccccc-0000-0000-0000-000000000000');
select results_eq(
  $$select x ->> 'status', x ->> 'stake_status'
    from pg_temp.answer('cccccccc-0000-0000-0000-000000000000', 's2', true, false) as x$$,
  $$values ('in'::text, 'declined'::text)$$,
  'C is in but says no to the referee role: the stake is off'
);
select is(pg_temp.push_count('stake_off', 's2'), 1, 'the owner gets one stake_off push');
select is(pg_temp.rcpt('stake_off', 's2'), 'alice:owner', 'stake_off goes to the owner');
select pg_temp.quit('s2');
select is(
  (select count(*)::int from public.stake_pledges where session_id = 's2'),
  0,
  'an early exit with a declined stake makes no pledge'
);

select pg_temp.start('s3', array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
  'bbbbbbbb-0000-0000-0000-000000000000');
select is(public.expire_stake_invites(now() + interval '9 minutes'), 0, 'the stake still waits after 9 minutes');
select is(public.expire_stake_invites(now() + interval '10 minutes'), 1, 'no answer in 10 minutes: the job turns the stake off');
select is(pg_temp.stake('s3'), 'expired', 'the stake is expired');
select is(pg_temp.push_count('stake_off', 's3'), 1, 'the owner gets one stake_off push');
select results_eq(
  $$select x ->> 'status', x ->> 'stake_status'
    from pg_temp.answer('bbbbbbbb-0000-0000-0000-000000000000', 's3', true, true) as x$$,
  $$values ('in'::text, 'expired'::text)$$,
  'a late yes to the referee role joins the crew but does not turn the stake on'
);

select pg_temp.start('s4', array[
  'bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000'
]::uuid[], 'bbbbbbbb-0000-0000-0000-000000000000');
select pg_temp.answer('bbbbbbbb-0000-0000-0000-000000000000', 's4', true, true);
select pg_temp.answer('cccccccc-0000-0000-0000-000000000000', 's4', true);
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select lives_ok($$select public.leave_crew('s4')$$, 'the referee B leaves the ongoing session');
select lives_ok($$select public.leave_crew('s4')$$, 'leaving twice is fine');
reset role;
select results_eq(
  $$select pg_temp.status('s4', 'bbbbbbbb-0000-0000-0000-000000000000'), pg_temp.stake('s4'),
      (select left_at is not null from public.crew_members
       where session_id = 's4' and member_id = 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  $$values ('declined'::text, 'declined'::text, true)$$,
  'B is out, left_at is set and the stake is off'
);
select is(pg_temp.push_count('stake_off', 's4'), 1, 'the owner learns that the stake is off');
select pg_temp.login_as('99999999-0000-0000-0000-000000000000');
select throws_ok($$select public.leave_crew('s4')$$, '42501', 'not_allowed', 'G cannot leave a crew it is not on');
reset role;

-- ---------------------------------------------------------------------------
-- R21: streak days only for in members
-- ---------------------------------------------------------------------------

-- s5: B is in, D never answers. The session completes on time.
select pg_temp.start('s5', array[
  'bbbbbbbb-0000-0000-0000-000000000000', 'dddddddd-0000-0000-0000-000000000000'
]::uuid[]);
select pg_temp.answer('bbbbbbbb-0000-0000-0000-000000000000', 's5', true);
update public.crew_sessions
set started_at = now() - interval '60 minutes',
    planned_end_at = now() - interval '30 seconds'
where session_id = 's5';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select public.end_crew_session('s5', 'completed', now(), now());
reset role;
select is(
  (select current from public.crew_streaks
   where user_low = 'aaaaaaaa-0000-0000-0000-000000000000'
     and user_high = 'bbbbbbbb-0000-0000-0000-000000000000'),
  1,
  'B (in) gets the streak day'
);
select is(
  (select count(*)::int from public.crew_streaks
   where user_high = 'dddddddd-0000-0000-0000-000000000000'),
  0,
  'D (never answered) gets no streak day'
);
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select throws_ok($$select public.answer_crew_invite('s5', false)$$, '22023', 'session_ended',
  'an ended session takes no answer');
reset role;

-- ---------------------------------------------------------------------------
-- R24: per-friend settings
-- ---------------------------------------------------------------------------

select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.set_friend_settings('aaaaaaaa-0000-0000-0000-000000000000', false, false, true)$$,
  'B says: never make me referee for A'
);
select results_eq(
  $$select friend_id, muted, quit_only, never_referee from public.my_friend_settings()$$,
  $$values ('aaaaaaaa-0000-0000-0000-000000000000'::uuid, false, false, true)$$,
  'B reads the own setting'
);
select throws_ok(
  $$select public.set_friend_settings('99999999-0000-0000-0000-000000000000', true, false, false)$$,
  '42501', 'not_allowed',
  'settings need an accepted friend'
);
reset role;

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select results_eq(
  $$select * from public.referee_opt_outs()$$,
  $$values ('bbbbbbbb-0000-0000-0000-000000000000'::uuid)$$,
  'A sees that B does not referee'
);
select throws_ok(
  $$select public.start_crew_session('s6', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false, null,
      1000, 'Red Cross', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  '42501', 'referee_not_allowed',
  'A cannot make B the referee'
);
reset role;

select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select public.set_friend_settings('aaaaaaaa-0000-0000-0000-000000000000', true, false, false);
reset role;
select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select public.set_friend_settings('aaaaaaaa-0000-0000-0000-000000000000', false, true, false);
reset role;

-- s7: B (never referee only), C (muted A), D (quit only).
select pg_temp.start('s7', array[
  'bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000',
  'dddddddd-0000-0000-0000-000000000000'
]::uuid[]);
select is(pg_temp.rcpt('crew_started', 's7'), 'bob:crew',
  'the invite skips C (muted) and D (only quits)');

select pg_temp.answer('bbbbbbbb-0000-0000-0000-000000000000', 's7', true);
select pg_temp.answer('cccccccc-0000-0000-0000-000000000000', 's7', true);
select pg_temp.answer('dddddddd-0000-0000-0000-000000000000', 's7', true);
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select (public.request_exit('s7', 'talk_down')).id is not null;
reset role;
select is(
  pg_temp.rcpt('exit_request', (select id::text from public.exit_requests where session_id = 's7')),
  'bob:crew,dan:crew',
  'the exit request skips C (muted) and reaches D (only quits)'
);

select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select public.set_friend_settings('aaaaaaaa-0000-0000-0000-000000000000', false, false, false);
select is((select count(*)::int from public.my_friend_settings()), 0, 'all settings off deletes the row');
reset role;

-- ---------------------------------------------------------------------------
-- R25: level 3 reaches only friends who opted in
-- ---------------------------------------------------------------------------

select pg_temp.login_as('ffffffff-0000-0000-0000-000000000000');
select is(public.my_social_settings() ->> 'notify_friend_struggles', 'false', 'the opt-in is off by default');
reset role;
select pg_temp.login_as('eeeeeeee-0000-0000-0000-000000000000');
select public.set_notify_friend_struggles(true);
select is(public.my_social_settings() ->> 'notify_friend_struggles', 'true', 'E turns it on');
reset role;

-- s1 and s2 were early exits. s7 is the third in 7 days: level 3.
select pg_temp.quit('s7');
create temp table t_alert7 as select alert_id from public.crew_sessions where session_id = 's7';
grant select on t_alert7 to authenticated;
select is(
  (select escalation_level from public.quit_alerts where id = (select alert_id from t_alert7)),
  3,
  'the third quit of the week is level 3'
);
select is(
  pg_temp.rcpt('quit_alert', (select alert_id::text from t_alert7)),
  'bob:crew,dan:crew,eve:friend',
  'level 3 reaches the in crew (not muted C) and only the opted-in friend E'
);

select pg_temp.login_as('eeeeeeee-0000-0000-0000-000000000000');
select is(
  (select count(*)::int from public.quit_alerts where id = (select alert_id from t_alert7)),
  1,
  'E (opted in) reads the level 3 alert'
);
reset role;
select pg_temp.login_as('ffffffff-0000-0000-0000-000000000000');
select is(
  (select count(*)::int from public.quit_alerts where id = (select alert_id from t_alert7)),
  0,
  'F (not opted in) cannot read it'
);
select throws_ok(
  $$select public.react_to_alert((select alert_id from t_alert7), 'clown')$$,
  '42501', 'not_allowed',
  'F (not opted in) cannot react'
);
select is((public.social_badge_counts() ->> 'unseen_alerts')::int, 0, 'F has no unseen alert');
reset role;

-- ---------------------------------------------------------------------------
-- R23: pledges nobody acts on close after 14 days
-- ---------------------------------------------------------------------------

-- A pledge for a session whose stake is not live is skipped.
insert into public.stake_pledges (session_id, owner_id, referee_id, amount_cents, charity)
values ('s3', 'aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000', 1000, 'Red Cross');
select is((select count(*)::int from public.stake_pledges where session_id = 's3'), 0,
  'no pledge for a stake that is not live');

-- s4 had a live stake: a pledge that A claimed paid.
update public.crew_sessions set stake_status = 'live' where session_id = 's4';
insert into public.stake_pledges (session_id, owner_id, referee_id, amount_cents, charity, status, updated_at)
values ('s4', 'aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000',
  1000, 'Red Cross', 'paid_claimed', now() - interval '15 days');

select is(public.close_stale_pledges(now()), 1, 'a fresh owed pledge stays; the old paid_claimed one closes');
update public.stake_pledges set updated_at = now() - interval '14 days' where session_id = 's1';
select is(public.close_stale_pledges(now()), 1, 'an owed pledge with no action for 14 days closes');
select results_eq(
  $$select session_id, status, auto_closed from public.stake_pledges order by session_id$$,
  $$values ('s1'::text, 'forgiven'::text, true), ('s4', 'confirmed', true)$$,
  'owed -> forgiven, paid_claimed -> confirmed, both marked auto_closed'
);

select * from finish();
rollback;
