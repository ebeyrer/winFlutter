-- pgTAP tests for 20261204000005_social_fixes.sql.
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end.
-- Time: now() is the start time of the transaction and does not change.

begin;

create extension if not exists pgtap with schema extensions;

select plan(12);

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

-- Users: A = 1111..., B = 2222... (both have a profile).
select pg_temp.create_user('11111111-1111-1111-1111-111111111111', 'fix_a@example.com');
select pg_temp.create_user('22222222-2222-2222-2222-222222222222', 'fix_b@example.com');
insert into public.profiles (user_id, username)
values
  ('11111111-1111-1111-1111-111111111111', 'fix_a'),
  ('22222222-2222-2222-2222-222222222222', 'fix_b');

-- ---------------------------------------------------------------------------
-- Cancel of a declined request
-- ---------------------------------------------------------------------------

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select public.send_friend_request('22222222-2222-2222-2222-222222222222');

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select public.respond_friend_request(
  (select id from public.friendships
   where requester_id = '11111111-1111-1111-1111-111111111111'),
  false
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.remove_friend('22222222-2222-2222-2222-222222222222')$$,
  'the requester can cancel a declined request'
);

reset role;
select is(
  (select status from public.friendships
   where requester_id = '11111111-1111-1111-1111-111111111111'),
  'declined',
  'a cancel keeps the declined row (7-day rule)'
);
select is(
  (select requester_cancelled from public.friendships
   where requester_id = '11111111-1111-1111-1111-111111111111'),
  true,
  'a cancel sets requester_cancelled'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select public.send_friend_request('22222222-2222-2222-2222-222222222222');

reset role;
select is(
  (select status from public.friendships
   where requester_id = '11111111-1111-1111-1111-111111111111'),
  'pending',
  'a new request after a cancel is pending again'
);
select is(
  (select requester_cancelled from public.friendships
   where requester_id = '11111111-1111-1111-1111-111111111111'),
  false,
  'a new request clears requester_cancelled'
);
select is(
  (select count(*) from public.friend_request_events),
  1::bigint,
  'a new request within 7 days of the decline makes no second push event'
);

-- Make A and B friends for the crew tests.
update public.friendships
set status = 'accepted', declined_at = null
where requester_id = '11111111-1111-1111-1111-111111111111';

-- ---------------------------------------------------------------------------
-- Clock correction at start
-- ---------------------------------------------------------------------------

-- The device clock is 5 minutes slow. The planned end moves 5 minutes later.
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select public.start_crew_session(
  'fix_s1',
  now() + interval '20 minutes',
  array['22222222-2222-2222-2222-222222222222']::uuid[],
  null,
  false,
  now() - interval '5 minutes'
);

reset role;
select is(
  (select planned_end_at from public.crew_sessions where session_id = 'fix_s1'),
  now() + interval '25 minutes',
  'start_crew_session moves the planned end by the clock difference'
);

-- With no p_client_now, the planned end does not move (old 5-argument call).
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select public.start_crew_session(
  'fix_s2',
  now() + interval '20 minutes',
  array['22222222-2222-2222-2222-222222222222']::uuid[],
  null,
  false
);

reset role;
select is(
  (select planned_end_at from public.crew_sessions where session_id = 'fix_s2'),
  now() + interval '20 minutes',
  'a call with no p_client_now keeps the planned end'
);

-- ---------------------------------------------------------------------------
-- End time from the device
-- ---------------------------------------------------------------------------

-- fix_s1: started 60 minutes ago, planned end 30 minutes ago. The device
-- quit 50 minutes ago and sends the end only now.
update public.crew_sessions
set started_at = now() - interval '60 minutes',
    planned_end_at = now() - interval '30 minutes'
where session_id = 'fix_s1';

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select a.minutes_left
   from public.end_crew_session('fix_s1', 'early_exit', now() - interval '50 minutes', now()) a),
  20,
  'a late early_exit uses the end time of the device for minutes_left'
);

reset role;
select is(
  (select ended_at from public.crew_sessions where session_id = 'fix_s1'),
  now() - interval '50 minutes',
  'ended_at is the end time of the device'
);

-- fix_s2: an end time in the future is kept at now().
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select public.end_crew_session('fix_s2', 'early_exit', now() + interval '1 hour', now());

reset role;
select is(
  (select ended_at from public.crew_sessions where session_id = 'fix_s2'),
  now(),
  'an end time after now() is kept at now()'
);

-- anon cannot call the new signatures.
set local role anon;
select throws_ok(
  $$select public.end_crew_session('fix_s2', 'completed', now(), now())$$,
  '42501',
  null,
  'anon cannot call end_crew_session'
);
reset role;

select * from finish();

rollback;
