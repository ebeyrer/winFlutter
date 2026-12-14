-- pgTAP tests for 20261213000001_crew_v2.sql (docs/CREW_V2_SPEC.md).
--
-- Run with: supabase test db
-- Or, with no Docker: tools/db_harness/run.sh supabase/tests/crew_v2_test.sql
--
-- The file runs in one transaction and rolls back at the end.
-- Time: now() is the start time of the transaction and does not change.
-- The tests move time with updates as postgres. In this file, T = now().
--
-- Pushes: the test makes the two Vault secrets. Then each push trigger
-- queues one pg_net request. pg_net sends nothing before the commit, and the
-- file rolls back. Thus no request leaves the database.

begin;

create extension if not exists pgtap with schema extensions;

select plan(145);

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

-- The number of social_push requests of one type (and one id) in the pg_net queue.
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

-- The pending request of a session, else the newest one. Security definer:
-- a client cannot read exit_requests. Only this test file uses it.
create function pg_temp.request_id(p_session_id text)
returns uuid
language sql
security definer
as $$
  select r.id
  from public.exit_requests r
  where r.session_id = p_session_id
  order by (r.status = 'pending') desc, r.created_at desc, r.expires_at desc
  limit 1;
$$;

grant execute on function pg_temp.request_id(text) to authenticated;

-- Moves the start of a session 20 minutes back. A streak day needs 15
-- minutes of planned focus (crew_integrity).
create function pg_temp.age_session(p_session_id text)
returns void
language sql
as $$
  update public.crew_sessions
  set started_at = started_at - interval '20 minutes'
  where session_id = p_session_id;
$$;

-- The Vault secrets, so that the triggers queue the requests.
select vault.create_secret('http://localhost:54321', 'SUPABASE_URL')
where not exists (select 1 from vault.decrypted_secrets where name = 'SUPABASE_URL');
select vault.create_secret('test-service-role-key', 'SUPABASE_SERVICE_ROLE_KEY')
where not exists (select 1 from vault.decrypted_secrets where name = 'SUPABASE_SERVICE_ROLE_KEY');

-- Users:
--   A = a... owner of all sessions
--   B = b... accepted friend of A, crew, referee
--   C = c... accepted friend of A, crew
--   D = d... not a friend of A
--   E = e... accepted friend of A, never crew (level 3 alerts)
--   F = f... accepts a friend request of A
--   G = 9... sends a friend request to B
select pg_temp.create_user('aaaaaaaa-0000-0000-0000-000000000000', 'a@example.com', 'alice');
select pg_temp.create_user('bbbbbbbb-0000-0000-0000-000000000000', 'b@example.com', 'bob');
select pg_temp.create_user('cccccccc-0000-0000-0000-000000000000', 'c@example.com', 'carl');
select pg_temp.create_user('dddddddd-0000-0000-0000-000000000000', 'd@example.com', 'dana');
select pg_temp.create_user('eeeeeeee-0000-0000-0000-000000000000', 'e@example.com', 'erin');
select pg_temp.create_user('ffffffff-0000-0000-0000-000000000000', 'f@example.com', 'fred');
select pg_temp.create_user('99999999-0000-0000-0000-000000000000', 'g@example.com', 'gina');

insert into public.friendships (requester_id, addressee_id, status)
values
  ('aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000', 'accepted'),
  ('aaaaaaaa-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000', 'accepted'),
  ('eeeeeeee-0000-0000-0000-000000000000', 'aaaaaaaa-0000-0000-0000-000000000000', 'accepted');

-- ---------------------------------------------------------------------------
-- Schema and privileges
-- ---------------------------------------------------------------------------

select ok(
  (select bool_and(c.relrowsecurity)
   from pg_class c
   where c.oid in (
     'public.exit_requests'::regclass, 'public.exit_request_responses'::regclass,
     'public.crew_streaks'::regclass, 'public.stake_pledges'::regclass,
     'public.push_outbox'::regclass, 'public.friend_accept_events'::regclass,
     'public.social_seen'::regclass
   )),
  'RLS is on for each new table'
);

select ok(
  not has_table_privilege('authenticated', 'public.exit_requests', 'select')
  and not has_table_privilege('authenticated', 'public.exit_request_responses', 'insert')
  and not has_table_privilege('authenticated', 'public.crew_streaks', 'update')
  and not has_table_privilege('authenticated', 'public.stake_pledges', 'select')
  and not has_table_privilege('authenticated', 'public.push_outbox', 'insert')
  and not has_table_privilege('authenticated', 'public.friend_accept_events', 'select')
  and not has_table_privilege('authenticated', 'public.social_seen', 'insert')
  and not has_table_privilege('anon', 'public.exit_requests', 'select'),
  'clients have no privilege on the new tables'
);

select ok(
  not has_function_privilege('anon', 'public.request_exit(text, text, text)', 'execute')
  and has_function_privilege('authenticated', 'public.request_exit(text, text, text)', 'execute')
  and not has_function_privilege('authenticated', 'public.flush_push_outbox(timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'public.expire_clown_photos(timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'public.resume_paused_crew_sessions(timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'public.expire_exit_requests(timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'public.notify_social_push(text, text)', 'execute')
  and not has_function_privilege('authenticated', 'public.apply_crew_streaks(text, uuid, timestamptz, boolean)', 'execute'),
  'the jobs and helpers have no client privilege'
);

select is(
  (select count(*)::int from cron.job
   where jobname in ('flush_push_outbox', 'expire_clown_photos',
                     'resume_paused_crew_sessions', 'expire_exit_requests')),
  4,
  'the four cron jobs exist'
);

select is(
  (select schedule from cron.job where jobname = 'expire_clown_photos'),
  '*/15 * * * *',
  'expire_clown_photos runs each 15 minutes'
);

select lives_ok(
  $$insert into public.user_devices (user_id, platform, push_token, apns_environment)
    values ('aaaaaaaa-0000-0000-0000-000000000000', 'ios', 'tok-a', 'production')$$,
  'user_devices accepts apns_environment production'
);

select throws_ok(
  $$insert into public.user_devices (user_id, platform, push_token, apns_environment)
    values ('aaaaaaaa-0000-0000-0000-000000000000', 'ios', 'tok-b', 'sandbox')$$,
  '23514', null,
  'user_devices rejects an unknown apns_environment'
);

-- ---------------------------------------------------------------------------
-- R5: friend_accepted
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.send_friend_request('ffffffff-0000-0000-0000-000000000000')$$,
  'A sends a friend request to F'
);
select pg_temp.login_as('ffffffff-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.respond_friend_request(
      (select id from public.friendships where addressee_id = 'ffffffff-0000-0000-0000-000000000000'),
      true)$$,
  'F accepts'
);
reset role;

select is(
  (select count(*)::int from public.friend_accept_events
   where requester_id = 'aaaaaaaa-0000-0000-0000-000000000000'
     and addressee_id = 'ffffffff-0000-0000-0000-000000000000'),
  1,
  'the accept makes one friend_accept_events row'
);
select is(pg_temp.push_count('friend_accepted'), 1, 'the accept queues one friend_accepted push');
select is(pg_temp.push_count('friend_request'), 1, 'the request queued one friend_request push');

-- ---------------------------------------------------------------------------
-- R11: start_crew_session with a stake, R5: crew_started
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');

select throws_ok(
  $$select public.start_crew_session('s1', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000']::uuid[],
      'Deep work', false, null, 1000, null, null)$$,
  '22023', 'invalid_stake',
  'a stake needs the amount, the charity and the referee'
);
select throws_ok(
  $$select public.start_crew_session('s1', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
      'Deep work', false, null, 50, 'Red Cross', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  '22023', 'invalid_stake',
  'a stake under 100 cents is rejected'
);
select throws_ok(
  $$select public.start_crew_session('s1', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
      'Deep work', false, null, 20000, 'Red Cross', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  '22023', 'invalid_stake',
  'a stake over 10000 cents is rejected'
);
select throws_ok(
  $$select public.start_crew_session('s1', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
      'Deep work', false, null, 1000, '   ', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  '22023', 'invalid_stake',
  'an empty charity is rejected'
);
select throws_ok(
  $$select public.start_crew_session('s1', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[],
      'Deep work', false, null, 1000, 'Red Cross', 'cccccccc-0000-0000-0000-000000000000')$$,
  '22023', 'invalid_referee',
  'the referee must be in the crew'
);
select lives_ok(
  $$select public.start_crew_session('s1', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000']::uuid[],
      'Deep work', false, null, 1000, ' Red Cross ', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'A starts s1 with a 10 dollar stake and B as referee'
);
reset role;
-- The referee accepts (R22). crew_consent_test.sql tests the answer itself.
update public.crew_sessions set stake_status = 'live' where session_id = 's1';

select results_eq(
  $$select stake_cents, stake_charity, stake_referee_id, pause_count, paused_seconds
    from public.crew_sessions where session_id = 's1'$$,
  $$values (1000, 'Red Cross'::text, 'bbbbbbbb-0000-0000-0000-000000000000'::uuid, 0, 0)$$,
  'the session keeps the stake (charity trimmed)'
);
select is(pg_temp.push_count('crew_started', 's1'), 1, 'the start queues one crew_started push');

-- The old 6-argument call still works (no stake).
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('s_old', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, true, now())$$,
  'a call with the old arguments still works'
);
reset role;
select is(
  (select stake_cents from public.crew_sessions where session_id = 's_old'),
  null::int,
  'a session with no stake has stake_cents null'
);

-- crew_activity
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select results_eq(
  $$select session_id, username, task_title, paused from public.crew_activity() where session_id = 's1'$$,
  $$values ('s1'::text, 'alice'::text, 'Deep work'::text, false)$$,
  'crew_activity shows s1 to crew member B'
);
select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select is((select count(*)::int from public.crew_activity()), 0, 'crew_activity shows nothing to D');

-- ---------------------------------------------------------------------------
-- R8: talk-down request
-- ---------------------------------------------------------------------------

select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.request_exit('s1', 'talk_down')$$,
  'P0002', 'session_not_found',
  'only the owner can ask to exit'
);

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.request_exit('s1', 'quit')$$,
  '22023', 'invalid_kind',
  'request_exit rejects an unknown kind'
);
select lives_ok(
  $$select public.request_exit('s1', 'talk_down', 'ignored')$$,
  'A asks the crew of s1 (talk_down)'
);
reset role;

select results_eq(
  $$select kind, status, reason, expires_at - created_at from public.exit_requests where session_id = 's1'$$,
  $$values ('talk_down'::text, 'pending'::text, null::text, interval '60 seconds')$$,
  'a talk_down request is pending for 60 s and keeps no reason'
);
select is(
  pg_temp.push_count('exit_request', (select id::text from public.exit_requests where session_id = 's1')),
  1,
  'the request queues one exit_request push'
);

select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select is(
  (public.social_badge_counts() ->> 'open_exit_requests')::int,
  1,
  'C has one open exit request'
);

select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select is(
  (select status from public.respond_exit_request(
     pg_temp.request_id('s1'), 'stay')),
  'pending',
  'B answers stay. The request stays pending.'
);
select is(
  (public.social_badge_counts() ->> 'open_exit_requests')::int,
  0,
  'B has answered: no open exit request for B'
);
select throws_ok(
  $$select public.respond_exit_request(
      pg_temp.request_id('s1'), 'maybe')$$,
  '22023', 'invalid_response',
  'respond_exit_request rejects an unknown answer'
);
reset role;
select is(
  pg_temp.push_count('exit_response'),
  1,
  'the answer queues one exit_response push'
);

select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.respond_exit_request(
      pg_temp.request_id('s1'), 'release')$$,
  '42501', 'not_allowed',
  'D is not crew and cannot answer'
);
select throws_ok(
  $$select public.exit_request_status(pg_temp.request_id('s1'))$$,
  '42501', 'not_allowed',
  'D cannot read the request'
);

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  (select json_array_length(public.exit_request_status(
     pg_temp.request_id('s1')) -> 'responses')),
  1,
  'the owner sees one answer'
);
select is(
  (select public.exit_request_status(
     pg_temp.request_id('s1')) -> 'responses' -> 0 ->> 'username'),
  'bob',
  'the answer has the username of B'
);

-- The window ends.
reset role;
update public.exit_requests set expires_at = now() - interval '1 second' where session_id = 's1';

select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.respond_exit_request(
      pg_temp.request_id('s1'), 'release')$$,
  '22023', 'request_closed',
  'an answer after the window is rejected'
);
select is(
  (public.exit_request_status(pg_temp.request_id('s1')) ->> 'status'),
  'expired',
  'exit_request_status marks the request expired'
);
reset role;

-- A new request of the same kind needs 2 minutes (crew_integrity cooldown).
-- A retry while the request is pending returns the same request.
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.request_exit('s1', 'talk_down')$$,
  'PT429', 'rate_limited',
  'a second talk_down within 2 minutes is rate limited'
);
reset role;
update public.exit_requests set created_at = now() - interval '3 minutes' where session_id = 's1';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.request_exit('s1', 'talk_down')$$, 'A asks again');
select is(
  (select id from public.request_exit('s1', 'talk_down')),
  pg_temp.request_id('s1'),
  'a retry while pending returns the pending request'
);
reset role;
select results_eq(
  $$select status, count(*)::int from public.exit_requests where session_id = 's1' group by status order by status$$,
  $$values ('expired'::text, 1), ('pending'::text, 1)$$,
  'one pending request for each session: the retry makes no new row'
);

select is(public.expire_exit_requests(now() + interval '2 minutes'), 1, 'the job expires the pending request');

reset role;
update public.exit_requests set created_at = now() - interval '3 minutes' where session_id = 's1';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.request_exit('s1', 'talk_down')$$, 'A asks a fourth time');
reset role;

-- withdraw: owner only
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.withdraw_exit_request(pg_temp.request_id('s1'))$$,
  '42501', 'not_allowed',
  'only the owner can withdraw'
);
reset role;

-- ---------------------------------------------------------------------------
-- R16: pause and resume
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is((select pause_count from public.pause_crew_session('s1')), 1, 'the first pause');
select is((select pause_count from public.pause_crew_session('s1')), 1, 'a pause while paused changes nothing');
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select is(
  (select paused from public.crew_activity() where session_id = 's1'),
  true,
  'crew_activity shows the pause'
);
reset role;
-- 5 minutes on the phone.
update public.crew_sessions set paused_at = now() - interval '300 seconds' where session_id = 's1';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select results_eq(
  $$select paused_at, paused_seconds, planned_end_at - started_at from public.resume_crew_session('s1')$$,
  $$values (null::timestamptz, 300, interval '55 minutes')$$,
  'resume moves the planned end by the pause time'
);
select is((select pause_count from public.pause_crew_session('s1')), 2, 'the second pause');
reset role;
-- 15 minutes: the pause counts only 600 s.
update public.crew_sessions set paused_at = now() - interval '900 seconds' where session_id = 's1';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select results_eq(
  $$select paused_seconds, planned_end_at - started_at from public.resume_crew_session('s1')$$,
  $$values (900, interval '65 minutes')$$,
  'one pause counts at most 600 s'
);
select throws_ok(
  $$select public.pause_crew_session('s1')$$,
  'P0001', 'pause_limit',
  'a third pause is rejected'
);
reset role;

-- Auto-resume after 10 minutes.
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('s_pause', now() + interval '30 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s_pause'
);
select lives_ok($$select public.pause_crew_session('s_pause')$$, 'A pauses s_pause');
reset role;
select is(public.resume_paused_crew_sessions(now() + interval '9 minutes'), 0, 'no auto-resume before 10 minutes');
select is(public.resume_paused_crew_sessions(now() + interval '10 minutes'), 1, 'auto-resume after 10 minutes');
select results_eq(
  $$select paused_at, paused_seconds, planned_end_at - started_at from public.crew_sessions where session_id = 's_pause'$$,
  $$values (null::timestamptz, 600, interval '40 minutes')$$,
  'auto-resume adds 600 s to the planned end'
);

-- ---------------------------------------------------------------------------
-- Early exit: alert, R14 level, R9 reset, R11 pledge
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  (select kind || ':' || escalation_level from public.end_crew_session('s1', 'early_exit')),
  'early_exit:1',
  'the first early exit makes a level 1 alert'
);
reset role;

select is(
  (select end_reason from public.crew_sessions where session_id = 's1'),
  'early_exit',
  's1 ended as early_exit'
);
select results_eq(
  $$select user_low, user_high, current, broken_by from public.crew_streaks order by user_high$$,
  $$values ('aaaaaaaa-0000-0000-0000-000000000000'::uuid, 'bbbbbbbb-0000-0000-0000-000000000000'::uuid, 0,
            'aaaaaaaa-0000-0000-0000-000000000000'::uuid),
           ('aaaaaaaa-0000-0000-0000-000000000000'::uuid, 'cccccccc-0000-0000-0000-000000000000'::uuid, 0,
            'aaaaaaaa-0000-0000-0000-000000000000'::uuid)$$,
  'the early exit sets the streak of each pair to 0 and records who broke it'
);
select results_eq(
  $$select owner_id, referee_id, amount_cents, charity, status from public.stake_pledges where session_id = 's1'$$,
  $$values ('aaaaaaaa-0000-0000-0000-000000000000'::uuid, 'bbbbbbbb-0000-0000-0000-000000000000'::uuid,
            1000, 'Red Cross'::text, 'owed'::text)$$,
  'the early exit makes an owed pledge for the referee'
);
select is(
  pg_temp.push_count('stake_owed', (select id::text from public.stake_pledges where session_id = 's1')),
  1,
  'the pledge queues one stake_owed push'
);
select is(
  pg_temp.push_count('quit_alert', (select alert_id::text from public.crew_sessions where session_id = 's1')),
  1,
  'the alert queues one quit_alert push'
);
select is(
  (select count(*)::int from public.exit_requests where session_id = 's1' and status = 'pending'),
  0,
  'no pending request stays after the end'
);
select is(
  (select count(*)::int from public.exit_requests where session_id = 's1' and status = 'used'),
  1,
  'the pending talk_down before the early exit is used'
);

-- ---------------------------------------------------------------------------
-- R11: pledge status flow
-- ---------------------------------------------------------------------------

select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select results_eq(
  $$select owner_username, referee_username, status from public.my_stake_pledges()$$,
  $$values ('alice'::text, 'bob'::text, 'owed'::text)$$,
  'the referee sees the pledge with the usernames'
);
select throws_ok(
  $$select public.mark_stake_paid((select id from public.my_stake_pledges() limit 1))$$,
  '42501', 'not_allowed',
  'only the owner marks it paid'
);
select throws_ok(
  $$select public.confirm_stake_paid((select id from public.my_stake_pledges() limit 1))$$,
  '22023', 'invalid_status',
  'the referee cannot confirm an owed pledge'
);
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  (select status from public.mark_stake_paid((select id from public.my_stake_pledges() limit 1))),
  'paid_claimed',
  'the owner marks it paid'
);
select throws_ok(
  $$select public.confirm_stake_paid((select id from public.my_stake_pledges() limit 1))$$,
  '42501', 'not_allowed',
  'the owner cannot confirm'
);
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select is(
  (select status from public.confirm_stake_paid((select id from public.my_stake_pledges() limit 1))),
  'confirmed',
  'the referee confirms'
);
select throws_ok(
  $$select public.forgive_stake((select id from public.my_stake_pledges() limit 1))$$,
  '22023', 'invalid_status',
  'a confirmed pledge cannot be forgiven'
);
select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select is((select count(*)::int from public.my_stake_pledges()), 0, 'D sees no pledge');
reset role;

-- ---------------------------------------------------------------------------
-- R9: completed sessions add one day for each pair, once for each local day
-- ---------------------------------------------------------------------------

insert into public.day_settings (user_id, timezone) values ('aaaaaaaa-0000-0000-0000-000000000000', 'America/Chicago');

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('s2', now() + interval '30 seconds',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s2 (ends in 30 s)'
);
reset role;
select pg_temp.age_session('s2');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.end_crew_session('s2', 'completed'), null, 'a completed session makes no alert');
select lives_ok(
  $$select public.start_crew_session('s3', now() + interval '30 seconds',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s3 the same day'
);
reset role;
select pg_temp.age_session('s3');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.end_crew_session('s3', 'completed')$$, 'A completes s3');
reset role;
select results_eq(
  $$select current, best, last_day from public.crew_streaks
    where user_high = 'bbbbbbbb-0000-0000-0000-000000000000'$$,
  $$select 1, 1, (now() at time zone 'America/Chicago')::date$$,
  'two sessions on one local day (time zone of the owner) add one day'
);

-- The next day.
update public.crew_streaks set last_day = last_day - 1 where user_high = 'bbbbbbbb-0000-0000-0000-000000000000';
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('s4', now() + interval '30 seconds',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s4'
);
reset role;
select pg_temp.age_session('s4');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.end_crew_session('s4', 'completed')$$, 'A completes s4');
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select results_eq(
  $$select friend_id, username, current, best, broken_by from public.my_crew_streaks()$$,
  $$values ('aaaaaaaa-0000-0000-0000-000000000000'::uuid, 'alice'::text, 2, 2,
            null::uuid)$$,
  'my_crew_streaks shows the streak of B with A (live: not broken)'
);
select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select is((select count(*)::int from public.my_crew_streaks()), 0, 'D has no streak');
reset role;

-- ---------------------------------------------------------------------------
-- R17: emergency exit
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.emergency_exits_left(), 3, 'three emergency exits are left');
select lives_ok(
  $$select public.start_crew_session('s5', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false, null,
      500, 'Food bank', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'A starts s5 with a stake'
);
select is(
  (select reason from public.request_exit('s5', 'emergency', '  Kid is sick  ')),
  'Kid is sick',
  'an emergency request keeps the trimmed reason'
);
reset role;
select is(
  (select expires_at - created_at from public.exit_requests where session_id = 's5'),
  interval '5 minutes',
  'an emergency request is open for 5 minutes'
);

select pg_temp.login_as('cccccccc-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.respond_exit_request(pg_temp.request_id('s5'), 'release')$$,
  '42501', 'not_allowed',
  'C is not in the crew of s5'
);
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select is(
  (select status from public.respond_exit_request(
     pg_temp.request_id('s5'), 'release')),
  'approved',
  'the first release approves an emergency request'
);
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.end_crew_session('s5', 'approved_exit'), null, 'approved_exit makes no alert');
reset role;
select results_eq(
  $$select s.end_reason, s.alert_id, r.status
    from public.crew_sessions s join public.exit_requests r on r.session_id = s.session_id
    where s.session_id = 's5'$$,
  $$values ('approved_exit'::text, null::uuid, 'used'::text)$$,
  'the session ends as approved_exit and the request is used'
);
select is(
  (select current from public.crew_streaks where user_high = 'bbbbbbbb-0000-0000-0000-000000000000'),
  2,
  'approved_exit does not reset the streak'
);
select is(
  (select count(*)::int from public.stake_pledges where session_id = 's5'),
  0,
  'approved_exit makes no pledge'
);
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.emergency_exits_left(), 2, 'two emergency exits are left');

-- approved_exit with no approved request is an early exit (level 2).
select lives_ok(
  $$select public.start_crew_session('s6', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s6'
);
select is(
  (select kind || ':' || escalation_level from public.end_crew_session('s6', 'approved_exit')),
  'early_exit:2',
  'approved_exit with no approval is an early exit with level 2'
);
reset role;
select is(
  (select current from public.crew_streaks where user_high = 'bbbbbbbb-0000-0000-0000-000000000000'),
  0,
  'that early exit resets the streak'
);

-- The cap: 3 approved emergency exits in 30 days.
insert into public.exit_requests (session_id, owner_id, kind, status, expires_at, created_at)
values
  ('s5', 'aaaaaaaa-0000-0000-0000-000000000000', 'emergency', 'used', now(), now() - interval '1 day'),
  ('s5', 'aaaaaaaa-0000-0000-0000-000000000000', 'emergency', 'approved', now(), now() - interval '2 days'),
  ('s5', 'aaaaaaaa-0000-0000-0000-000000000000', 'emergency', 'approved', now(), now() - interval '31 days');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.emergency_exits_left(), 0, 'no emergency exit is left (the 31-day-old one does not count)');
select lives_ok(
  $$select public.start_crew_session('s7', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s7'
);
select throws_ok(
  $$select public.request_exit('s7', 'emergency')$$,
  'P0001', 'emergency_limit',
  'a fourth emergency request in 30 days is rejected'
);
select lives_ok($$select public.request_exit('s7', 'talk_down')$$, 'a talk_down request is still allowed');
reset role;

-- ---------------------------------------------------------------------------
-- R15: interrupted
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('s8', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000']::uuid[],
      null, false)$$,
  'A starts s8'
);
select is(
  (select kind from public.end_crew_session('s8', 'interrupted')),
  'interrupted',
  'the first interruption makes an interrupted alert'
);
reset role;
select is(
  (select end_reason from public.crew_sessions where session_id = 's8'),
  'interrupted',
  's8 ends as interrupted'
);
select is(
  pg_temp.push_count('quit_alert', (select alert_id::text from public.crew_sessions where session_id = 's8')),
  0,
  'an interrupted alert sends no push'
);
select is(
  (select current from public.crew_streaks where user_high = 'cccccccc-0000-0000-0000-000000000000'),
  0,
  'the C streak is still 0 (no change)'
);
-- A streak of 4 that ends yesterday (local day of A): s10 adds day 5.
update public.crew_streaks
set current = 4, best = 4, last_day = (now() at time zone 'America/Chicago')::date - 1
where user_high = 'cccccccc-0000-0000-0000-000000000000';

-- An interruption after the planned end is a completed session.
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('s10', now() + interval '30 seconds',
      array['cccccccc-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s10'
);
reset role;
select pg_temp.age_session('s10');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.end_crew_session('s10', 'interrupted'), null, 'an interruption at the planned end makes no alert');
reset role;
select is(
  (select end_reason from public.crew_sessions where session_id = 's10'),
  'completed',
  'an interruption at the planned end is completed'
);

-- The second interruption in 7 days is an early exit (level 3: s1, s6, s9).
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('s9', now() + interval '50 minutes',
      array['cccccccc-0000-0000-0000-000000000000']::uuid[], 'Taxes', false)$$,
  'A starts s9'
);
select is(
  (select kind || ':' || escalation_level from public.end_crew_session('s9', 'interrupted')),
  'early_exit:3',
  'the second interruption in 7 days is an early exit (level 3)'
);
reset role;
select results_eq(
  $$select end_reason from public.crew_sessions where session_id = 's9'$$,
  $$values ('early_exit'::text)$$,
  's9 ends as early_exit'
);
select results_eq(
  $$select current, best, broken_by from public.crew_streaks where user_high = 'cccccccc-0000-0000-0000-000000000000'$$,
  $$values (0, 5, 'aaaaaaaa-0000-0000-0000-000000000000'::uuid)$$,
  'the counted interruption resets the streak and keeps best (4 + s10)'
);

-- R14: a level 3 alert is visible to accepted friends who opted in (R25,
-- crew_consent_test.sql tests a friend who did not).
create temp table t_alert as select alert_id from public.crew_sessions where session_id = 's9';
grant select on t_alert to authenticated;
select pg_temp.login_as('eeeeeeee-0000-0000-0000-000000000000');
select public.set_notify_friend_struggles(true);
select is(
  (select count(*)::int from public.quit_alerts where id = (select alert_id from t_alert)),
  1,
  'E (friend, not crew) reads the level 3 alert'
);
select lives_ok(
  $$select public.react_to_alert((select alert_id from t_alert), 'clown')$$,
  'E can react to the level 3 alert'
);
select pg_temp.login_as('dddddddd-0000-0000-0000-000000000000');
select is(
  (select count(*)::int from public.quit_alerts where id = (select alert_id from t_alert)),
  0,
  'D (not a friend) cannot read it'
);
select throws_ok(
  $$select public.react_to_alert((select alert_id from t_alert), 'clown')$$,
  '42501', 'not_allowed',
  'D cannot react to it'
);
reset role;

-- ---------------------------------------------------------------------------
-- R7, R18: clown photos
-- ---------------------------------------------------------------------------

insert into storage.objects (bucket_id, name, owner)
values ('clown-photos', 'aaaaaaaa-0000-0000-0000-000000000000/s11.png', 'aaaaaaaa-0000-0000-0000-000000000000');

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.start_crew_session('s11', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s11'
);
select lives_ok($$select public.end_crew_session('s11', 'early_exit')$$, 'A quits s11 with the photo uploaded');
select lives_ok(
  $$select public.start_crew_session('s12', now() + interval '50 minutes',
      array['bbbbbbbb-0000-0000-0000-000000000000']::uuid[], null, false)$$,
  'A starts s12'
);
select lives_ok($$select public.end_crew_session('s12', 'early_exit')$$, 'A quits s12 before the upload');
reset role;

create temp table t_photo as
  select session_id, alert_id from public.crew_sessions where session_id in ('s11', 's12');
grant select on t_photo to authenticated;

select results_eq(
  $$select photo_path, photo_expires_at = created_at + interval '24 hours' from public.quit_alerts
    where id = (select alert_id from t_photo where session_id = 's11')$$,
  $$values ('aaaaaaaa-0000-0000-0000-000000000000/s11.png'::text, true)$$,
  'a photo at insert gets photo_expires_at = created_at + 24 h'
);
select is(
  pg_temp.push_count('photo_added', (select alert_id::text from t_photo where session_id = 's11')),
  0,
  'a photo at insert sends no photo_added'
);

insert into storage.objects (bucket_id, name, owner)
values ('clown-photos', 'aaaaaaaa-0000-0000-0000-000000000000/s12.png', 'aaaaaaaa-0000-0000-0000-000000000000');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  public.attach_alert_photo('s12'),
  (select alert_id from t_photo where session_id = 's12'),
  'attach_alert_photo attaches the late photo'
);
reset role;
select is(
  (select photo_expires_at - created_at from public.quit_alerts
   where id = (select alert_id from t_photo where session_id = 's12')),
  interval '24 hours',
  'a late photo gets photo_expires_at = created_at + 24 h'
);
select is(
  pg_temp.push_count('photo_added', (select alert_id::text from t_photo where session_id = 's12')),
  1,
  'a late photo sends one photo_added'
);

-- No photo after 24 hours.
update public.quit_alerts set photo_path = null, created_at = now() - interval '25 hours'
where id = (select alert_id from t_photo where session_id = 's12');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(public.attach_alert_photo('s12'), null::uuid, 'no photo is attached after 24 hours');
reset role;

-- The expiry job.
select is(public.expire_clown_photos(now()), 0, 'no photo is due now');
select is(public.expire_clown_photos(now() + interval '25 hours'), 1, 'the s11 photo is due after 24 hours');
select is(
  (select count(*)::int from net.http_request_queue where url like '%/functions/v1/clown_photo_expiry'),
  1,
  'the job calls the clown_photo_expiry function'
);

-- ---------------------------------------------------------------------------
-- R6: badge counts
-- ---------------------------------------------------------------------------

select pg_temp.login_as('99999999-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.send_friend_request('bbbbbbbb-0000-0000-0000-000000000000')$$,
  'G sends a request to B'
);
select pg_temp.login_as('bbbbbbbb-0000-0000-0000-000000000000');
select ok(
  (public.social_badge_counts() ->> 'unseen_alerts')::int >= 4
  and (public.social_badge_counts() ->> 'incoming_requests')::int = 1,
  'B has unseen alerts and one incoming request'
);
select lives_ok($$select public.mark_alerts_seen()$$, 'B marks the alerts seen');
select is(
  (public.social_badge_counts() ->> 'unseen_alerts')::int,
  0,
  'no unseen alert after mark_alerts_seen'
);
reset role;

-- ---------------------------------------------------------------------------
-- R12: push_outbox
-- ---------------------------------------------------------------------------

insert into public.push_outbox (recipient_id, push_type, ref_id, release_after)
values
  ('bbbbbbbb-0000-0000-0000-000000000000', 'quit_alert', 'x', now() - interval '1 minute'),
  ('bbbbbbbb-0000-0000-0000-000000000000', 'quit_alert', 'y', now() + interval '10 minutes');
select is(public.flush_push_outbox(now()), 1, 'flush sends only the due row');
select is(pg_temp.push_count('outbox'), 1, 'flush queues one outbox push');
select is(public.flush_push_outbox(now()), 0, 'a claimed row is not sent again at once');
select is(public.flush_push_outbox(now() + interval '15 minutes'), 2, 'after 5 minutes both rows go (one again)');

-- ---------------------------------------------------------------------------
-- Admin: social_push_config_status
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.social_push_config_status()$$,
  '42501', 'not_allowed',
  'a user who is not an admin cannot read the config status'
);
reset role;
insert into public.admin_users (user_id) values ('aaaaaaaa-0000-0000-0000-000000000000');
select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select is(
  (public.social_push_config_status() ->> 'vault_service_role_key'),
  'true',
  'an admin sees that the Vault secret exists'
);
reset role;
select ok(
  public.social_push_config_status()::text not like '%test-service-role-key%',
  'the status has no secret value'
);
delete from public.admin_users;

-- ---------------------------------------------------------------------------
-- delete_my_account cleans the new tables
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-0000-0000-0000-000000000000');
select lives_ok($$select public.delete_my_account()$$, 'A deletes the account');
reset role;

select is(
  (select count(*)::int from public.exit_requests where owner_id = 'aaaaaaaa-0000-0000-0000-000000000000')
  + (select count(*)::int from public.crew_streaks
     where 'aaaaaaaa-0000-0000-0000-000000000000' in (user_low, user_high))
  + (select count(*)::int from public.stake_pledges where owner_id = 'aaaaaaaa-0000-0000-0000-000000000000')
  + (select count(*)::int from public.friend_accept_events
     where 'aaaaaaaa-0000-0000-0000-000000000000' in (requester_id, addressee_id))
  + (select count(*)::int from public.social_seen where user_id = 'aaaaaaaa-0000-0000-0000-000000000000')
  + (select count(*)::int from auth.users where id = 'aaaaaaaa-0000-0000-0000-000000000000'),
  0,
  'no row of A stays in the crew v2 tables'
);
select is(
  (select count(*)::int from public.social_seen where user_id = 'bbbbbbbb-0000-0000-0000-000000000000'),
  1,
  'the rows of B stay'
);

select * from finish();
rollback;
