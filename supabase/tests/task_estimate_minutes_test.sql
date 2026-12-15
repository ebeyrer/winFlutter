-- pgTAP tests for 20261217000001_task_estimate_minutes.sql.
--
-- Run with: supabase test db
--       or: tools/db_harness/run.sh supabase/tests/task_estimate_minutes_test.sql
--
-- The file runs in one transaction and rolls back at the end.

begin;

create extension if not exists pgtap with schema extensions;

select plan(12);

insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('e1000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'est1@example.com', '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('e2000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'est2@example.com', '{}'::jsonb, '{}'::jsonb, now(), now());

insert into public.tasks (id, user_id, title, type, date, completed)
values
  ('e1000000-0000-0000-0000-0000000000a1', 'e1000000-0000-0000-0000-000000000001', 'Write', 'must-win', current_date, false),
  ('e2000000-0000-0000-0000-0000000000b1', 'e2000000-0000-0000-0000-000000000002', 'Other', 'must-win', current_date, false);

-- Schema
select ok(
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'tasks'
      and column_name = 'estimate_minutes'
      and data_type = 'integer' and is_nullable = 'YES'
  ),
  'tasks.estimate_minutes is a nullable integer'
);

select ok(
  exists (
    select 1 from pg_constraint
    where conrelid = 'public.tasks'::regclass
      and conname = 'tasks_estimate_minutes_range'
      and convalidated
  ),
  'the range check exists and is validated'
);

select is(
  (select estimate_minutes from public.tasks where id = 'e1000000-0000-0000-0000-0000000000a1'),
  null::integer,
  'a new task has no estimate'
);

-- Range
select lives_ok(
  $$update public.tasks set estimate_minutes = 1 where id = 'e1000000-0000-0000-0000-0000000000a1'$$,
  '1 minute is allowed'
);

select lives_ok(
  $$update public.tasks set estimate_minutes = 1440 where id = 'e1000000-0000-0000-0000-0000000000a1'$$,
  '1440 minutes is allowed'
);

select throws_ok(
  $$update public.tasks set estimate_minutes = 0 where id = 'e1000000-0000-0000-0000-0000000000a1'$$,
  '23514',
  null,
  '0 minutes is rejected'
);

select throws_ok(
  $$update public.tasks set estimate_minutes = 1441 where id = 'e1000000-0000-0000-0000-0000000000a1'$$,
  '23514',
  null,
  'more than a day is rejected'
);

select throws_ok(
  $$update public.tasks set estimate_minutes = -5 where id = 'e1000000-0000-0000-0000-0000000000a1'$$,
  '23514',
  null,
  'a negative estimate is rejected'
);

select lives_ok(
  $$update public.tasks set estimate_minutes = null where id = 'e1000000-0000-0000-0000-0000000000a1'$$,
  'the estimate can be cleared'
);

-- RLS: a user sets the own estimate only.
select set_config('role', 'authenticated', true);
select set_config('request.jwt.claims', json_build_object('sub', 'e1000000-0000-0000-0000-000000000001', 'role', 'authenticated')::text, true);
select set_config('request.jwt.claim.sub', 'e1000000-0000-0000-0000-000000000001', true);

update public.tasks set estimate_minutes = 45 where id = 'e1000000-0000-0000-0000-0000000000a1';
update public.tasks set estimate_minutes = 45 where id = 'e2000000-0000-0000-0000-0000000000b1';

reset role;

select is(
  (select estimate_minutes from public.tasks where id = 'e1000000-0000-0000-0000-0000000000a1'),
  45,
  'a user sets the estimate of an own task'
);

select is(
  (select estimate_minutes from public.tasks where id = 'e2000000-0000-0000-0000-0000000000b1'),
  null::integer,
  'a user cannot set the estimate of another user task'
);

-- An estimate change is not a Must-Win leave (no ledger row).
select is(
  (select count(*) from public.day_task_ledger where task_id = 'e1000000-0000-0000-0000-0000000000a1'),
  0::bigint,
  'an estimate change writes no ledger row'
);

select * from finish();

rollback;
