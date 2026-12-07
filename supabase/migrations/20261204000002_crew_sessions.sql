-- Migration: Crew sessions, quit alerts, reactions and the went-dark job (v1)
--
-- Purpose:
-- - Keep each focus session that has a crew (crew_sessions, crew_members).
-- - Record one quit alert for each session that ends early or goes dark (quit_alerts).
-- - Let each crew member send one reaction for each alert (reactions).
-- - Find sessions with no heartbeat for 15 minutes before the planned end
--   (detect_went_dark). This migration does not schedule the function.
--   See the section "Schedule" at the end of this file.
--   A later migration adds triggers on quit_alerts and reactions for the push.
--
-- Security:
-- - The owner and the crew members read crew_sessions, crew_members and quit_alerts.
-- - The alert owner and the reactor read reactions.
-- - A block in either direction between a member and the owner hides the
--   session, the crew rows and the alert from that member.
-- - Clients write only through the RPCs below. Only postgres (pg_cron) runs detect_went_dark.
--
-- Apply with Supabase CLI:
--   supabase db push

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table if not exists public.crew_sessions (
  -- The app makes the session id. It is the same id as the local focus session.
  session_id text primary key,
  owner_id uuid not null references auth.users (id) on delete cascade,
  planned_end_at timestamptz not null,
  task_title text,
  hide_task_name boolean not null default false,
  started_at timestamptz not null default now(),
  last_heartbeat_at timestamptz not null default now(),
  ended_at timestamptz,
  end_reason text check (end_reason in ('completed', 'early_exit')),
  -- The foreign key for alert_id is below, after quit_alerts.
  alert_id uuid,
  constraint crew_sessions_session_id_not_empty check (char_length(session_id) > 0),
  constraint crew_sessions_hidden_task_is_null check (not hide_task_name or task_title is null)
);

create index if not exists crew_sessions_owner_id_idx on public.crew_sessions (owner_id);
-- detect_went_dark reads only the open sessions with no alert.
create index if not exists crew_sessions_open_heartbeat_idx
  on public.crew_sessions (last_heartbeat_at)
  where ended_at is null and alert_id is null;

create table if not exists public.crew_members (
  session_id text not null references public.crew_sessions (session_id) on delete cascade,
  member_id uuid not null references auth.users (id) on delete cascade,
  primary key (session_id, member_id)
);

create index if not exists crew_members_member_id_idx on public.crew_members (member_id);

create table if not exists public.quit_alerts (
  id uuid primary key default gen_random_uuid(),
  session_id text not null references public.crew_sessions (session_id) on delete cascade,
  owner_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('early_exit', 'went_dark')),
  -- Null for went_dark.
  minutes_left int check (minutes_left >= 0),
  minutes_in int not null check (minutes_in >= 0),
  -- A copy of crew_sessions.task_title. Null when the task is hidden.
  task_title text,
  created_at timestamptz not null default now(),
  -- One alert for each session.
  constraint quit_alerts_session_id_key unique (session_id)
);

create index if not exists quit_alerts_owner_id_idx on public.quit_alerts (owner_id);

alter table public.crew_sessions
  drop constraint if exists crew_sessions_alert_id_fkey;
alter table public.crew_sessions
  add constraint crew_sessions_alert_id_fkey
  foreign key (alert_id) references public.quit_alerts (id) on delete set null;

create table if not exists public.reactions (
  alert_id uuid not null references public.quit_alerts (id) on delete cascade,
  reactor_id uuid not null references auth.users (id) on delete cascade,
  reaction_key text not null check (
    reaction_key in ('clown', 'sad_trophy', 'weak', 'facepalm', 'snail', 'yawn', 'skull', 'try_again')
  ),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (alert_id, reactor_id)
);

create index if not exists reactions_reactor_id_idx on public.reactions (reactor_id);

-- ---------------------------------------------------------------------------
-- Helpers for RLS
-- ---------------------------------------------------------------------------

-- Security definer: the policies on crew_sessions and crew_members read each
-- other. These helpers read the tables without RLS, thus no recursion occurs.
-- Each helper checks only the caller (auth.uid()). Thus a client cannot learn
-- the crews of other users.
create or replace function public.is_crew_session_owner(p_session_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.crew_sessions s
    where s.session_id = p_session_id
      and s.owner_id = auth.uid()
  );
$$;

-- True only if the caller is a crew member of the session and no block exists
-- in either direction between the caller and the session owner.
-- Thus a block hides the session, the crew rows and the alert from the member.
create or replace function public.is_crew_member(p_session_id text)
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
      and m.member_id = auth.uid()
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = s.owner_id and b.blocked_id = m.member_id)
           or (b.blocker_id = m.member_id and b.blocked_id = s.owner_id)
      )
  );
$$;

-- ---------------------------------------------------------------------------
-- Privileges and RLS
-- ---------------------------------------------------------------------------

alter table public.crew_sessions enable row level security;
alter table public.crew_members enable row level security;
alter table public.quit_alerts enable row level security;
alter table public.reactions enable row level security;

-- The default privileges of Supabase give all table privileges to anon and
-- authenticated. Remove them, then give back only select.
revoke all on table public.crew_sessions from anon, authenticated;
revoke all on table public.crew_members from anon, authenticated;
revoke all on table public.quit_alerts from anon, authenticated;
revoke all on table public.reactions from anon, authenticated;

grant select on table public.crew_sessions to authenticated;
grant select on table public.crew_members to authenticated;
grant select on table public.quit_alerts to authenticated;
grant select on table public.reactions to authenticated;

drop policy if exists "crew_sessions_select_owner_or_member" on public.crew_sessions;
create policy "crew_sessions_select_owner_or_member"
on public.crew_sessions
for select
to authenticated
using (auth.uid() = owner_id or public.is_crew_member(session_id));

-- Each member sees the full crew of the session.
drop policy if exists "crew_members_select_owner_or_member" on public.crew_members;
create policy "crew_members_select_owner_or_member"
on public.crew_members
for select
to authenticated
using (public.is_crew_session_owner(session_id) or public.is_crew_member(session_id));

drop policy if exists "quit_alerts_select_owner_or_member" on public.quit_alerts;
create policy "quit_alerts_select_owner_or_member"
on public.quit_alerts
for select
to authenticated
using (auth.uid() = owner_id or public.is_crew_member(session_id));

-- The subquery uses the RLS of quit_alerts. That policy does not read reactions.
drop policy if exists "reactions_select_owner_or_reactor" on public.reactions;
create policy "reactions_select_owner_or_reactor"
on public.reactions
for select
to authenticated
using (
  auth.uid() = reactor_id
  or exists (
    select 1
    from public.quit_alerts a
    where a.id = reactions.alert_id
      and a.owner_id = auth.uid()
  )
);

-- ---------------------------------------------------------------------------
-- RPC: start_crew_session
-- ---------------------------------------------------------------------------

-- The caller is the owner. Each member must be an accepted friend, with no
-- block in either direction. The function removes duplicate members.
-- A second call with the same session id by the same owner returns the stored
-- row and changes nothing. Thus a retry from the app is safe.
create or replace function public.start_crew_session(
  p_session_id text,
  p_planned_end_at timestamptz,
  p_member_ids uuid[],
  p_task_title text,
  p_hide_task_name boolean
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

  if p_planned_end_at is null or p_planned_end_at <= now() then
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

  if p_hide_task_name then
    v_task_title := null;
  else
    v_task_title := nullif(trim(coalesce(p_task_title, '')), '');
  end if;

  insert into public.crew_sessions (
    session_id, owner_id, planned_end_at, task_title, hide_task_name, started_at, last_heartbeat_at
  )
  values (p_session_id, v_me, p_planned_end_at, v_task_title, p_hide_task_name, now(), now())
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
-- RPC: crew_session_heartbeat
-- ---------------------------------------------------------------------------

-- Only the owner can send a heartbeat. A heartbeat for an ended session does nothing.
create or replace function public.crew_session_heartbeat(p_session_id text)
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
    from public.crew_sessions
    where session_id = p_session_id
      and owner_id = v_me
  ) then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;

  update public.crew_sessions
  set last_heartbeat_at = now()
  where session_id = p_session_id
    and owner_id = v_me
    and ended_at is null;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: end_crew_session
-- ---------------------------------------------------------------------------

-- Rules:
-- - Only the owner can end the session. A second end returns null and changes nothing.
-- - A 'completed' end more than 60 seconds before planned_end_at is an early_exit.
-- - An early_exit makes an alert only if the session has no alert yet
--   (for example, no went_dark alert).
-- - minutes_left = ceil of the minutes from now() to planned_end_at (min 0).
-- - minutes_in = whole minutes from started_at to now().
-- Returns the new alert, or null if the function made no alert.
create or replace function public.end_crew_session(p_session_id text, p_reason text)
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
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if v_reason is null or v_reason not in ('completed', 'early_exit') then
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

  if v_reason = 'completed' and v_end < v_session.planned_end_at - interval '60 seconds' then
    v_reason := 'early_exit';
  end if;

  if v_reason = 'early_exit' and v_session.alert_id is null then
    insert into public.quit_alerts (session_id, owner_id, kind, minutes_left, minutes_in, task_title)
    values (
      v_session.session_id,
      v_session.owner_id,
      'early_exit',
      greatest(0, ceil(extract(epoch from (v_session.planned_end_at - v_end)) / 60))::int,
      greatest(0, floor(extract(epoch from (v_end - v_session.started_at)) / 60))::int,
      v_session.task_title
    )
    returning * into v_alert;
    v_made_alert := true;
  end if;

  update public.crew_sessions
  set ended_at = v_end,
      end_reason = v_reason,
      alert_id = case when v_made_alert then v_alert.id else alert_id end
  where session_id = v_session.session_id;

  if not v_made_alert then
    return null;
  end if;

  return v_alert;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: react_to_alert
-- ---------------------------------------------------------------------------

-- The caller must be a crew member of the alert session, with no block in
-- either direction between the caller and the alert owner.
-- One reaction for each member and alert. A new key replaces the old key.
-- The same key again changes nothing. Thus no second push goes out.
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
    or not exists (
      select 1
      from public.crew_members m
      where m.session_id = v_alert.session_id
        and m.member_id = v_me
    )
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
-- Job: detect_went_dark
-- ---------------------------------------------------------------------------

-- Make a went_dark alert for each open session with no alert, when the last
-- heartbeat is 15 minutes old or more, and the 15 minutes end at or before
-- planned_end_at. A gap after the planned end makes no alert.
-- The scan ignores sessions with a planned end more than 1 day before p_now.
-- Thus the job does not read old abandoned sessions again and again.
-- The function sets alert_id and leaves ended_at null. Thus a later
-- end_crew_session ends the session and makes no second alert.
-- minutes_in = whole minutes from started_at to last_heartbeat_at.
-- Returns the number of alerts that the function made.
create or replace function public.detect_went_dark(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_session public.crew_sessions;
  v_alert_id uuid;
  v_count int := 0;
begin
  for v_session in
    select *
    from public.crew_sessions s
    where s.ended_at is null
      and s.alert_id is null
      and v_now >= s.last_heartbeat_at + interval '15 minutes'
      and s.last_heartbeat_at + interval '15 minutes' <= s.planned_end_at
      and s.planned_end_at > v_now - interval '1 day'
    for update skip locked
  loop
    insert into public.quit_alerts (session_id, owner_id, kind, minutes_left, minutes_in, task_title)
    values (
      v_session.session_id,
      v_session.owner_id,
      'went_dark',
      null,
      greatest(0, floor(extract(epoch from (v_session.last_heartbeat_at - v_session.started_at)) / 60))::int,
      v_session.task_title
    )
    returning id into v_alert_id;

    update public.crew_sessions
    set alert_id = v_alert_id
    where session_id = v_session.session_id;

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- Function privileges
-- ---------------------------------------------------------------------------

-- The default privileges of Supabase give execute to anon and authenticated. Remove it.
revoke all on function public.is_crew_session_owner(text) from public, anon;
revoke all on function public.is_crew_member(text) from public, anon;
revoke all on function public.start_crew_session(text, timestamptz, uuid[], text, boolean) from public, anon;
revoke all on function public.crew_session_heartbeat(text) from public, anon;
revoke all on function public.end_crew_session(text, text) from public, anon;
revoke all on function public.react_to_alert(uuid, text) from public, anon;
-- Only postgres (pg_cron) runs detect_went_dark.
revoke all on function public.detect_went_dark(timestamptz) from public, anon, authenticated;

-- The RLS policies call the two helpers as the caller. Thus authenticated needs execute.
grant execute on function public.is_crew_session_owner(text) to authenticated;
grant execute on function public.is_crew_member(text) to authenticated;
grant execute on function public.start_crew_session(text, timestamptz, uuid[], text, boolean) to authenticated;
grant execute on function public.crew_session_heartbeat(text) to authenticated;
grant execute on function public.end_crew_session(text, text) to authenticated;
grant execute on function public.react_to_alert(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Schedule: detect_went_dark is OFF
-- ---------------------------------------------------------------------------

-- This migration does not schedule detect_went_dark.
-- Reason: the heartbeat is a foreground timer in the app. iOS suspends the app
-- soon after the phone locks, which is the normal state in a focus session.
-- Thus a schedule sends a false "went dark" alert for almost every session.
-- When the owner has a reliable signal, turn the job on with this statement
-- (it needs the pg_cron extension):
--   select cron.schedule('detect_went_dark', '* * * * *', $$select public.detect_went_dark()$$);
