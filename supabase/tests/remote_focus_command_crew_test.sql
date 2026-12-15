-- pgTAP tests for 20261214000001_remote_focus_command_crew.sql.
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end.

begin;

create extension if not exists pgtap with schema extensions;

select plan(6);

insert into auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '00000000-0000-0000-0000-000000000000', 'authenticated',
        'authenticated', 'a@example.com', '{}'::jsonb, '{}'::jsonb, now(), now());

select set_config('role', 'authenticated', true);
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","role":"authenticated"}', true);
select set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', true);

select lives_ok(
  $$ insert into public.remote_focus_commands (user_id, command, duration_minutes, source_platform, target_platform)
     values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'start', 25, 'macos', 'ios') $$,
  'a start with no crew (older Mac) is still valid'
);

select lives_ok(
  $$ insert into public.remote_focus_commands (user_id, command, duration_minutes, source_platform, target_platform, crew)
     values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'start', 25, 'macos', 'ios', '{"member_ids": []}') $$,
  'a solo start is valid'
);

select lives_ok(
  $$ insert into public.remote_focus_commands (user_id, command, duration_minutes, source_platform, target_platform, crew)
     values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'start', 25, 'macos', 'ios',
             '{"member_ids": ["bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"], "hide_task_name": false,
               "stake": {"amount_cents": 1000, "charity": "Food bank", "referee_id": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"}}') $$,
  'a crew start with a stake is valid'
);

select throws_ok(
  $$ insert into public.remote_focus_commands (user_id, command, source_platform, target_platform, crew)
     values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'stop', 'macos', 'ios', '{"member_ids": []}') $$,
  '23514', null,
  'a stop cannot carry a crew'
);

select throws_ok(
  $$ insert into public.remote_focus_commands (user_id, command, duration_minutes, source_platform, target_platform, crew)
     values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'start', 25, 'macos', 'ios', '{"member_ids": "sam"}') $$,
  '23514', null,
  'member_ids must be an array'
);

select throws_ok(
  $$ insert into public.remote_focus_commands (user_id, command, duration_minutes, source_platform, target_platform, crew)
     values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'start', 25, 'macos', 'ios', '[]') $$,
  '23514', null,
  'the crew must be an object'
);

select * from finish();

rollback;
