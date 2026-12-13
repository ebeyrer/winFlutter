-- Migration: Crew accountability v2
--
-- Contract: docs/CREW_V2_SPEC.md (rules R1-R18). This file implements the
-- database part of each rule.
--
-- Purpose:
-- - R1: each APNs device row stores its environment (user_devices.apns_environment).
-- - R5: pushes friend_accepted (friend_accept_events) and crew_started.
-- - R7: push photo_added when the clown photo arrives after the alert.
-- - R8, R17: exit requests (talk_down 60 s, emergency 5 min) and the answers
--   of the crew. An approved emergency ends the session as approved_exit.
-- - R9: one crew streak for each pair of friends.
-- - R11: optional money stake and the pledges (honor system).
-- - R14: escalation_level on early_exit alerts (max 3). Level 3 alerts are
--   visible to all accepted friends of the owner.
-- - R15: an interrupted end. The first one in 7 days makes a feed-only alert,
--   a second one in 7 days counts as an early exit.
-- - R16: pause for a phone call (max 2 pauses, 10 min each).
-- - R18: clown photos expire 24 hours after the alert.
-- - R6: the badge counts of the Crew tab (social_badge_counts, mark_alerts_seen).
-- - R12: push_outbox keeps the pushes that the social_push function holds.
-- - pg_cron jobs: flush_push_outbox, expire_clown_photos,
--   resume_paused_crew_sessions, expire_exit_requests.
-- - notify_social_push raises a warning when a Vault secret is missing.
--   social_push_config_status() tells an admin which secrets exist.
--
-- Security:
-- - RLS is on for each new table. Clients have no privileges on the new
--   tables. They read and write only through the RPCs below.
-- - Each RPC is security definer with search_path public, and only
--   authenticated can call it. The jobs and the push helpers have no client
--   privileges.
--
-- Apply with Supabase CLI:
--   supabase db push

create extension if not exists pg_net;
create extension if not exists supabase_vault;
create extension if not exists pg_cron with schema pg_catalog;

-- ---------------------------------------------------------------------------
-- user_devices: apns_environment (R1)
-- ---------------------------------------------------------------------------

-- Null: the push tries the default host first (production), then the other
-- host on BadDeviceToken, and stores the host that worked.
alter table public.user_devices
  add column if not exists apns_environment text;

alter table public.user_devices drop constraint if exists user_devices_apns_environment_check;
alter table public.user_devices
  add constraint user_devices_apns_environment_check
  check (apns_environment is null or apns_environment in ('development', 'production'));

-- ---------------------------------------------------------------------------
-- crew_sessions: stake, pause and the new end reasons
-- ---------------------------------------------------------------------------

alter table public.crew_sessions
  add column if not exists stake_cents int,
  add column if not exists stake_charity text,
  -- The referee is a crew member. A deleted account sets it to null.
  add column if not exists stake_referee_id uuid references auth.users (id) on delete set null,
  add column if not exists pause_count int not null default 0,
  add column if not exists paused_at timestamptz,
  add column if not exists paused_seconds int not null default 0;

alter table public.crew_sessions drop constraint if exists crew_sessions_stake_cents_check;
alter table public.crew_sessions
  add constraint crew_sessions_stake_cents_check
  check (stake_cents is null or stake_cents between 100 and 10000);

alter table public.crew_sessions drop constraint if exists crew_sessions_stake_charity_check;
alter table public.crew_sessions
  add constraint crew_sessions_stake_charity_check
  check (stake_charity is null or char_length(stake_charity) between 1 and 80);

-- The amount and the charity go together. The referee can become null later
-- (a deleted account). start_crew_session needs all three.
alter table public.crew_sessions drop constraint if exists crew_sessions_stake_all_or_none;
alter table public.crew_sessions
  add constraint crew_sessions_stake_all_or_none
  check (
    (stake_cents is null and stake_charity is null and stake_referee_id is null)
    or (stake_cents is not null and stake_charity is not null)
  );

alter table public.crew_sessions drop constraint if exists crew_sessions_pause_check;
alter table public.crew_sessions
  add constraint crew_sessions_pause_check
  check (pause_count between 0 and 2 and paused_seconds >= 0);

-- Find each end_reason check (the inline name is not fixed) and replace it.
do $$
declare
  v_name text;
begin
  for v_name in
    select c.conname
    from pg_constraint c
    where c.conrelid = 'public.crew_sessions'::regclass
      and c.contype = 'c'
      and pg_get_constraintdef(c.oid) ilike '%end_reason%'
  loop
    execute format('alter table public.crew_sessions drop constraint %I', v_name);
  end loop;
end
$$;

alter table public.crew_sessions
  add constraint crew_sessions_end_reason_check
  check (end_reason in ('completed', 'early_exit', 'approved_exit', 'interrupted'));

create index if not exists crew_sessions_paused_idx
  on public.crew_sessions (paused_at)
  where paused_at is not null and ended_at is null;

create index if not exists crew_sessions_owner_ended_idx
  on public.crew_sessions (owner_id, ended_at)
  where ended_at is not null;

-- ---------------------------------------------------------------------------
-- quit_alerts: kind interrupted, escalation_level, photo_expires_at
-- ---------------------------------------------------------------------------

alter table public.quit_alerts
  add column if not exists escalation_level int not null default 1,
  add column if not exists photo_expires_at timestamptz;

alter table public.quit_alerts drop constraint if exists quit_alerts_escalation_level_check;
alter table public.quit_alerts
  add constraint quit_alerts_escalation_level_check
  check (escalation_level between 1 and 3);

-- An interrupted alert has the shape of an early_exit alert (the "else"
-- branch of quit_alerts_kind_shape).
alter table public.quit_alerts drop constraint if exists quit_alerts_kind_check;
alter table public.quit_alerts
  add constraint quit_alerts_kind_check
  check (kind in ('early_exit', 'went_dark', 'lost_day', 'interrupted'));

-- The job expire_clown_photos reads the alerts with a photo that expired.
create index if not exists quit_alerts_photo_expires_idx
  on public.quit_alerts (photo_expires_at)
  where photo_path is not null;

-- R18: a photo expires 24 hours after the alert. The trigger sets
-- photo_expires_at each time a photo is attached (insert or update).
-- When the job clears photo_path, photo_expires_at stays. Thus the app
-- knows that the photo expired.
create or replace function public.set_photo_expires_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.photo_path is not null
    and (tg_op = 'INSERT' or old.photo_path is distinct from new.photo_path)
  then
    new.photo_expires_at := coalesce(new.created_at, now()) + interval '24 hours';
  end if;
  return new;
end;
$$;

revoke all on function public.set_photo_expires_at() from public, anon, authenticated;

drop trigger if exists quit_alerts_set_photo_expires_at on public.quit_alerts;
create trigger quit_alerts_set_photo_expires_at
before insert or update of photo_path on public.quit_alerts
for each row execute function public.set_photo_expires_at();

-- R14: a level 3 early_exit alert goes to all accepted friends of the owner.
-- Thus these friends can also read it (and its photo, through the storage
-- policy that reads quit_alerts).
drop policy if exists "quit_alerts_select_owner_member_or_friend" on public.quit_alerts;
create policy "quit_alerts_select_owner_member_or_friend"
on public.quit_alerts
for select
to authenticated
using (
  auth.uid() = owner_id
  or (kind <> 'lost_day' and public.is_crew_member(session_id))
  or (kind = 'lost_day' and public.is_unblocked_friend(owner_id))
  or (kind = 'early_exit' and escalation_level = 3 and public.is_unblocked_friend(owner_id))
);

-- ---------------------------------------------------------------------------
-- New tables
-- ---------------------------------------------------------------------------

-- R8 and R17. One pending request for each session.
create table if not exists public.exit_requests (
  id uuid primary key default gen_random_uuid(),
  session_id text not null references public.crew_sessions (session_id) on delete cascade,
  owner_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('talk_down', 'emergency')),
  reason text check (reason is null or char_length(reason) between 1 and 140),
  status text not null default 'pending'
    check (status in ('pending', 'withdrawn', 'approved', 'expired', 'used')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);

create unique index if not exists exit_requests_one_pending_key
  on public.exit_requests (session_id)
  where status = 'pending';
create index if not exists exit_requests_owner_idx
  on public.exit_requests (owner_id, created_at);
create index if not exists exit_requests_pending_expiry_idx
  on public.exit_requests (expires_at)
  where status = 'pending';

create table if not exists public.exit_request_responses (
  request_id uuid not null references public.exit_requests (id) on delete cascade,
  member_id uuid not null references auth.users (id) on delete cascade,
  response text not null check (response in ('stay', 'release')),
  created_at timestamptz not null default now(),
  primary key (request_id, member_id)
);

create index if not exists exit_request_responses_member_idx
  on public.exit_request_responses (member_id);

-- R9. One row for each pair. user_low < user_high.
create table if not exists public.crew_streaks (
  user_low uuid not null references auth.users (id) on delete cascade,
  user_high uuid not null references auth.users (id) on delete cascade,
  current int not null default 0 check (current >= 0),
  best int not null default 0 check (best >= 0),
  -- The local day (time zone of the session owner) of the last count.
  last_day date,
  broken_at timestamptz,
  broken_by uuid references auth.users (id) on delete set null,
  primary key (user_low, user_high),
  constraint crew_streaks_order check (user_low < user_high)
);

create index if not exists crew_streaks_user_high_idx on public.crew_streaks (user_high);

-- R11. One pledge for each session.
create table if not exists public.stake_pledges (
  id uuid primary key default gen_random_uuid(),
  session_id text not null references public.crew_sessions (session_id) on delete cascade,
  owner_id uuid not null references auth.users (id) on delete cascade,
  referee_id uuid not null references auth.users (id) on delete cascade,
  amount_cents int not null check (amount_cents between 100 and 10000),
  charity text not null check (char_length(charity) between 1 and 80),
  status text not null default 'owed'
    check (status in ('owed', 'paid_claimed', 'confirmed', 'forgiven')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint stake_pledges_session_key unique (session_id)
);

create index if not exists stake_pledges_owner_idx on public.stake_pledges (owner_id);
create index if not exists stake_pledges_referee_idx on public.stake_pledges (referee_id);

-- R12. The social_push function writes a row for each held push.
-- claimed_at: the time when flush_push_outbox sent the row to the function.
-- A row that the function did not mark as sent gets a new try after 5 minutes.
create table if not exists public.push_outbox (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references auth.users (id) on delete cascade,
  push_type text not null,
  ref_id text not null,
  release_after timestamptz not null,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  sent_at timestamptz
);

create index if not exists push_outbox_due_idx
  on public.push_outbox (release_after)
  where sent_at is null;
create index if not exists push_outbox_recipient_idx on public.push_outbox (recipient_id);

-- R5. One row for each accepted friend request. The insert trigger sends the push.
create table if not exists public.friend_accept_events (
  id uuid primary key default gen_random_uuid(),
  friendship_id uuid not null references public.friendships (id) on delete cascade,
  requester_id uuid not null references auth.users (id) on delete cascade,
  addressee_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create index if not exists friend_accept_events_friendship_idx
  on public.friend_accept_events (friendship_id);

-- R6. The time when the user last opened the alerts.
create table if not exists public.social_seen (
  user_id uuid primary key references auth.users (id) on delete cascade,
  alerts_seen_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Privileges and RLS of the new tables
-- ---------------------------------------------------------------------------

alter table public.exit_requests enable row level security;
alter table public.exit_request_responses enable row level security;
alter table public.crew_streaks enable row level security;
alter table public.stake_pledges enable row level security;
alter table public.push_outbox enable row level security;
alter table public.friend_accept_events enable row level security;
alter table public.social_seen enable row level security;

-- The default privileges of Supabase give all table privileges to anon and
-- authenticated. Remove them. Clients use the RPCs below. No policies.
revoke all on table public.exit_requests from anon, authenticated;
revoke all on table public.exit_request_responses from anon, authenticated;
revoke all on table public.crew_streaks from anon, authenticated;
revoke all on table public.stake_pledges from anon, authenticated;
revoke all on table public.push_outbox from anon, authenticated;
revoke all on table public.friend_accept_events from anon, authenticated;
revoke all on table public.social_seen from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Push: call_edge_function and notify_social_push
-- ---------------------------------------------------------------------------

-- POST p_body to the Edge Function p_function (pg_net, async after commit).
-- Reads the Vault secrets SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY.
-- A missing secret or an error raises a warning and returns false. It never
-- fails the caller: a push must never block a write.
create or replace function public.call_edge_function(p_function text, p_body jsonb)
returns boolean
language plpgsql
security definer
set search_path = public, extensions, vault, net, pg_temp
as $$
declare
  v_url text;
  v_key text;
begin
  select secret into v_url
  from vault.decrypted_secrets
  where name = 'SUPABASE_URL'
  limit 1;

  select secret into v_key
  from vault.decrypted_secrets
  where name = 'SUPABASE_SERVICE_ROLE_KEY'
  limit 1;

  if v_url is null or v_key is null then
    raise warning 'call_edge_function(%): missing Vault secret(s): %. No request sent. See docs/SOCIAL_PUSH_SETUP.md.',
      p_function,
      case
        when v_url is null and v_key is null then 'SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY'
        when v_url is null then 'SUPABASE_URL'
        else 'SUPABASE_SERVICE_ROLE_KEY'
      end;
    return false;
  end if;

  perform net.http_post(
    url := rtrim(v_url, '/') || '/functions/v1/' || p_function,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_key
    ),
    body := coalesce(p_body, '{}'::jsonb)
  );
  return true;
exception when others then
  raise warning 'call_edge_function(%): % (%)', p_function, sqlerrm, sqlstate;
  return false;
end;
$$;

-- Same signature as 20261204000003_social_push_triggers.sql. Change: a
-- missing Vault secret raises a warning (before: a silent return).
create or replace function public.notify_social_push(p_type text, p_id text)
returns void
language plpgsql
security definer
set search_path = public, extensions, vault, net, pg_temp
as $$
begin
  perform public.call_edge_function(
    'social_push',
    jsonb_build_object('type', p_type, 'id', p_id)
  );
exception when others then
  raise warning 'notify_social_push(%, %): % (%)', p_type, p_id, sqlerrm, sqlstate;
end;
$$;

revoke all on function public.call_edge_function(text, jsonb) from public, anon, authenticated;
revoke all on function public.notify_social_push(text, text) from public, anon, authenticated;

-- Admin only. Tells which Vault secrets and extensions exist. Never a value.
-- In the SQL editor (no JWT, role postgres) the call also works.
create or replace function public.social_push_config_status()
returns json
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  return json_build_object(
    'vault_supabase_url', exists (
      select 1 from vault.decrypted_secrets
      where name = 'SUPABASE_URL' and coalesce(secret, '') <> ''
    ),
    'vault_service_role_key', exists (
      select 1 from vault.decrypted_secrets
      where name = 'SUPABASE_SERVICE_ROLE_KEY' and coalesce(secret, '') <> ''
    ),
    'pg_net', exists (select 1 from pg_catalog.pg_namespace where nspname = 'net'),
    'pg_cron', exists (select 1 from pg_catalog.pg_namespace where nspname = 'cron')
  );
end;
$$;

revoke all on function public.social_push_config_status() from public, anon;
grant execute on function public.social_push_config_status() to authenticated;

-- ---------------------------------------------------------------------------
-- Push triggers
-- ---------------------------------------------------------------------------

-- quit_alert: an interrupted alert is feed only (R15). No push.
create or replace function public.social_push_quit_alert_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.kind <> 'interrupted' then
    perform public.notify_social_push('quit_alert', new.id::text);
  end if;
  return new;
exception when others then
  return new;
end;
$$;

-- R7: a photo that arrives after an early_exit alert. A photo at insert
-- time is part of the quit_alert push, so the insert does not fire this.
create or replace function public.social_push_photo_added_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('photo_added', new.id::text);
  return new;
exception when others then
  return new;
end;
$$;

create or replace function public.social_push_friend_accepted_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('friend_accepted', new.id::text);
  return new;
exception when others then
  return new;
end;
$$;

create or replace function public.social_push_crew_started_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('crew_started', new.session_id);
  return new;
exception when others then
  return new;
end;
$$;

create or replace function public.social_push_exit_request_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('exit_request', new.id::text);
  return new;
exception when others then
  return new;
end;
$$;

create or replace function public.social_push_exit_response_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('exit_response', new.request_id::text || ':' || new.member_id::text);
  return new;
exception when others then
  return new;
end;
$$;

create or replace function public.social_push_stake_owed_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('stake_owed', new.id::text);
  return new;
exception when others then
  return new;
end;
$$;

revoke all on function public.social_push_quit_alert_trigger() from public, anon, authenticated;
revoke all on function public.social_push_photo_added_trigger() from public, anon, authenticated;
revoke all on function public.social_push_friend_accepted_trigger() from public, anon, authenticated;
revoke all on function public.social_push_crew_started_trigger() from public, anon, authenticated;
revoke all on function public.social_push_exit_request_trigger() from public, anon, authenticated;
revoke all on function public.social_push_exit_response_trigger() from public, anon, authenticated;
revoke all on function public.social_push_stake_owed_trigger() from public, anon, authenticated;

-- The trigger quit_alerts_push_after_insert (20261204000003) stays. It now
-- calls the new version of social_push_quit_alert_trigger.

drop trigger if exists quit_alerts_photo_added_push on public.quit_alerts;
create trigger quit_alerts_photo_added_push
after update of photo_path on public.quit_alerts
for each row
when (old.photo_path is null and new.photo_path is not null and new.kind = 'early_exit')
execute function public.social_push_photo_added_trigger();

drop trigger if exists friend_accept_events_push_after_insert on public.friend_accept_events;
create trigger friend_accept_events_push_after_insert
after insert on public.friend_accept_events
for each row execute function public.social_push_friend_accepted_trigger();

drop trigger if exists crew_sessions_push_after_insert on public.crew_sessions;
create trigger crew_sessions_push_after_insert
after insert on public.crew_sessions
for each row execute function public.social_push_crew_started_trigger();

drop trigger if exists exit_requests_push_after_insert on public.exit_requests;
create trigger exit_requests_push_after_insert
after insert on public.exit_requests
for each row execute function public.social_push_exit_request_trigger();

-- A new answer fires the push. A changed answer fires it again.
drop trigger if exists exit_request_responses_push_after_insert on public.exit_request_responses;
create trigger exit_request_responses_push_after_insert
after insert on public.exit_request_responses
for each row execute function public.social_push_exit_response_trigger();

drop trigger if exists exit_request_responses_push_after_update on public.exit_request_responses;
create trigger exit_request_responses_push_after_update
after update of response on public.exit_request_responses
for each row
when (old.response is distinct from new.response)
execute function public.social_push_exit_response_trigger();

drop trigger if exists stake_pledges_push_after_insert on public.stake_pledges;
create trigger stake_pledges_push_after_insert
after insert on public.stake_pledges
for each row execute function public.social_push_stake_owed_trigger();

-- ---------------------------------------------------------------------------
-- RPC: respond_friend_request (records the accept for the push)
-- ---------------------------------------------------------------------------

-- Same as 20261204000001_social_graph.sql. Change: an accept inserts a
-- friend_accept_events row. Its trigger sends friend_accepted to the requester.
create or replace function public.respond_friend_request(p_friendship uuid, p_accept boolean)
returns public.friendships
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.friendships;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_accept is null then
    raise exception 'invalid_argument' using errcode = '22023';
  end if;

  select * into v_row
  from public.friendships
  where id = p_friendship
  for update;

  if not found or v_row.addressee_id <> v_me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if v_row.status <> 'pending' then
    raise exception 'not_pending' using errcode = '22023';
  end if;

  if p_accept then
    update public.friendships
    set status = 'accepted',
        declined_at = null,
        updated_at = now()
    where id = v_row.id
    returning * into v_row;

    insert into public.friend_accept_events (friendship_id, requester_id, addressee_id)
    values (v_row.id, v_row.requester_id, v_row.addressee_id);
  else
    update public.friendships
    set status = 'declined',
        declined_at = now(),
        updated_at = now()
    where id = v_row.id
    returning * into v_row;
  end if;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: start_crew_session (with the stake)
-- ---------------------------------------------------------------------------

-- New parameters change the signature. Drop the old function first.
drop function if exists public.start_crew_session(text, timestamptz, uuid[], text, boolean, timestamptz);

-- Same as 20261204000005_social_fixes.sql. Changes (R11):
-- - p_stake_cents, p_stake_charity and p_stake_referee: all or none.
-- - The amount is 100 to 10000 cents. The charity is 1 to 80 characters
--   after trim. The referee must be a member of the crew.
-- The insert trigger on crew_sessions sends crew_started (R5).
create or replace function public.start_crew_session(
  p_session_id text,
  p_planned_end_at timestamptz,
  p_member_ids uuid[],
  p_task_title text,
  p_hide_task_name boolean,
  p_client_now timestamptz default null,
  p_stake_cents int default null,
  p_stake_charity text default null,
  p_stake_referee uuid default null
)
returns public.crew_sessions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.crew_sessions;
  v_members uuid[];
  v_member uuid;
  v_task_title text;
  v_planned_end_at timestamptz;
  v_charity text := nullif(trim(coalesce(p_stake_charity, '')), '');
  v_has_stake boolean;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_session_id is null or char_length(p_session_id) = 0 or p_hide_task_name is null then
    raise exception 'invalid_argument' using errcode = '22023';
  end if;

  select * into v_row
  from public.crew_sessions
  where session_id = p_session_id;

  if found then
    if v_row.owner_id <> v_me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    return v_row;
  end if;

  v_planned_end_at := p_planned_end_at + coalesce(now() - p_client_now, interval '0');

  if v_planned_end_at is null or v_planned_end_at <= now() then
    raise exception 'invalid_planned_end' using errcode = '22023';
  end if;

  v_members := array(
    select distinct m
    from unnest(p_member_ids) as m
    where m is not null
  );

  -- The app does not call this function for a crew of zero.
  if cardinality(v_members) = 0 then
    raise exception 'empty_crew' using errcode = '22023';
  end if;

  if v_me = any (v_members) then
    raise exception 'invalid_member' using errcode = '22023';
  end if;

  foreach v_member in array v_members loop
    -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
    if not public.are_friends(v_me, v_member)
      or exists (
        select 1
        from public.blocks b
        where (b.blocker_id = v_me and b.blocked_id = v_member)
           or (b.blocker_id = v_member and b.blocked_id = v_me)
      )
    then
      raise exception 'member_not_allowed' using errcode = '42501';
    end if;
  end loop;

  -- The stake: all three values or none.
  v_has_stake := p_stake_cents is not null or v_charity is not null or p_stake_referee is not null;
  if v_has_stake then
    if p_stake_cents is null or v_charity is null or p_stake_referee is null
      or p_stake_cents not between 100 and 10000
      or char_length(v_charity) > 80
    then
      raise exception 'invalid_stake' using errcode = '22023';
    end if;
    if not (p_stake_referee = any (v_members)) then
      raise exception 'invalid_referee' using errcode = '22023';
    end if;
  end if;

  if p_hide_task_name then
    v_task_title := null;
  else
    v_task_title := nullif(trim(coalesce(p_task_title, '')), '');
  end if;

  insert into public.crew_sessions (
    session_id, owner_id, planned_end_at, task_title, hide_task_name, started_at, last_heartbeat_at,
    stake_cents, stake_charity, stake_referee_id
  )
  values (
    p_session_id, v_me, v_planned_end_at, v_task_title, p_hide_task_name, now(), now(),
    case when v_has_stake then p_stake_cents end,
    case when v_has_stake then v_charity end,
    case when v_has_stake then p_stake_referee end
  )
  on conflict (session_id) do nothing
  returning * into v_row;

  if not found then
    -- A concurrent call inserted the row first.
    select * into v_row
    from public.crew_sessions
    where session_id = p_session_id;

    if v_row.owner_id <> v_me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    return v_row;
  end if;

  insert into public.crew_members (session_id, member_id)
  select p_session_id, m
  from unnest(v_members) as m;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- Helper: apply_crew_streaks (R9)
-- ---------------------------------------------------------------------------

-- p_broken false: each pair (owner, member) of the session gets one more day,
-- once for each local day. The local day uses the time zone of the owner
-- (day_settings.timezone), else UTC.
-- p_broken true: each pair goes to 0, with broken_at and broken_by = owner.
-- A member with a block in either direction with the owner is skipped.
create or replace function public.apply_crew_streaks(
  p_session_id text,
  p_owner uuid,
  p_end timestamptz,
  p_broken boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tz text;
  v_day date;
begin
  if p_broken then
    insert into public.crew_streaks (user_low, user_high, current, best, last_day, broken_at, broken_by)
    select least(p_owner, m.member_id), greatest(p_owner, m.member_id), 0, 0, null, now(), p_owner
    from public.crew_members m
    where m.session_id = p_session_id
      and m.member_id <> p_owner
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = p_owner and b.blocked_id = m.member_id)
           or (b.blocker_id = m.member_id and b.blocked_id = p_owner)
      )
    on conflict (user_low, user_high) do update
      set current = 0,
          last_day = null,
          broken_at = excluded.broken_at,
          broken_by = excluded.broken_by;
    return;
  end if;

  select s.timezone into v_tz
  from public.day_settings s
  where s.user_id = p_owner;

  begin
    v_day := (p_end at time zone coalesce(v_tz, 'UTC'))::date;
  exception when others then
    -- The time zone name is not valid.
    v_day := (p_end at time zone 'UTC')::date;
  end;

  insert into public.crew_streaks (user_low, user_high, current, best, last_day)
  select least(p_owner, m.member_id), greatest(p_owner, m.member_id), 1, 1, v_day
  from public.crew_members m
  where m.session_id = p_session_id
    and m.member_id <> p_owner
    and not exists (
      select 1
      from public.blocks b
      where (b.blocker_id = p_owner and b.blocked_id = m.member_id)
         or (b.blocker_id = m.member_id and b.blocked_id = p_owner)
    )
  on conflict (user_low, user_high) do update
    set current = public.crew_streaks.current + 1,
        best = greatest(public.crew_streaks.best, public.crew_streaks.current + 1),
        last_day = excluded.last_day
    where public.crew_streaks.last_day is null
       or public.crew_streaks.last_day < excluded.last_day;
end;
$$;

revoke all on function public.apply_crew_streaks(text, uuid, timestamptz, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- RPC: end_crew_session (v2)
-- ---------------------------------------------------------------------------

-- Same as 20261208000002_day_results.sql (clock correction, real end time,
-- clown photo). Changes:
-- - New reasons approved_exit and interrupted.
-- - A paused session resumes at the end time: the pause time (max 600 s)
--   moves planned_end_at (R16).
-- - completed, interrupted or approved_exit at 60 s or less before the
--   planned end (or later) is completed.
-- - approved_exit needs an approved emergency request of the session. The
--   request becomes used. Without one, the end is an early_exit (R17).
--   approved_exit makes no alert, no streak change and no pledge.
-- - interrupted (R15): if the owner has no other interrupted end in the last
--   7 days, the session ends as interrupted with an interrupted alert (feed
--   only, no push, no streak change). Else the end counts as an early_exit.
-- - early_exit: the alert gets escalation_level = the number of early exits
--   of the owner in the last 7 days, this one included, max 3 (R14). Each
--   pair streak of the session goes to 0 (R9). A session with a stake makes
--   an owed pledge for the referee (R11).
-- - completed: each pair streak gets one more day (R9).
-- - Pending exit requests of the session close: a talk_down before an
--   early_exit becomes used, all others become withdrawn.
-- Returns the new alert (early_exit or interrupted), or null.
create or replace function public.end_crew_session(
  p_session_id text,
  p_reason text,
  p_ended_at timestamptz default null,
  p_client_now timestamptz default null
)
returns public.quit_alerts
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_session public.crew_sessions;
  v_alert public.quit_alerts;
  v_reason text := p_reason;
  v_end timestamptz := now();
  v_made_alert boolean := false;
  v_pause int;
  v_request_id uuid;
  v_level int;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if v_reason is null
    or v_reason not in ('completed', 'early_exit', 'approved_exit', 'interrupted')
  then
    raise exception 'invalid_reason' using errcode = '22023';
  end if;

  select * into v_session
  from public.crew_sessions
  where session_id = p_session_id
    and owner_id = v_me
  for update;

  if not found then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;

  if v_session.ended_at is not null then
    return null;
  end if;

  if p_ended_at is not null then
    v_end := p_ended_at + coalesce(now() - p_client_now, interval '0');
    v_end := least(now(), greatest(v_end, v_session.started_at));
  end if;

  -- A paused session resumes at the end time.
  if v_session.paused_at is not null then
    v_pause := least(600, greatest(0, floor(extract(epoch from (v_end - v_session.paused_at)))))::int;
    v_session.planned_end_at := v_session.planned_end_at + make_interval(secs => v_pause);
    v_session.paused_seconds := v_session.paused_seconds + v_pause;
    v_session.paused_at := null;
  end if;

  if v_reason in ('completed', 'interrupted', 'approved_exit')
    and v_end >= v_session.planned_end_at - interval '60 seconds'
  then
    v_reason := 'completed';
  elsif v_reason = 'completed' then
    v_reason := 'early_exit';
  end if;

  if v_reason = 'approved_exit' then
    select r.id into v_request_id
    from public.exit_requests r
    where r.session_id = v_session.session_id
      and r.kind = 'emergency'
      and r.status = 'approved'
    order by r.created_at desc
    limit 1
    for update;

    if found then
      update public.exit_requests
      set status = 'used'
      where id = v_request_id;
    else
      v_reason := 'early_exit';
    end if;
  end if;

  if v_reason = 'interrupted' then
    if exists (
      select 1
      from public.crew_sessions s
      where s.owner_id = v_me
        and s.session_id <> v_session.session_id
        and s.end_reason = 'interrupted'
        and s.ended_at > now() - interval '7 days'
    ) then
      -- The second interruption in 7 days counts as an early exit.
      v_reason := 'early_exit';
    elsif v_session.alert_id is null then
      insert into public.quit_alerts (session_id, owner_id, kind, minutes_left, minutes_in, task_title)
      values (
        v_session.session_id,
        v_session.owner_id,
        'interrupted',
        greatest(0, ceil(extract(epoch from (v_session.planned_end_at - v_end)) / 60))::int,
        greatest(0, floor(extract(epoch from (v_end - v_session.started_at)) / 60))::int,
        v_session.task_title
      )
      returning * into v_alert;
      v_made_alert := true;
    end if;
  end if;

  if v_reason = 'early_exit' then
    if v_session.alert_id is null then
      -- This exit plus the earlier early exits of the last 7 days, max 3.
      select least(3, count(*) + 1)::int into v_level
      from public.crew_sessions s
      where s.owner_id = v_me
        and s.session_id <> v_session.session_id
        and s.end_reason = 'early_exit'
        and s.ended_at > now() - interval '7 days';

      insert into public.quit_alerts (
        session_id, owner_id, kind, minutes_left, minutes_in, task_title, photo_path, escalation_level
      )
      values (
        v_session.session_id,
        v_session.owner_id,
        'early_exit',
        greatest(0, ceil(extract(epoch from (v_session.planned_end_at - v_end)) / 60))::int,
        greatest(0, floor(extract(epoch from (v_end - v_session.started_at)) / 60))::int,
        v_session.task_title,
        public.clown_photo_path(v_session.owner_id, v_session.session_id),
        v_level
      )
      returning * into v_alert;
      v_made_alert := true;
    end if;

    perform public.apply_crew_streaks(v_session.session_id, v_session.owner_id, v_end, true);

    if v_session.stake_cents is not null and v_session.stake_referee_id is not null then
      insert into public.stake_pledges (session_id, owner_id, referee_id, amount_cents, charity)
      values (
        v_session.session_id,
        v_session.owner_id,
        v_session.stake_referee_id,
        v_session.stake_cents,
        v_session.stake_charity
      )
      on conflict (session_id) do nothing;
    end if;
  elsif v_reason = 'completed' then
    perform public.apply_crew_streaks(v_session.session_id, v_session.owner_id, v_end, false);
  end if;

  update public.exit_requests
  set status = case
      when kind = 'talk_down' and v_reason = 'early_exit' then 'used'
      else 'withdrawn'
    end
  where session_id = v_session.session_id
    and status = 'pending';

  update public.crew_sessions
  set ended_at = v_end,
      end_reason = v_reason,
      planned_end_at = v_session.planned_end_at,
      paused_at = null,
      paused_seconds = v_session.paused_seconds,
      alert_id = case when v_made_alert then v_alert.id else alert_id end
  where session_id = v_session.session_id;

  if not v_made_alert then
    return null;
  end if;

  return v_alert;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: attach_alert_photo (R18: not after the expiry)
-- ---------------------------------------------------------------------------

-- Same as 20261208000002_day_results.sql. Changes:
-- - The trigger quit_alerts_set_photo_expires_at sets photo_expires_at =
--   created_at + 24 hours.
-- - An alert older than 24 hours gets no photo (returns null).
-- - The first photo of an early_exit alert sends photo_added (R7) through
--   the trigger quit_alerts_photo_added_push.
create or replace function public.attach_alert_photo(p_session_id text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_session public.crew_sessions;
  v_path text;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_session
  from public.crew_sessions
  where session_id = p_session_id
    and owner_id = v_me;

  if not found then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;

  if v_session.alert_id is null then
    return null;
  end if;

  v_path := public.clown_photo_path(v_session.owner_id, v_session.session_id);
  if v_path is null then
    return null;
  end if;

  update public.quit_alerts
  set photo_path = v_path
  where id = v_session.alert_id
    and owner_id = v_me
    and created_at > now() - interval '24 hours';

  if not found then
    return null;
  end if;

  return v_session.alert_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: react_to_alert (level 3 alerts: all friends can react)
-- ---------------------------------------------------------------------------

-- Same as 20261208000002_day_results.sql. Change: an accepted friend of the
-- owner can react to an early_exit alert with escalation_level 3 (R14).
create or replace function public.react_to_alert(p_alert_id uuid, p_key text)
returns public.reactions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_alert public.quit_alerts;
  v_row public.reactions;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_key is null
    or p_key not in ('clown', 'sad_trophy', 'weak', 'facepalm', 'snail', 'yawn', 'skull', 'try_again')
  then
    raise exception 'invalid_reaction' using errcode = '22023';
  end if;

  select * into v_alert
  from public.quit_alerts
  where id = p_alert_id;

  if not found
    or (
      v_alert.kind <> 'lost_day'
      and not exists (
        select 1
        from public.crew_members m
        where m.session_id = v_alert.session_id
          and m.member_id = v_me
      )
      -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
      and not (
        v_alert.kind = 'early_exit'
        and v_alert.escalation_level = 3
        and public.are_friends(v_me, v_alert.owner_id)
      )
    )
    or (v_alert.kind = 'lost_day' and not public.are_friends(v_me, v_alert.owner_id))
    or exists (
      select 1
      from public.blocks b
      where (b.blocker_id = v_me and b.blocked_id = v_alert.owner_id)
         or (b.blocker_id = v_alert.owner_id and b.blocked_id = v_me)
    )
  then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  insert into public.reactions (alert_id, reactor_id, reaction_key)
  values (p_alert_id, v_me, p_key)
  on conflict (alert_id, reactor_id) do update
    set reaction_key = excluded.reaction_key,
        updated_at = now()
    where public.reactions.reaction_key is distinct from excluded.reaction_key
  returning * into v_row;

  if not found then
    -- The same key again: return the stored row.
    select * into v_row
    from public.reactions
    where alert_id = p_alert_id
      and reactor_id = v_me;
  end if;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- Helper: is_session_crew (no block with the owner)
-- ---------------------------------------------------------------------------

-- True if p_user is a crew member of the session and no block exists in
-- either direction between p_user and the owner. Same rule as
-- is_crew_member, for any user (only the functions in this file call it).
create or replace function public.is_session_crew(p_session_id text, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.crew_members m
    join public.crew_sessions s on s.session_id = m.session_id
    where m.session_id = p_session_id
      and m.member_id = p_user
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = s.owner_id and b.blocked_id = m.member_id)
           or (b.blocker_id = m.member_id and b.blocked_id = s.owner_id)
      )
  );
$$;

revoke all on function public.is_session_crew(text, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- RPCs: exit requests (R8, R17)
-- ---------------------------------------------------------------------------

-- The number of approved emergency exits of the caller that are left for
-- the last 30 days (max 3). approved and used both count.
create or replace function public.emergency_exits_left()
returns int
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_used int;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select count(*)::int into v_used
  from public.exit_requests r
  where r.owner_id = v_me
    and r.kind = 'emergency'
    and r.status in ('approved', 'used')
    and r.created_at > now() - interval '30 days';

  return greatest(0, 3 - v_used);
end;
$$;

-- The owner asks the crew. talk_down: 60 s window. emergency: 5 min window
-- and an optional reason (max 140 characters).
-- One pending request for each session: a new request withdraws the old one.
-- The insert trigger sends exit_request to the crew.
create or replace function public.request_exit(
  p_session_id text,
  p_kind text,
  p_reason text default null
)
returns public.exit_requests
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_session public.crew_sessions;
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
  v_row public.exit_requests;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_kind is null or p_kind not in ('talk_down', 'emergency') then
    raise exception 'invalid_kind' using errcode = '22023';
  end if;

  if v_reason is not null and char_length(v_reason) > 140 then
    raise exception 'invalid_reason' using errcode = '22023';
  end if;

  select * into v_session
  from public.crew_sessions
  where session_id = p_session_id
    and owner_id = v_me
  for update;

  if not found then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;

  if v_session.ended_at is not null then
    raise exception 'session_ended' using errcode = '22023';
  end if;

  if p_kind = 'emergency' and public.emergency_exits_left() <= 0 then
    raise exception 'emergency_limit' using errcode = 'P0001';
  end if;

  update public.exit_requests
  set status = 'withdrawn'
  where session_id = v_session.session_id
    and status = 'pending';

  insert into public.exit_requests (session_id, owner_id, kind, reason, expires_at)
  values (
    v_session.session_id,
    v_me,
    p_kind,
    case when p_kind = 'emergency' then v_reason end,
    now() + case when p_kind = 'emergency' then interval '5 minutes' else interval '60 seconds' end
  )
  returning * into v_row;

  return v_row;
end;
$$;

-- A crew member answers stay or release. A second answer replaces the first.
-- emergency + release approves the request (the first release wins).
-- A request that is not pending, or past its expiry, raises request_closed.
create or replace function public.respond_exit_request(p_request_id uuid, p_response text)
returns public.exit_requests
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.exit_requests;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_response is null or p_response not in ('stay', 'release') then
    raise exception 'invalid_response' using errcode = '22023';
  end if;

  select * into v_row
  from public.exit_requests
  where id = p_request_id
  for update;

  if not found or not public.is_session_crew(v_row.session_id, v_me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  -- The job expire_exit_requests sets expired. An error here would undo
  -- an update, so the function only checks the time.
  if v_row.status <> 'pending' or v_row.expires_at <= now() then
    raise exception 'request_closed' using errcode = '22023';
  end if;

  insert into public.exit_request_responses (request_id, member_id, response)
  values (v_row.id, v_me, p_response)
  on conflict (request_id, member_id) do update
    set response = excluded.response,
        created_at = now()
    where public.exit_request_responses.response is distinct from excluded.response;

  if v_row.kind = 'emergency' and p_response = 'release' then
    update public.exit_requests
    set status = 'approved'
    where id = v_row.id
    returning * into v_row;
  end if;

  return v_row;
end;
$$;

-- The owner withdraws a pending request (for example, "I stay").
-- Another status does not change.
create or replace function public.withdraw_exit_request(p_request_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.exit_requests
    where id = p_request_id
      and owner_id = v_me
  ) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  update public.exit_requests
  set status = 'withdrawn'
  where id = p_request_id
    and owner_id = v_me
    and status = 'pending';
end;
$$;

-- The request with all answers. The owner or a crew member (no block) can
-- read it. A pending request past its expiry becomes expired.
-- Returns json {id, kind, status, expires_at, reason, session_id,
-- responses:[{member_id, username, display_name, response, created_at}]}.
create or replace function public.exit_request_status(p_request_id uuid)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.exit_requests;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_row
  from public.exit_requests
  where id = p_request_id;

  if not found
    or (v_row.owner_id <> v_me and not public.is_session_crew(v_row.session_id, v_me))
  then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if v_row.status = 'pending' and v_row.expires_at <= now() then
    update public.exit_requests
    set status = 'expired'
    where id = v_row.id
      and status = 'pending'
    returning * into v_row;
  end if;

  return json_build_object(
    'id', v_row.id,
    'session_id', v_row.session_id,
    'kind', v_row.kind,
    'reason', v_row.reason,
    'status', v_row.status,
    'created_at', v_row.created_at,
    'expires_at', v_row.expires_at,
    'responses', coalesce((
      select json_agg(
        json_build_object(
          'member_id', r.member_id,
          'username', p.username::text,
          'display_name', p.display_name,
          'response', r.response,
          'created_at', r.created_at
        )
        order by r.created_at
      )
      from public.exit_request_responses r
      join public.profiles p on p.user_id = r.member_id
      where r.request_id = v_row.id
    ), '[]'::json)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- RPCs: pause and resume (R16)
-- ---------------------------------------------------------------------------

-- The owner pauses a running session for a call. Max 2 pauses. A second call
-- while paused returns the row and changes nothing.
create or replace function public.pause_crew_session(p_session_id text)
returns public.crew_sessions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.crew_sessions;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_row
  from public.crew_sessions
  where session_id = p_session_id
    and owner_id = v_me
  for update;

  if not found then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;

  if v_row.ended_at is not null or v_row.planned_end_at <= now() then
    raise exception 'session_not_running' using errcode = '22023';
  end if;

  if v_row.paused_at is not null then
    return v_row;
  end if;

  if v_row.pause_count >= 2 then
    raise exception 'pause_limit' using errcode = 'P0001';
  end if;

  update public.crew_sessions
  set paused_at = now(),
      pause_count = pause_count + 1
  where session_id = v_row.session_id
  returning * into v_row;

  return v_row;
end;
$$;

-- The owner resumes. The pause time (max 600 s) moves planned_end_at.
-- A session that is not paused returns the row and changes nothing.
create or replace function public.resume_crew_session(p_session_id text)
returns public.crew_sessions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.crew_sessions;
  v_pause int;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_row
  from public.crew_sessions
  where session_id = p_session_id
    and owner_id = v_me
  for update;

  if not found then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;

  if v_row.paused_at is null or v_row.ended_at is not null then
    return v_row;
  end if;

  v_pause := least(600, greatest(0, floor(extract(epoch from (now() - v_row.paused_at)))))::int;

  update public.crew_sessions
  set planned_end_at = planned_end_at + make_interval(secs => v_pause),
      paused_seconds = paused_seconds + v_pause,
      paused_at = null
  where session_id = v_row.session_id
  returning * into v_row;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPCs: streaks, activity, badge (R6, R9)
-- ---------------------------------------------------------------------------

-- The streak of the caller with each accepted friend (no block). Only pairs
-- that have a streak row (a crew session ended).
create or replace function public.my_crew_streaks()
returns table (
  friend_id uuid,
  username text,
  display_name text,
  current int,
  best int,
  broken_at timestamptz,
  broken_by uuid
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  return query
    select
      p.user_id,
      p.username::text,
      p.display_name,
      s.current,
      s.best,
      s.broken_at,
      s.broken_by
    from public.crew_streaks s
    join public.profiles p
      on p.user_id = case when s.user_low = v_me then s.user_high else s.user_low end
    where (s.user_low = v_me or s.user_high = v_me)
      and public.are_friends(v_me, p.user_id)
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = v_me and b.blocked_id = p.user_id)
           or (b.blocker_id = p.user_id and b.blocked_id = v_me)
      )
    order by s.current desc, s.best desc, p.username::text;
end;
$$;

-- Open sessions (not ended, planned end in the future) where the caller is a
-- crew member with no block. task_title is null when the task is hidden.
create or replace function public.crew_activity()
returns table (
  session_id text,
  owner_id uuid,
  username text,
  display_name text,
  started_at timestamptz,
  planned_end_at timestamptz,
  task_title text,
  paused boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  return query
    select
      s.session_id,
      s.owner_id,
      p.username::text,
      p.display_name,
      s.started_at,
      s.planned_end_at,
      s.task_title,
      s.paused_at is not null
    from public.crew_sessions s
    join public.crew_members m on m.session_id = s.session_id and m.member_id = v_me
    join public.profiles p on p.user_id = s.owner_id
    where s.ended_at is null
      and s.planned_end_at > now()
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = v_me and b.blocked_id = s.owner_id)
           or (b.blocker_id = s.owner_id and b.blocked_id = v_me)
      )
    order by s.planned_end_at;
end;
$$;

-- The badge of the Crew tab (R6):
-- - incoming_requests: pending requests to the caller, no block.
-- - unseen_alerts: alerts of other users that the caller can read, newer
--   than social_seen.alerts_seen_at.
-- - open_exit_requests: pending, not expired requests of sessions where the
--   caller is crew (no block) and has not answered.
create or replace function public.social_badge_counts()
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_seen timestamptz;
  v_requests int;
  v_alerts int;
  v_exits int;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select s.alerts_seen_at into v_seen
  from public.social_seen s
  where s.user_id = v_me;

  select count(*)::int into v_requests
  from public.friendships f
  where f.addressee_id = v_me
    and f.status = 'pending'
    and not exists (
      select 1
      from public.blocks b
      where (b.blocker_id = v_me and b.blocked_id = f.requester_id)
         or (b.blocker_id = f.requester_id and b.blocked_id = v_me)
    );

  select count(*)::int into v_alerts
  from public.quit_alerts a
  where a.owner_id <> v_me
    and a.created_at > coalesce(v_seen, '-infinity'::timestamptz)
    and not exists (
      select 1
      from public.blocks b
      where (b.blocker_id = v_me and b.blocked_id = a.owner_id)
         or (b.blocker_id = a.owner_id and b.blocked_id = v_me)
    )
    and (
      (a.kind <> 'lost_day' and exists (
        select 1
        from public.crew_members m
        where m.session_id = a.session_id
          and m.member_id = v_me
      ))
      or (
        (a.kind = 'lost_day' or (a.kind = 'early_exit' and a.escalation_level = 3))
        and public.are_friends(v_me, a.owner_id)
      )
    );

  select count(*)::int into v_exits
  from public.exit_requests r
  where r.status = 'pending'
    and r.expires_at > now()
    and r.owner_id <> v_me
    and public.is_session_crew(r.session_id, v_me)
    and not exists (
      select 1
      from public.exit_request_responses x
      where x.request_id = r.id
        and x.member_id = v_me
    );

  return json_build_object(
    'incoming_requests', v_requests,
    'unseen_alerts', v_alerts,
    'open_exit_requests', v_exits
  );
end;
$$;

create or replace function public.mark_alerts_seen()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  insert into public.social_seen (user_id, alerts_seen_at)
  values (v_me, now())
  on conflict (user_id) do update
    set alerts_seen_at = excluded.alerts_seen_at;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPCs: stake pledges (R11)
-- ---------------------------------------------------------------------------

-- The pledges where the caller is the owner or the referee.
create or replace function public.my_stake_pledges()
returns table (
  id uuid,
  session_id text,
  owner_id uuid,
  referee_id uuid,
  amount_cents int,
  charity text,
  status text,
  created_at timestamptz,
  updated_at timestamptz,
  owner_username text,
  referee_username text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  return query
    select
      sp.id,
      sp.session_id,
      sp.owner_id,
      sp.referee_id,
      sp.amount_cents,
      sp.charity,
      sp.status,
      sp.created_at,
      sp.updated_at,
      po.username::text,
      pr.username::text
    from public.stake_pledges sp
    left join public.profiles po on po.user_id = sp.owner_id
    left join public.profiles pr on pr.user_id = sp.referee_id
    where sp.owner_id = v_me or sp.referee_id = v_me
    order by sp.created_at desc;
end;
$$;

-- Owner: owed -> paid_claimed. paid_claimed again returns the row.
create or replace function public.mark_stake_paid(p_pledge_id uuid)
returns public.stake_pledges
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.stake_pledges;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_row
  from public.stake_pledges
  where id = p_pledge_id
  for update;

  if not found or v_row.owner_id <> v_me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if v_row.status = 'paid_claimed' then
    return v_row;
  end if;

  if v_row.status <> 'owed' then
    raise exception 'invalid_status' using errcode = '22023';
  end if;

  update public.stake_pledges
  set status = 'paid_claimed',
      updated_at = now()
  where id = v_row.id
  returning * into v_row;

  return v_row;
end;
$$;

-- Referee: paid_claimed -> confirmed. confirmed again returns the row.
create or replace function public.confirm_stake_paid(p_pledge_id uuid)
returns public.stake_pledges
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.stake_pledges;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_row
  from public.stake_pledges
  where id = p_pledge_id
  for update;

  if not found or v_row.referee_id <> v_me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if v_row.status = 'confirmed' then
    return v_row;
  end if;

  if v_row.status <> 'paid_claimed' then
    raise exception 'invalid_status' using errcode = '22023';
  end if;

  update public.stake_pledges
  set status = 'confirmed',
      updated_at = now()
  where id = v_row.id
  returning * into v_row;

  return v_row;
end;
$$;

-- Referee: owed or paid_claimed -> forgiven. forgiven again returns the row.
create or replace function public.forgive_stake(p_pledge_id uuid)
returns public.stake_pledges
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.stake_pledges;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_row
  from public.stake_pledges
  where id = p_pledge_id
  for update;

  if not found or v_row.referee_id <> v_me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if v_row.status = 'forgiven' then
    return v_row;
  end if;

  if v_row.status not in ('owed', 'paid_claimed') then
    raise exception 'invalid_status' using errcode = '22023';
  end if;

  update public.stake_pledges
  set status = 'forgiven',
      updated_at = now()
  where id = v_row.id
  returning * into v_row;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- Jobs (pg_cron)
-- ---------------------------------------------------------------------------

-- R16: a pause ends after 10 minutes. planned_end_at moves by 600 s.
-- Returns the number of sessions that the job resumed.
create or replace function public.resume_paused_crew_sessions(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_count int;
begin
  update public.crew_sessions
  set planned_end_at = planned_end_at + interval '600 seconds',
      paused_seconds = paused_seconds + 600,
      paused_at = null
  where paused_at is not null
    and ended_at is null
    and paused_at <= v_now - interval '600 seconds';

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- Pending requests past their expiry become expired.
-- Returns the number of requests that the job changed.
create or replace function public.expire_exit_requests(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_count int;
begin
  update public.exit_requests
  set status = 'expired'
  where status = 'pending'
    and expires_at <= v_now;

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- R12: send each held push that is due to the social_push function
-- (type 'outbox'). The function marks the row as sent. A row with no answer
-- gets a new try after 5 minutes. The job deletes sent rows after 7 days and
-- unsent rows 1 day after their release time.
-- Returns the number of rows that the job sent to the function.
create or replace function public.flush_push_outbox(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_id uuid;
  v_count int := 0;
begin
  delete from public.push_outbox
  where (sent_at is not null and sent_at < v_now - interval '7 days')
     or (sent_at is null and release_after < v_now - interval '1 day');

  for v_id in
    select o.id
    from public.push_outbox o
    where o.sent_at is null
      and o.release_after <= v_now
      and (o.claimed_at is null or o.claimed_at < v_now - interval '5 minutes')
    order by o.release_after
    limit 200
    for update skip locked
  loop
    update public.push_outbox
    set claimed_at = v_now
    where id = v_id;

    perform public.notify_social_push('outbox', v_id::text);
    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

-- R18: when an alert photo expired, call the Edge Function clown_photo_expiry.
-- The function removes the files through the Storage API, then clears
-- photo_path.
-- Why an Edge Function: a delete of storage.objects rows in SQL removes only
-- the metadata. The file stays in the storage backend, and newer Storage
-- versions block a direct delete. Only the Storage API removes both.
-- Returns the number of alerts with an expired photo (0: no call).
create or replace function public.expire_clown_photos(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_count int;
begin
  select count(*)::int into v_count
  from public.quit_alerts a
  where a.photo_path is not null
    and a.photo_expires_at <= v_now;

  if v_count > 0 then
    perform public.call_edge_function('clown_photo_expiry', '{}'::jsonb);
  end if;

  return v_count;
end;
$$;

revoke all on function public.resume_paused_crew_sessions(timestamptz) from public, anon, authenticated;
revoke all on function public.expire_exit_requests(timestamptz) from public, anon, authenticated;
revoke all on function public.flush_push_outbox(timestamptz) from public, anon, authenticated;
revoke all on function public.expire_clown_photos(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- RPC: delete_my_account (also the crew v2 tables)
-- ---------------------------------------------------------------------------

-- Same as 20261208000003_day_task_ledger.sql. Changes:
-- - The function deletes the rows of the user in the new tables:
--   exit_requests, exit_request_responses, crew_streaks, stake_pledges,
--   push_outbox, friend_accept_events and social_seen.
-- - The sessions of other users where this user is the stake referee get
--   stake_referee_id = null.
-- - The rate limit counters of social_push that name this user.
create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := auth.uid();
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  -- The ledger trigger on tasks must not record the tasks that this
  -- function deletes. The setting ends with the transaction.
  perform pg_catalog.set_config('app.skip_task_ledger', 'on', true);

  -- Tasks
  delete from public.task_subtasks
  where task_id in (select t.id from public.tasks t where t.user_id = v_me);
  delete from public.tasks where user_id = v_me;

  -- Habits, reflections and scoring
  delete from public.habit_completions
  where habit_id in (select h.id from public.habits h where h.user_id = v_me);
  delete from public.habits where user_id = v_me;
  delete from public.daily_reflections where user_id = v_me;
  delete from public.scoring_settings where user_id = v_me;
  delete from public.day_results where user_id = v_me;
  delete from public.day_settings where user_id = v_me;
  -- The ledger rows that exist before the call.
  delete from public.day_task_ledger where user_id = v_me;

  -- Trackers
  delete from public.tracker_tallies where user_id = v_me;
  delete from public.trackers where user_id = v_me;

  -- Notes
  delete from public.note_tags where user_id = v_me;
  delete from public.note_links where user_id = v_me;
  delete from public.notes where user_id = v_me;
  delete from public.note_templates where user_id = v_me;

  -- Focus, devices (push tokens) and remote focus commands
  delete from public.focus_active_sessions where user_id = v_me;
  delete from public.remote_focus_commands where user_id = v_me;
  delete from public.user_devices where user_id = v_me;

  -- Feedback
  delete from public.user_feedback where user_id = v_me;

  -- Crew v2: exit requests, streaks, pledges, held pushes and seen state.
  delete from public.exit_request_responses
  where member_id = v_me
     or request_id in (
       select r.id
       from public.exit_requests r
       where r.owner_id = v_me
          or r.session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me)
     );
  delete from public.exit_requests
  where owner_id = v_me
     or session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me);
  delete from public.stake_pledges
  where owner_id = v_me
     or referee_id = v_me
     or session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me);
  update public.crew_sessions
  set stake_referee_id = null
  where stake_referee_id = v_me
    and owner_id <> v_me;
  delete from public.crew_streaks
  where user_low = v_me or user_high = v_me;
  update public.crew_streaks
  set broken_by = null
  where broken_by = v_me;
  delete from public.push_outbox where recipient_id = v_me;
  delete from public.social_seen where user_id = v_me;

  -- Crews, alerts and reactions.
  -- Reactions of this user, and reactions of other users on alerts of this user
  -- (all kinds, lost_day included).
  delete from public.reactions
  where reactor_id = v_me
     or alert_id in (select a.id from public.quit_alerts a where a.owner_id = v_me);
  -- Membership of this user in a crew, and all members of the sessions of this user.
  delete from public.crew_members
  where member_id = v_me
     or session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me);
  -- crew_sessions.alert_id has "on delete set null". quit_alerts.session_id has
  -- "on delete cascade". Thus the alerts go first, then the sessions.
  -- A lost_day alert has no session. The owner_id filter deletes it.
  delete from public.quit_alerts
  where owner_id = v_me
     or session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me);
  delete from public.crew_sessions where owner_id = v_me;

  -- Clown photos. The alerts that point to them are gone.
  -- Some Storage versions have a trigger that stops a direct delete on
  -- storage.objects. This local setting lets the delete run. Other versions
  -- ignore the setting.
  perform pg_catalog.set_config('storage.allow_delete_query', 'true', true);
  delete from storage.objects
  where bucket_id = 'clown-photos'
    and (storage.foldername(name))[1] = v_me::text;

  -- Social graph
  delete from public.friend_accept_events
  where requester_id = v_me or addressee_id = v_me;
  delete from public.friend_request_events
  where requester_id = v_me or addressee_id = v_me;
  delete from public.friendships
  where requester_id = v_me or addressee_id = v_me;
  delete from public.blocks
  where blocker_id = v_me or blocked_id = v_me;
  delete from public.profiles where user_id = v_me;

  -- Admin tables. created_by has no "on delete" action.
  update public.admin_users set created_by = null where created_by = v_me;
  delete from public.admin_users where user_id = v_me;

  -- Rate limit counters of this user (see supabase/functions/*/index.ts).
  -- social_push keys contain the user id (see social_push/policy.ts).
  delete from public.rate_limits
  where key in ('assistant:user:' || v_me::text, 'prd:user:' || v_me::text)
     or (key like 'social_push:%' and strpos(key, v_me::text) > 0);

  -- Last: the auth user. Sessions, refresh tokens and identities cascade in
  -- the auth schema.
  delete from auth.users where id = v_me;
end;
$$;

comment on function public.delete_my_account() is
  'Deletes all data of the signed-in user and the auth.users row. Apple guideline 5.1.1(v).';

-- ---------------------------------------------------------------------------
-- Function privileges
-- ---------------------------------------------------------------------------

-- The default privileges of Supabase give execute to anon and authenticated.
-- Remove it. create or replace keeps the grants. Set them again to make the
-- rules clear.
revoke all on function public.respond_friend_request(uuid, boolean) from public, anon;
revoke all on function public.start_crew_session(text, timestamptz, uuid[], text, boolean, timestamptz, int, text, uuid)
  from public, anon;
revoke all on function public.end_crew_session(text, text, timestamptz, timestamptz) from public, anon;
revoke all on function public.attach_alert_photo(text) from public, anon;
revoke all on function public.react_to_alert(uuid, text) from public, anon;
revoke all on function public.emergency_exits_left() from public, anon;
revoke all on function public.request_exit(text, text, text) from public, anon;
revoke all on function public.respond_exit_request(uuid, text) from public, anon;
revoke all on function public.withdraw_exit_request(uuid) from public, anon;
revoke all on function public.exit_request_status(uuid) from public, anon;
revoke all on function public.pause_crew_session(text) from public, anon;
revoke all on function public.resume_crew_session(text) from public, anon;
revoke all on function public.my_crew_streaks() from public, anon;
revoke all on function public.crew_activity() from public, anon;
revoke all on function public.social_badge_counts() from public, anon;
revoke all on function public.mark_alerts_seen() from public, anon;
revoke all on function public.my_stake_pledges() from public, anon;
revoke all on function public.mark_stake_paid(uuid) from public, anon;
revoke all on function public.confirm_stake_paid(uuid) from public, anon;
revoke all on function public.forgive_stake(uuid) from public, anon;
revoke all on function public.delete_my_account() from public, anon;

grant execute on function public.respond_friend_request(uuid, boolean) to authenticated;
grant execute on function public.start_crew_session(text, timestamptz, uuid[], text, boolean, timestamptz, int, text, uuid)
  to authenticated;
grant execute on function public.end_crew_session(text, text, timestamptz, timestamptz) to authenticated;
grant execute on function public.attach_alert_photo(text) to authenticated;
grant execute on function public.react_to_alert(uuid, text) to authenticated;
grant execute on function public.emergency_exits_left() to authenticated;
grant execute on function public.request_exit(text, text, text) to authenticated;
grant execute on function public.respond_exit_request(uuid, text) to authenticated;
grant execute on function public.withdraw_exit_request(uuid) to authenticated;
grant execute on function public.exit_request_status(uuid) to authenticated;
grant execute on function public.pause_crew_session(text) to authenticated;
grant execute on function public.resume_crew_session(text) to authenticated;
grant execute on function public.my_crew_streaks() to authenticated;
grant execute on function public.crew_activity() to authenticated;
grant execute on function public.social_badge_counts() to authenticated;
grant execute on function public.mark_alerts_seen() to authenticated;
grant execute on function public.my_stake_pledges() to authenticated;
grant execute on function public.mark_stake_paid(uuid) to authenticated;
grant execute on function public.confirm_stake_paid(uuid) to authenticated;
grant execute on function public.forgive_stake(uuid) to authenticated;
grant execute on function public.delete_my_account() to authenticated;

-- ---------------------------------------------------------------------------
-- Schedule
-- ---------------------------------------------------------------------------

-- A second run of this migration replaces each job.
select cron.unschedule(jobid) from cron.job where jobname = 'flush_push_outbox';
select cron.schedule('flush_push_outbox', '* * * * *', $$select public.flush_push_outbox()$$);

select cron.unschedule(jobid) from cron.job where jobname = 'resume_paused_crew_sessions';
select cron.schedule('resume_paused_crew_sessions', '* * * * *', $$select public.resume_paused_crew_sessions()$$);

select cron.unschedule(jobid) from cron.job where jobname = 'expire_exit_requests';
select cron.schedule('expire_exit_requests', '* * * * *', $$select public.expire_exit_requests()$$);

select cron.unschedule(jobid) from cron.job where jobname = 'expire_clown_photos';
select cron.schedule('expire_clown_photos', '*/15 * * * *', $$select public.expire_clown_photos()$$);
