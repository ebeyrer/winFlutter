-- pgTAP tests for 20261208000002_day_results.sql.
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end.
--
-- Time: all users use the time zone America/Chicago (UTC-6 in December).
--   2026-12-10 08:30 UTC = 02:30 local. The job settles nothing.
--   2026-12-10 09:30 UTC = 03:30 local. The job settles 2026-12-09.
--
-- Users:
--   A = a000... loses 2026-12-09 (1 of 3 Must-Wins). Friends: B, and D.
--       D blocks A. A owns the crew sessions.
--   B = b000... accepted friend of A and of F. Crew member of A.
--   C = c000... stranger.
--   D = d000... accepted friend of A, but D blocks A. Crew member of A.
--   E = e000... has only a deleted Must-Win and a Nice-to-Do. No result.
--   F = f000... loses, but does not share the day results. Friend of B.
--   G = 9000... wins (2 of 2 Must-Wins).
--   H = 8000... loses and has no friends.

begin;

create extension if not exists pgtap with schema extensions;

select plan(65);

-- Crew consent (20261215000003_crew_consent.sql) has its own tests in
-- crew_consent_test.sql. This file tests the older rules, so each invited
-- friend counts as "I'm in" here (the change rolls back with the file).
alter table public.crew_members alter column status set default 'in';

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

-- Add a task for a user on 2026-12-09 (call as postgres).
create function pg_temp.add_task(p_user uuid, p_type text, p_completed boolean, p_deleted boolean default false)
returns void
language sql
as $$
  insert into public.tasks (user_id, title, type, date, completed, deleted_at)
  values (p_user, 'Task', p_type, date '2026-12-09', p_completed,
          case when p_deleted then now() else null end);
$$;

select pg_temp.create_user('a0000000-0000-0000-0000-000000000000', 'a@example.com');
select pg_temp.create_user('b0000000-0000-0000-0000-000000000000', 'b@example.com');
select pg_temp.create_user('c0000000-0000-0000-0000-000000000000', 'c@example.com');
select pg_temp.create_user('d0000000-0000-0000-0000-000000000000', 'd@example.com');
select pg_temp.create_user('e0000000-0000-0000-0000-000000000000', 'e@example.com');
select pg_temp.create_user('f0000000-0000-0000-0000-000000000000', 'f@example.com');
select pg_temp.create_user('90000000-0000-0000-0000-000000000000', 'g@example.com');
select pg_temp.create_user('80000000-0000-0000-0000-000000000000', 'h@example.com');

-- The rows go in directly. Thus the A-D friendship stays while D blocks A.
insert into public.friendships (requester_id, addressee_id, status)
values
  ('a0000000-0000-0000-0000-000000000000', 'b0000000-0000-0000-0000-000000000000', 'accepted'),
  ('d0000000-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000000', 'accepted'),
  ('b0000000-0000-0000-0000-000000000000', 'f0000000-0000-0000-0000-000000000000', 'accepted');

insert into public.blocks (blocker_id, blocked_id)
values ('d0000000-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000000');

-- Tasks on 2026-12-09.
-- A: 3 live Must-Wins (1 done), 1 deleted Must-Win, 1 open Nice-to-Do.
select pg_temp.add_task('a0000000-0000-0000-0000-000000000000', 'must-win', true);
select pg_temp.add_task('a0000000-0000-0000-0000-000000000000', 'must-win', false);
select pg_temp.add_task('a0000000-0000-0000-0000-000000000000', 'must-win', false);
select pg_temp.add_task('a0000000-0000-0000-0000-000000000000', 'must-win', true, true);
select pg_temp.add_task('a0000000-0000-0000-0000-000000000000', 'nice-to-do', false);
-- E: only a deleted Must-Win and a Nice-to-Do.
select pg_temp.add_task('e0000000-0000-0000-0000-000000000000', 'must-win', false, true);
select pg_temp.add_task('e0000000-0000-0000-0000-000000000000', 'nice-to-do', false);
-- F: 1 of 2. G: 2 of 2 (and a deleted open Must-Win). H: 0 of 1.
select pg_temp.add_task('f0000000-0000-0000-0000-000000000000', 'must-win', true);
select pg_temp.add_task('f0000000-0000-0000-0000-000000000000', 'must-win', false);
select pg_temp.add_task('90000000-0000-0000-0000-000000000000', 'must-win', true);
select pg_temp.add_task('90000000-0000-0000-0000-000000000000', 'must-win', true);
select pg_temp.add_task('90000000-0000-0000-0000-000000000000', 'must-win', false, true);
select pg_temp.add_task('80000000-0000-0000-0000-000000000000', 'must-win', false);

-- ---------------------------------------------------------------------------
-- set_my_timezone and set_share_day_results (no profile needed)
-- ---------------------------------------------------------------------------

set local role anon;
select throws_ok(
  $$select public.set_my_timezone('America/Chicago')$$,
  '42501', null::text,
  'anon cannot call set_my_timezone'
);
reset role;

select pg_temp.login_as('a0000000-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.set_my_timezone('Mars/Olympus_Mons')$$,
  '22023', 'invalid_timezone',
  'set_my_timezone rejects a bad zone'
);
select throws_ok(
  $$select public.set_my_timezone(null)$$,
  '22023', 'invalid_timezone',
  'set_my_timezone rejects null'
);
select lives_ok(
  $$select public.set_my_timezone('America/Chicago')$$,
  'A sets the time zone with no profile row'
);
select is(
  (select timezone from public.day_settings where user_id = auth.uid()),
  'America/Chicago',
  'A reads the own day_settings row'
);
select throws_ok(
  $$insert into public.day_settings (user_id, timezone) values (auth.uid(), 'UTC')$$,
  '42501', null::text,
  'a client cannot write day_settings directly'
);
-- Sharing a lost day is opt-in since 20261214000010_forgiving_defaults.sql:
-- A turns it on (the tests below need A to share).
select public.set_share_day_results(true);

select pg_temp.login_as('f0000000-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.set_my_timezone('America/Chicago')$$,
  'F sets the time zone'
);
select lives_ok(
  $$select public.set_share_day_results(false)$$,
  'F turns off the share of the day results'
);

select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from public.day_settings where user_id <> auth.uid()),
  0::bigint,
  'B cannot read the day_settings of other users'
);

reset role;
-- The other users get a time zone directly.
insert into public.day_settings (user_id, timezone)
values
  ('e0000000-0000-0000-0000-000000000000', 'America/Chicago'),
  ('90000000-0000-0000-0000-000000000000', 'America/Chicago'),
  ('80000000-0000-0000-0000-000000000000', 'America/Chicago');

-- ---------------------------------------------------------------------------
-- settle_day_results
-- ---------------------------------------------------------------------------

select is(
  public.settle_day_results('2026-12-10 08:30:00+00'),
  0,
  'before 03:00 local time the job settles nothing'
);
select is(
  (select count(*) from public.day_results where date = '2026-12-09'),
  0::bigint,
  'before 03:00 local time no day_results row exists'
);

select is(
  public.settle_day_results('2026-12-10 09:30:00+00'),
  4,
  'at 03:30 local time the job settles A, F, G and H'
);

select results_eq(
  $$select result, must_wins_total, must_wins_done from public.day_results
    where user_id = 'a0000000-0000-0000-0000-000000000000' and date = '2026-12-09'$$,
  $$values ('loss'::text, 3, 1)$$,
  'A gets an L with 1 of 3 (the deleted Must-Win and the Nice-to-Do do not count)'
);
select results_eq(
  $$select result, must_wins_total, must_wins_done from public.day_results
    where user_id = '90000000-0000-0000-0000-000000000000'$$,
  $$values ('win'::text, 2, 2)$$,
  'G gets a W (the deleted open Must-Win does not count)'
);
select is(
  (select count(*) from public.day_results where user_id = 'e0000000-0000-0000-0000-000000000000'),
  0::bigint,
  'E with 0 live Must-Wins gets no result'
);
select is(
  (select count(*) from public.day_results where date <> '2026-12-09'),
  0::bigint,
  'the job settles only the date before today'
);

select is(
  public.settle_day_results('2026-12-10 10:30:00+00'),
  0,
  'a second run settles nothing'
);
select is(
  (select count(*) from public.day_results),
  4::bigint,
  'a second run makes no second row'
);

-- Lost-day alerts.
select results_eq(
  $$select session_id, minutes_in, day, must_wins_total, must_wins_done from public.quit_alerts
    where owner_id = 'a0000000-0000-0000-0000-000000000000' and kind = 'lost_day'$$,
  $$values (null::text, null::int, date '2026-12-09', 3, 1)$$,
  'an L of A with share on and a friend makes one lost_day alert'
);
select is(
  (select count(*) from public.quit_alerts where owner_id = 'f0000000-0000-0000-0000-000000000000'),
  0::bigint,
  'an L of F with share off makes no alert'
);
select is(
  (select count(*) from public.quit_alerts where owner_id = '80000000-0000-0000-0000-000000000000'),
  0::bigint,
  'an L of H with no friends makes no alert'
);
select is(
  (select count(*) from public.quit_alerts where owner_id = '90000000-0000-0000-0000-000000000000'),
  0::bigint,
  'a W makes no alert'
);
select throws_ok(
  $$insert into public.quit_alerts (owner_id, kind, day, must_wins_total, must_wins_done)
    values ('a0000000-0000-0000-0000-000000000000', 'lost_day', '2026-12-09', 3, 1)$$,
  '23505', null::text,
  'only one lost_day alert can exist for each user and day'
);
select throws_ok(
  $$insert into public.quit_alerts (owner_id, kind, minutes_in)
    values ('a0000000-0000-0000-0000-000000000000', 'early_exit', 5)$$,
  '23514', null::text,
  'an early_exit alert needs a session'
);

-- ---------------------------------------------------------------------------
-- Read rules
-- ---------------------------------------------------------------------------

select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from public.quit_alerts
   where owner_id = 'a0000000-0000-0000-0000-000000000000' and kind = 'lost_day'),
  1::bigint,
  'friend B reads the lost_day alert of A'
);
select is(
  (select count(*) from public.day_results where user_id = 'a0000000-0000-0000-0000-000000000000'),
  1::bigint,
  'friend B reads the day results of A'
);
select is(
  (select count(*) from public.day_results where user_id = 'f0000000-0000-0000-0000-000000000000'),
  0::bigint,
  'friend B cannot read the day results of F (share off)'
);
select throws_ok(
  $$insert into public.day_results (user_id, date, result, must_wins_total, must_wins_done)
    values (auth.uid(), '2026-12-01', 'win', 1, 1)$$,
  '42501', null::text,
  'a client cannot write day_results'
);

select pg_temp.login_as('c0000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from public.quit_alerts where owner_id = 'a0000000-0000-0000-0000-000000000000'),
  0::bigint,
  'stranger C cannot read the lost_day alert of A'
);
select is(
  (select count(*) from public.day_results where user_id = 'a0000000-0000-0000-0000-000000000000'),
  0::bigint,
  'stranger C cannot read the day results of A'
);

select pg_temp.login_as('d0000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from public.quit_alerts where owner_id = 'a0000000-0000-0000-0000-000000000000'),
  0::bigint,
  'blocked friend D cannot read the lost_day alert of A'
);
select is(
  (select count(*) from public.day_results where user_id = 'a0000000-0000-0000-0000-000000000000'),
  0::bigint,
  'blocked friend D cannot read the day results of A'
);

-- ---------------------------------------------------------------------------
-- react_to_alert on a lost_day alert
-- ---------------------------------------------------------------------------

reset role;
create temp table lost_alert as
select id from public.quit_alerts
where owner_id = 'a0000000-0000-0000-0000-000000000000' and kind = 'lost_day';
grant select on lost_alert to authenticated;

select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select lives_ok(
  $$select public.react_to_alert((select id from lost_alert), 'clown')$$,
  'friend B reacts to the lost_day alert of A'
);

select pg_temp.login_as('c0000000-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.react_to_alert((select id from lost_alert), 'clown')$$,
  '42501', 'not_allowed',
  'stranger C cannot react to the lost_day alert of A'
);

select pg_temp.login_as('d0000000-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.react_to_alert((select id from lost_alert), 'clown')$$,
  '42501', 'not_allowed',
  'blocked friend D cannot react to the lost_day alert of A'
);

select pg_temp.login_as('a0000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from public.reactions where alert_id = (select id from lost_alert)),
  1::bigint,
  'A reads the reaction of B on the lost_day alert'
);
select public.set_share_day_results(false);
select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select is((select count(*) from public.quit_alerts where id = (select id from lost_alert)),
  0::bigint, 'turning off sharing hides existing losses');
select throws_ok($$select public.react_to_alert((select id from lost_alert), 'clown')$$,
  '42501', 'not_allowed', 'cannot react after sharing ends');
reset role;
insert into public.content_blocklist(term, match_mode) values ('fixtureword', 'word');
select throws_ok($$insert into public.crew_sessions(session_id, owner_id, planned_end_at, task_title)
  values ('filtered', 'a0000000-0000-0000-0000-000000000000', now(), 'fixtureword')$$,
  '22023', 'objectionable_content', 'shared task titles use the content filter');

-- ---------------------------------------------------------------------------
-- Clown photos
-- ---------------------------------------------------------------------------

reset role;
-- ph1: the photo exists before the end. ph2: the photo comes after the end.
-- ph3: no alert. B and D are crew members of ph1 (D blocks A).
insert into public.crew_sessions (session_id, owner_id, planned_end_at, started_at, last_heartbeat_at)
values
  ('ph1', 'a0000000-0000-0000-0000-000000000000', now() + interval '30 minutes', now() - interval '10 minutes', now()),
  ('ph2', 'a0000000-0000-0000-0000-000000000000', now() + interval '30 minutes', now() - interval '10 minutes', now()),
  ('ph3', 'a0000000-0000-0000-0000-000000000000', now() + interval '30 minutes', now() - interval '10 minutes', now());
insert into public.crew_members (session_id, member_id)
values
  ('ph1', 'b0000000-0000-0000-0000-000000000000'),
  ('ph1', 'd0000000-0000-0000-0000-000000000000'),
  ('ph2', 'b0000000-0000-0000-0000-000000000000'),
  ('ph3', 'b0000000-0000-0000-0000-000000000000');
insert into storage.objects (bucket_id, name, owner)
values ('clown-photos', 'a0000000-0000-0000-0000-000000000000/ph1.png', 'a0000000-0000-0000-0000-000000000000');

select pg_temp.login_as('a0000000-0000-0000-0000-000000000000');
select is(
  (select photo_path from public.end_crew_session('ph1', 'early_exit')),
  'a0000000-0000-0000-0000-000000000000/ph1.png',
  'end_crew_session attaches photo_path when the photo exists'
);
select is(
  (select photo_path from public.end_crew_session('ph2', 'early_exit')),
  null::text,
  'end_crew_session leaves photo_path null when no photo exists'
);
select is(
  public.attach_alert_photo('ph2'),
  null::uuid,
  'attach_alert_photo returns null when no photo exists'
);

reset role;
insert into storage.objects (bucket_id, name, owner)
values
  ('clown-photos', 'a0000000-0000-0000-0000-000000000000/ph2.png', 'a0000000-0000-0000-0000-000000000000'),
  ('clown-photos', 'a0000000-0000-0000-0000-000000000000/ph3.png', 'a0000000-0000-0000-0000-000000000000');

select pg_temp.login_as('a0000000-0000-0000-0000-000000000000');
select is(
  public.attach_alert_photo('ph2'),
  (select alert_id from public.crew_sessions where session_id = 'ph2'),
  'attach_alert_photo returns the alert id when the photo exists'
);
select is(
  (select photo_path from public.quit_alerts a
   join public.crew_sessions s on s.alert_id = a.id
   where s.session_id = 'ph2'),
  'a0000000-0000-0000-0000-000000000000/ph2.png',
  'attach_alert_photo sets photo_path'
);
select is(
  public.attach_alert_photo('ph3'),
  null::uuid,
  'attach_alert_photo returns null for a session with no alert'
);

select pg_temp.login_as('c0000000-0000-0000-0000-000000000000');
select throws_ok(
  $$select public.attach_alert_photo('ph2')$$,
  'P0002', 'session_not_found',
  'attach_alert_photo rejects the session of another user'
);

-- Storage select policy.
select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from storage.objects where bucket_id = 'clown-photos'
     and name = 'a0000000-0000-0000-0000-000000000000/ph1.png'),
  1::bigint,
  'crew member B reads the clown photo of the alert'
);
select is(
  (select count(*) from storage.objects where bucket_id = 'clown-photos'
     and name = 'a0000000-0000-0000-0000-000000000000/ph3.png'),
  0::bigint,
  'crew member B cannot read a photo that no alert uses'
);

select pg_temp.login_as('c0000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from storage.objects where bucket_id = 'clown-photos'),
  0::bigint,
  'stranger C reads no clown photo'
);

select pg_temp.login_as('d0000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from storage.objects where bucket_id = 'clown-photos'),
  0::bigint,
  'crew member D, who blocks A, reads no clown photo'
);

-- Storage insert policy.
select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select throws_ok(
  $$insert into storage.objects (bucket_id, name, owner)
    values ('clown-photos', 'a0000000-0000-0000-0000-000000000000/x.png', auth.uid())$$,
  '42501', null::text,
  'B cannot upload into the folder of A'
);

select pg_temp.login_as('a0000000-0000-0000-0000-000000000000');
select lives_ok(
  $$insert into storage.objects (bucket_id, name, owner)
    values ('clown-photos', 'a0000000-0000-0000-0000-000000000000/ph9.png', auth.uid())$$,
  'A uploads into the own folder'
);
select is(
  (select count(*) from storage.objects where bucket_id = 'clown-photos'),
  4::bigint,
  'A reads all own clown photos'
);
select throws_ok($$select photo_reported_at from public.quit_alerts$$,
  '42501', null::text, 'owner cannot read report flags');
select ok(public.my_crew_session('ph1') is not null, 'owner can read own session');
reset role;
select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select public.report_content('a0000000-0000-0000-0000-000000000000', 'review this photo',
  (select id from public.quit_alerts where session_id = 'ph1'));
reset role;
insert into storage.objects (bucket_id, name)
values ('clown-photos', 'review/a0000000-0000-0000-0000-000000000000/ph9.png');
update public.quit_alerts set photo_expires_at = now() - interval '1 minute' where session_id = 'ph2';
select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select set_config('storage.allow_delete_query', 'true', true);
with changed as (delete from storage.objects where name like '%/ph3.png' returning name)
select is(count(*), 0::bigint, 'member cannot delete another user photo') from changed;
select is((select count(*) from storage.objects where name like 'review/%'), 0::bigint,
  'review files stay private');
select throws_ok($$select stake_cents from public.crew_sessions$$,
  '42501', null::text, 'member cannot select stakes');
select ok(public.my_crew_session('ph1') is null, 'member cannot use owner lookup');
select is((select count(*) from storage.objects where name like '%/ph2.png'), 0::bigint,
  'expired photos are unreadable before cleanup');
select pg_temp.login_as('a0000000-0000-0000-0000-000000000000');
select set_config('storage.allow_delete_query', 'true', true);
with changed as (delete from storage.objects where name like '%/ph1.png' returning name)
select is(count(*), 0::bigint, 'reported photo cannot be deleted') from changed;
with changed as (update storage.objects set name = name where name like '%/ph1.png' returning name)
select is(count(*), 0::bigint, 'reported photo cannot be overwritten') from changed;

-- ---------------------------------------------------------------------------
-- delete_my_account
-- ---------------------------------------------------------------------------

select lives_ok(
  $$select public.delete_my_account()$$,
  'A deletes the account'
);

reset role;
select is(
  (select count(*) from public.day_results where user_id = 'a0000000-0000-0000-0000-000000000000')
  + (select count(*) from public.day_settings where user_id = 'a0000000-0000-0000-0000-000000000000')
  + (select count(*) from public.quit_alerts where owner_id = 'a0000000-0000-0000-0000-000000000000')
  + (select count(*) from public.reactions where alert_id = (select id from lost_alert)),
  0::bigint,
  'delete_my_account removes the day results, day settings, alerts and reactions of A'
);
select is(
  (select count(*) from storage.objects
   where bucket_id = 'clown-photos' and name like 'a0000000-0000-0000-0000-000000000000/%'
     and name not in (select path from public.clown_photo_removals)),
  0::bigint,
  'delete_my_account queues all remaining clown photos of A'
);

select * from finish();

rollback;
