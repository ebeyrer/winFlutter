-- pgTAP tests: one user cannot read or change the rows of another user in
-- the tables that security_hardening_test.sql does not cover (notes,
-- trackers, focus sync, devices, feedback).
--
-- Run with: supabase test db (or tools/db_harness/run.sh)
--
-- The file runs in one transaction and rolls back at the end.
--
-- Users:
--   A = aaaa... owns one row in each table.
--   B = bbbb... tries to read, change, delete and plant rows of A.

begin;

create extension if not exists pgtap with schema extensions;

select plan(48);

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

create function pg_temp.login_anon()
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'anon', true);
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

create function pg_temp.logout()
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

grant execute on all functions in schema pg_temp to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Catalog guard: account deletion leaves no personal row behind.
--
-- Every foreign key to auth.users must cascade (the row goes with the user)
-- or set null (the row is not the user's own data). A new table with "no
-- action" would make delete_my_account() fail, or need an explicit step.
-- admin_users.created_by is the one known exception: delete_my_account()
-- sets it to null itself.
-- ---------------------------------------------------------------------------

select is(
  (select coalesce(string_agg(c.conrelid::regclass::text || '.' || a.attname, ', ' order by 1), '')
   from pg_constraint c
   join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any (c.conkey)
   where c.contype = 'f'
     and c.confrelid = 'auth.users'::regclass
     and c.confdeltype not in ('c', 'n')
     and (c.conrelid::regclass::text || '.' || a.attname) <> 'admin_users.created_by'),
  '',
  'every foreign key to auth.users cascades or sets null on delete'
);

-- ---------------------------------------------------------------------------
-- Setup: rows of A
-- ---------------------------------------------------------------------------

select pg_temp.create_user('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a@example.com');
select pg_temp.create_user('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b@example.com');

insert into public.note_templates (id, user_id, name, content)
values ('a1000000-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'A template', 'A template body');
insert into public.notes (id, user_id, title, content)
values ('a1000000-0000-0000-0000-000000000002', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'A secret note', 'A private body');
insert into public.note_tags (id, user_id, note_id, tag)
values ('a1000000-0000-0000-0000-000000000003', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a1000000-0000-0000-0000-000000000002', 'private');
insert into public.note_links (id, user_id, source_type, source_id, target_type, target_id)
values ('a1000000-0000-0000-0000-000000000004', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'note',
        'a1000000-0000-0000-0000-000000000002', 'note', 'a1000000-0000-0000-0000-000000000002');
insert into public.trackers (id, user_id, name, items)
values ('a1000000-0000-0000-0000-000000000005', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'A tracker', '[]'::jsonb);
insert into public.tracker_tallies (id, user_id, tracker_id, item_key, date, count)
values ('a1000000-0000-0000-0000-000000000006', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
        'a1000000-0000-0000-0000-000000000005', 'glass', '2026-12-15', 3);
insert into public.focus_active_sessions (user_id, session_id, policy_id, started_at, planned_end_at)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a-session', 'a-policy', now(), now() + interval '25 minutes');
insert into public.user_devices (id, user_id, platform, push_token)
values ('a1000000-0000-0000-0000-000000000007', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'ios', 'a-push-token');
insert into public.user_feedback (id, user_id, kind, description)
values ('a1000000-0000-0000-0000-000000000008', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'bug', 'A private bug report');

-- ---------------------------------------------------------------------------
-- B cannot read the rows of A
insert into public.remote_focus_commands(user_id, command, source_platform)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'stop', 'macos');
insert into public.rate_limits(key, bucket, count) values ('test', 1, 1);
select pg_temp.create_user('cccccccc-cccc-cccc-cccc-cccccccccccc', 'admin@example.com');
insert into public.admin_users(user_id) values ('cccccccc-cccc-cccc-cccc-cccccccccccc');
-- ---------------------------------------------------------------------------

select pg_temp.login_as('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');

select is((select count(*)::int from public.notes), 0, 'B sees no notes of A');
select is((select count(*) from public.remote_focus_commands), 0::bigint, 'B sees no commands of A');
select is((select count(*) from public.admin_users), 0::bigint, 'non-admin cannot list admins');
select is((select count(*) from public.rate_limits), 0::bigint, 'client sees no counters');
select throws_ok($$select * from public.content_blocklist$$, '42501', null::text, 'no blocklist access');
select throws_ok($$select * from public.apple_revoke_queue$$, '42501', null::text, 'no retry token access');
select throws_ok($$select * from public.friend_request_cooldowns$$, '42501', null::text, 'no push history access');
select is((select count(*)::int from public.note_tags), 0, 'B sees no note tags of A');
select is((select count(*)::int from public.note_links), 0, 'B sees no note links of A');
select is((select count(*)::int from public.note_templates where not is_system), 0, 'B sees no note templates of A');
select is((select count(*)::int from public.trackers), 0, 'B sees no trackers of A');
select is((select count(*)::int from public.tracker_tallies), 0, 'B sees no tracker tallies of A');
select is((select count(*)::int from public.focus_active_sessions), 0, 'B sees no focus session of A');
select is((select count(*)::int from public.user_devices), 0, 'B sees no push token of A');
select is((select count(*)::int from public.user_feedback), 0, 'B sees no feedback of A');

-- ---------------------------------------------------------------------------
-- B cannot change or delete the rows of A (RLS hides them: 0 rows change)
-- ---------------------------------------------------------------------------

update public.notes set title = 'pwned', content = 'pwned';
update public.note_tags set tag = 'pwned';
update public.note_links set target_type = 'date';
update public.note_templates set content = 'pwned' where not is_system;
update public.trackers set name = 'pwned';
update public.tracker_tallies set count = 99;
update public.focus_active_sessions set planned_end_at = now();
update public.user_devices set push_token = 'b-push-token';
update public.user_feedback set description = 'pwned';

delete from public.note_tags;
delete from public.note_links;
delete from public.notes;
delete from public.note_templates where not is_system;
delete from public.tracker_tallies;
delete from public.trackers;
delete from public.focus_active_sessions;
delete from public.user_devices;
delete from public.user_feedback;

-- ---------------------------------------------------------------------------
-- B cannot plant rows for A
-- ---------------------------------------------------------------------------

select throws_ok(
  $$insert into public.notes (user_id, title) values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'planted')$$,
  '42501', null, 'B cannot insert a note for A'
);
select throws_ok(
  $$insert into public.note_tags (user_id, note_id, tag)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a1000000-0000-0000-0000-000000000002', 'planted')$$,
  '42501', null, 'B cannot insert a note tag for A'
);
select throws_ok(
  $$insert into public.note_links (user_id, source_type, source_id, target_type, target_id)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'note', gen_random_uuid(), 'note', gen_random_uuid())$$,
  '42501', null, 'B cannot insert a note link for A'
);
select throws_ok(
  $$insert into public.note_templates (user_id, name, content)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'planted', '')$$,
  '42501', null, 'B cannot insert a note template for A'
);
select throws_ok(
  $$insert into public.note_templates (user_id, name, content, is_system)
    values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'fake system', '', true)$$,
  '42501', null, 'B cannot create a system template that every user sees'
);
select throws_ok(
  $$insert into public.trackers (user_id, name, items)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'planted', '[]'::jsonb)$$,
  '42501', null, 'B cannot insert a tracker for A'
);
select throws_ok(
  $$insert into public.tracker_tallies (user_id, tracker_id, item_key, date, count)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a1000000-0000-0000-0000-000000000005', 'glass', '2026-12-16', 1)$$,
  '42501', null, 'B cannot insert a tracker tally for A'
);
select throws_ok(
  $$insert into public.focus_active_sessions (user_id, session_id, policy_id, started_at, planned_end_at)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'planted', 'p', now(), now())$$,
  '42501', null, 'B cannot insert a focus session for A'
);
select throws_ok(
  $$insert into public.user_devices (user_id, platform, push_token)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'ios', 'planted-token')$$,
  '42501', null, 'B cannot register a push token for A'
);
select throws_ok(
  $$insert into public.user_feedback (user_id, kind, description)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'bug', 'planted')$$,
  '42501', null, 'B cannot file feedback as A'
);

-- B cannot hand an own row to A (update with check).
insert into public.notes (id, user_id, title)
values ('b1000000-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'B note');
select throws_ok(
  $$update public.notes set user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
    where id = 'b1000000-0000-0000-0000-000000000001'$$,
  '42501', null, 'B cannot hand an own note to A'
);
insert into public.trackers (id, user_id, name, items)
values ('b1000000-0000-0000-0000-000000000002', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'B tracker', '[]'::jsonb);
select throws_ok(
  $$update public.trackers set user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
    where id = 'b1000000-0000-0000-0000-000000000002'$$,
  '42501', null, 'B cannot hand an own tracker to A'
);

select pg_temp.logout();

-- ---------------------------------------------------------------------------
-- The rows of A are unchanged
-- ---------------------------------------------------------------------------

select is((select title || '/' || content from public.notes where id = 'a1000000-0000-0000-0000-000000000002'),
  'A secret note/A private body', 'the note of A is unchanged');
select is((select tag from public.note_tags where id = 'a1000000-0000-0000-0000-000000000003'),
  'private', 'the note tag of A is unchanged');
select is((select target_type from public.note_links where id = 'a1000000-0000-0000-0000-000000000004'),
  'note', 'the note link of A is unchanged');
select is((select content from public.note_templates where id = 'a1000000-0000-0000-0000-000000000001'),
  'A template body', 'the note template of A is unchanged');
select is((select name from public.trackers where id = 'a1000000-0000-0000-0000-000000000005'),
  'A tracker', 'the tracker of A is unchanged');
select is((select count from public.tracker_tallies where id = 'a1000000-0000-0000-0000-000000000006'),
  3, 'the tracker tally of A is unchanged');
select is((select count(*)::int from public.focus_active_sessions
           where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' and planned_end_at > now()),
  1, 'the focus session of A is unchanged');
select is((select push_token from public.user_devices where id = 'a1000000-0000-0000-0000-000000000007'),
  'a-push-token', 'the push token of A is unchanged');
select is((select description from public.user_feedback where id = 'a1000000-0000-0000-0000-000000000008'),
  'A private bug report', 'the feedback of A is unchanged');
select is(
  (select count(*)::int from public.notes where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')
  + (select count(*)::int from public.trackers where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')
  + (select count(*)::int from public.user_devices where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  3, 'no row was planted for A'
);

-- ---------------------------------------------------------------------------
-- A still has access to the own rows; feedback stays write-only for users
-- ---------------------------------------------------------------------------

select pg_temp.login_as('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select is((select count(*)::int from public.notes), 1, 'A sees the own note');
select is((select count(*)::int from public.tracker_tallies), 1, 'A sees the own tally');
select is((select count(*)::int from public.user_devices), 1, 'A sees the own device');
select is((select count(*)::int from public.user_feedback), 0, 'a non-admin cannot read feedback, even the own');
select lives_ok(
  $$update public.notes set title = 'edited' where id = 'a1000000-0000-0000-0000-000000000002'$$,
  'A can edit the own note'
);
select pg_temp.logout();

-- ---------------------------------------------------------------------------
-- A signed-out client (anon key only) sees nothing
-- ---------------------------------------------------------------------------

select pg_temp.login_anon();
select is((select count(*)::int from public.notes), 0, 'anon sees no notes');
select is((select count(*)::int from public.trackers), 0, 'anon sees no trackers');
select is((select count(*)::int from public.user_devices), 0, 'anon sees no push tokens');
select is((select count(*)::int from public.user_feedback), 0, 'anon sees no feedback');
select throws_ok(
  $$insert into public.notes (user_id, title) values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'anon')$$,
  '42501', null, 'anon cannot insert a note'
);
select pg_temp.logout();

select * from finish();

rollback;
