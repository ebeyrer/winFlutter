-- pgTAP tests for 20261208000003_day_task_ledger.sql.
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end.
--
-- Time: the trigger uses now(). now() is the start time of the transaction
-- and does not change. All users use the time zone America/Chicago.
--   T  = the local today at now().
--   Y  = T - 1 (yesterday). The job settles Y.
--   Y2 = T - 2.
--   The job runs at T 03:30 local time (pg_temp.settle_at()).
--
-- Users (all have no friends, thus no lost_day alert):
--   1 = 10000... moves an open Must-Win of Y to T (rollover). Then deletes
--       the own account.
--   2 = 20000... deletes the only Must-Win of Y (open). Only a ledger row.
--   3 = 30000... changes an open Must-Win of Y to nice-to-do.
--   4 = 40000... soft deletes an open Must-Win of Y.
--   5 = 50000... completes the Must-Win of Y after midnight.
--   6 = 60000... changes a Must-Win of Y after the job settled Y.
--   7 = 70000... changes Must-Wins of T.
--   8 = 80000... changes Nice-to-Dos of Y.
--   9 = 90000... moves a Must-Win of Y to T and back to Y.
--   10 = a0000... the auth user is deleted directly (cascade to tasks).
--   11 = b0000... has 500 open Must-Wins of past days. Deletes the account.
--   12 = c0000... has a time zone name that is not valid. Deletes an open
--        Must-Win of Y2.

begin;

create extension if not exists pgtap with schema extensions;

select plan(34);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function pg_temp.create_user(p_id uuid, p_email text)
returns void
language sql
as $$
  insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email, '{}'::jsonb, '{}'::jsonb, now(), now());
  insert into public.day_settings (user_id, timezone) values (p_id, 'America/Chicago');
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

create function pg_temp.today()
returns date
language sql
stable
as $$
  select (now() at time zone 'America/Chicago')::date;
$$;

create function pg_temp.settle_at()
returns timestamptz
language sql
stable
as $$
  select (pg_temp.today() + time '03:30') at time zone 'America/Chicago';
$$;

-- Add a task with a fixed id (call as postgres).
create function pg_temp.add_task(p_id uuid, p_user uuid, p_type text, p_date date, p_completed boolean)
returns void
language sql
as $$
  insert into public.tasks (id, user_id, title, type, date, completed)
  values (p_id, p_user, 'Task', p_type, p_date, p_completed);
$$;

create function pg_temp.ledger_count(p_user uuid)
returns bigint
language sql
as $$
  select count(*) from public.day_task_ledger where user_id = p_user;
$$;

select pg_temp.create_user('10000000-0000-0000-0000-000000000000', 'u1@example.com');
select pg_temp.create_user('20000000-0000-0000-0000-000000000000', 'u2@example.com');
select pg_temp.create_user('30000000-0000-0000-0000-000000000000', 'u3@example.com');
select pg_temp.create_user('40000000-0000-0000-0000-000000000000', 'u4@example.com');
select pg_temp.create_user('50000000-0000-0000-0000-000000000000', 'u5@example.com');
select pg_temp.create_user('60000000-0000-0000-0000-000000000000', 'u6@example.com');
select pg_temp.create_user('70000000-0000-0000-0000-000000000000', 'u7@example.com');
select pg_temp.create_user('80000000-0000-0000-0000-000000000000', 'u8@example.com');
select pg_temp.create_user('90000000-0000-0000-0000-000000000000', 'u9@example.com');
select pg_temp.create_user('a0000000-0000-0000-0000-000000000000', 'u10@example.com');

-- Task ids: the first digits are the user, the last digit is the task.
select pg_temp.add_task('10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, true);
select pg_temp.add_task('10000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, false);
select pg_temp.add_task('10000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 2, false);
select pg_temp.add_task('20000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, false);
select pg_temp.add_task('30000000-0000-0000-0000-000000000001', '30000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, true);
select pg_temp.add_task('30000000-0000-0000-0000-000000000002', '30000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, false);
select pg_temp.add_task('40000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, true);
select pg_temp.add_task('40000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, false);
select pg_temp.add_task('50000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, false);
select pg_temp.add_task('60000000-0000-0000-0000-000000000001', '60000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, false);
select pg_temp.add_task('60000000-0000-0000-0000-000000000002', '60000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, false);
select pg_temp.add_task('70000000-0000-0000-0000-000000000001', '70000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today(), false);
select pg_temp.add_task('70000000-0000-0000-0000-000000000002', '70000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today(), false);
select pg_temp.add_task('80000000-0000-0000-0000-000000000001', '80000000-0000-0000-0000-000000000000', 'nice-to-do', pg_temp.today() - 1, false);
select pg_temp.add_task('80000000-0000-0000-0000-000000000002', '80000000-0000-0000-0000-000000000000', 'nice-to-do', pg_temp.today() - 1, false);
select pg_temp.add_task('80000000-0000-0000-0000-000000000003', '80000000-0000-0000-0000-000000000000', 'nice-to-do', pg_temp.today() - 1, false);
select pg_temp.add_task('90000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 1, false);
select pg_temp.add_task('a0000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 2, false);

-- An old ledger row (20 days). The job deletes it.
insert into public.day_task_ledger (user_id, date, task_id, completed)
values ('80000000-0000-0000-0000-000000000000', pg_temp.today() - 20, gen_random_uuid(), false);

-- ---------------------------------------------------------------------------
-- Changes before the job (as the owner, through RLS)
-- ---------------------------------------------------------------------------

-- 1: rollover of the open Must-Win to today.
select pg_temp.login_as('10000000-0000-0000-0000-000000000000');
update public.tasks set date = pg_temp.today()
where id = '10000000-0000-0000-0000-000000000002';

-- 2: hard delete of the only Must-Win.
select pg_temp.login_as('20000000-0000-0000-0000-000000000000');
delete from public.tasks where id = '20000000-0000-0000-0000-000000000001';

-- 3: type change to nice-to-do.
select pg_temp.login_as('30000000-0000-0000-0000-000000000000');
update public.tasks set type = 'nice-to-do'
where id = '30000000-0000-0000-0000-000000000002';

-- 4: soft delete.
select pg_temp.login_as('40000000-0000-0000-0000-000000000000');
update public.tasks set deleted_at = now()
where id = '40000000-0000-0000-0000-000000000002';

-- 5: completion after midnight (late sync), and a title change.
select pg_temp.login_as('50000000-0000-0000-0000-000000000000');
update public.tasks set completed = true, title = 'Done late'
where id = '50000000-0000-0000-0000-000000000001';

-- 7: changes to Must-Wins of today.
select pg_temp.login_as('70000000-0000-0000-0000-000000000000');
update public.tasks set date = pg_temp.today() + 1
where id = '70000000-0000-0000-0000-000000000001';
delete from public.tasks where id = '70000000-0000-0000-0000-000000000002';

-- 8: changes to Nice-to-Dos of yesterday.
select pg_temp.login_as('80000000-0000-0000-0000-000000000000');
update public.tasks set date = pg_temp.today()
where id = '80000000-0000-0000-0000-000000000001';
update public.tasks set deleted_at = now()
where id = '80000000-0000-0000-0000-000000000002';
delete from public.tasks where id = '80000000-0000-0000-0000-000000000003';

-- 9: rollover to today, then back to yesterday.
select pg_temp.login_as('90000000-0000-0000-0000-000000000000');
update public.tasks set date = pg_temp.today()
where id = '90000000-0000-0000-0000-000000000001';
update public.tasks set date = pg_temp.today() - 1
where id = '90000000-0000-0000-0000-000000000001';

reset role;

-- ---------------------------------------------------------------------------
-- Ledger rows before the job
-- ---------------------------------------------------------------------------

select is(
  (select row(l.date, l.completed)::text from public.day_task_ledger l
   where l.task_id = '10000000-0000-0000-0000-000000000002'),
  row(pg_temp.today() - 1, false)::text,
  'rollover: the ledger keeps the open Must-Win on yesterday'
);
select is(pg_temp.ledger_count('20000000-0000-0000-0000-000000000000'), 1::bigint,
  'delete: the ledger keeps the deleted Must-Win');
select is(pg_temp.ledger_count('30000000-0000-0000-0000-000000000000'), 1::bigint,
  'type change: the ledger keeps the Must-Win');
select is(pg_temp.ledger_count('40000000-0000-0000-0000-000000000000'), 1::bigint,
  'soft delete: the ledger keeps the Must-Win');
select is(pg_temp.ledger_count('50000000-0000-0000-0000-000000000000'), 0::bigint,
  'a completion on a past day records nothing');
select is(pg_temp.ledger_count('70000000-0000-0000-0000-000000000000'), 0::bigint,
  'changes to Must-Wins of today record nothing');
select is(pg_temp.ledger_count('80000000-0000-0000-0000-000000000000'), 1::bigint,
  'changes to Nice-to-Dos record nothing (only the old test row stays)');

-- ---------------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------------

select pg_temp.login_as('10000000-0000-0000-0000-000000000000');
select is((select count(*) from public.day_task_ledger), 1::bigint,
  'the owner reads the own ledger rows');
select pg_temp.login_as('30000000-0000-0000-0000-000000000000');
select is(
  (select count(*) from public.day_task_ledger
   where user_id = '10000000-0000-0000-0000-000000000000'),
  0::bigint,
  'another user cannot read the ledger rows of user 1'
);
select throws_ok(
  $$insert into public.day_task_ledger (user_id, date, task_id, completed)
    values ('30000000-0000-0000-0000-000000000000', current_date - 1, gen_random_uuid(), true)$$,
  '42501',
  null,
  'a client cannot insert ledger rows'
);
select throws_ok(
  $$delete from public.day_task_ledger$$,
  '42501',
  null,
  'a client cannot delete ledger rows'
);
reset role;

-- ---------------------------------------------------------------------------
-- The job
-- ---------------------------------------------------------------------------

select ok(public.settle_day_results(pg_temp.settle_at()) >= 6, 'the job settles yesterday');

create function pg_temp.result_of(p_user uuid)
returns text
language sql
as $$
  select r.result || ' ' || r.must_wins_done || '/' || r.must_wins_total
  from public.day_results r
  where r.user_id = p_user
    and r.date = pg_temp.today() - 1;
$$;

select is(pg_temp.result_of('10000000-0000-0000-0000-000000000000'), 'loss 1/2',
  'rollover before the job keeps the L');
select is(pg_temp.result_of('20000000-0000-0000-0000-000000000000'), 'loss 0/1',
  'delete keeps the L (a user with only ledger rows gets a result)');
select is(pg_temp.result_of('30000000-0000-0000-0000-000000000000'), 'loss 1/2',
  'type change keeps the L');
select is(pg_temp.result_of('40000000-0000-0000-0000-000000000000'), 'loss 1/2',
  'soft delete keeps the L');
select is(pg_temp.result_of('50000000-0000-0000-0000-000000000000'), 'win 1/1',
  'a completion after midnight still counts (W)');
select is(pg_temp.result_of('60000000-0000-0000-0000-000000000000'), 'loss 0/2',
  'user 6 has an L before the changes');
select is(pg_temp.result_of('80000000-0000-0000-0000-000000000000'), null,
  'Nice-to-Dos make no result');
select is(pg_temp.result_of('90000000-0000-0000-0000-000000000000'), 'loss 0/1',
  'a Must-Win that moves back counts one time');
select is(
  (select count(*) from public.day_task_ledger
   where date < pg_temp.today() - 14),
  0::bigint,
  'the job deletes ledger rows older than 14 days'
);

-- ---------------------------------------------------------------------------
-- Changes after the job
-- ---------------------------------------------------------------------------

select pg_temp.login_as('60000000-0000-0000-0000-000000000000');
update public.tasks set date = pg_temp.today()
where id = '60000000-0000-0000-0000-000000000001';
delete from public.tasks where id = '60000000-0000-0000-0000-000000000002';
reset role;

select is(pg_temp.ledger_count('60000000-0000-0000-0000-000000000000'), 0::bigint,
  'changes after the job settled the day record nothing');
select is(pg_temp.result_of('60000000-0000-0000-0000-000000000000'), 'loss 0/2',
  'the settled result does not change');

-- ---------------------------------------------------------------------------
-- Direct delete of an auth user
-- ---------------------------------------------------------------------------

select lives_ok(
  $$delete from auth.users where id = 'a0000000-0000-0000-0000-000000000000'$$,
  'a direct delete of an auth user with a past Must-Win works (cascade)'
);
select is(pg_temp.ledger_count('a0000000-0000-0000-0000-000000000000'), 0::bigint,
  'the cascade leaves no ledger rows');

-- ---------------------------------------------------------------------------
-- delete_my_account
-- ---------------------------------------------------------------------------

-- A time zone name that is not valid: the trigger uses UTC and still works.
-- Y2 is before the UTC today too.
select pg_temp.create_user('c0000000-0000-0000-0000-000000000000', 'u12@example.com');
update public.day_settings set timezone = 'Not/AZone'
where user_id = 'c0000000-0000-0000-0000-000000000000';
select pg_temp.add_task('c0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 2, false);
select ok(public.unsettleable_task_users() >= 1, 'status detects a task with unusable timezone');
select lives_ok(
  $$delete from public.tasks where id = 'c0000000-0000-0000-0000-000000000001'$$,
  'a delete with a time zone name that is not valid works'
);
select is(pg_temp.ledger_count('c0000000-0000-0000-0000-000000000000'), 1::bigint,
  'a time zone name that is not valid uses UTC and records the Must-Win');

-- The transaction-local skip setting stops the trigger.
select pg_temp.add_task('c0000000-0000-0000-0000-000000000002', 'c0000000-0000-0000-0000-000000000000', 'must-win', pg_temp.today() - 3, false);
select set_config('app.skip_task_ledger', 'on', true);
delete from public.tasks where id = 'c0000000-0000-0000-0000-000000000002';
select set_config('app.skip_task_ledger', '', true);
select is(pg_temp.ledger_count('c0000000-0000-0000-0000-000000000000'), 1::bigint,
  'app.skip_task_ledger = on records nothing');

-- User 11: many open Must-Wins of past days, and no results. The delete of
-- the account must not record them, and must finish.
select pg_temp.create_user('b0000000-0000-0000-0000-000000000000', 'u11@example.com');
insert into public.tasks (user_id, title, type, date, completed)
select 'b0000000-0000-0000-0000-000000000000', 'Task', 'must-win', pg_temp.today() - (1 + g % 10), false
from generate_series(1, 500) g;

create function pg_temp.ledger_inserts()
returns bigint
language sql
as $$
  select n_tup_ins from pg_catalog.pg_stat_xact_user_tables
  where relid = 'public.day_task_ledger'::regclass;
$$;

create temp table ledger_before as select pg_temp.ledger_inserts() as n;

select pg_temp.login_as('b0000000-0000-0000-0000-000000000000');
select lives_ok($$select public.delete_my_account()$$,
  'user 11 deletes the account with 500 past Must-Wins');
reset role;

select is(pg_temp.ledger_inserts() - (select n from ledger_before), 0::bigint,
  'delete_my_account adds no ledger rows');
select is((select count(*) from public.tasks where user_id = 'b0000000-0000-0000-0000-000000000000'),
  0::bigint, 'delete_my_account deletes all tasks of user 11');
-- The setting is local to the transaction. This test file is one
-- transaction. Thus clear it for the next tests.
select set_config('app.skip_task_ledger', '', true);

-- User 1 has a ledger row of Y, and an open Must-Win of Y2 (no result).
-- The delete of the tasks adds no ledger row. The ledger row of Y must go.
select pg_temp.login_as('10000000-0000-0000-0000-000000000000');
select lives_ok($$select public.delete_my_account()$$, 'user 1 deletes the account');
reset role;

select is(pg_temp.ledger_count('10000000-0000-0000-0000-000000000000'), 0::bigint,
  'delete_my_account removes the ledger rows of the user');

select * from finish();

rollback;
