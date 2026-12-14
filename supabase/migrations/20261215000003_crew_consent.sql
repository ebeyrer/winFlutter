-- Migration: crew consent
--
-- Contract: docs/CREW_V2_SPEC.md (R21 to R25).
-- A multi-user simulation found that friends were put on crews and made
-- stake referees without being asked. This file adds consent:
--
-- 1. Crew membership is an RSVP (R21). crew_members.status is 'invited',
--    'in' or 'declined'. start_crew_session adds each friend as 'invited'.
--    Only 'in' members can answer exit requests, read and react to the quit
--    alert, and get streak days or streak breaks. answer_crew_invite says
--    yes or no; leave_crew leaves an open session.
-- 2. The referee must accept before the stake is live (R22).
--    crew_sessions.stake_status is 'pending' until the referee answers.
--    A no, no answer within 10 minutes, or a referee who leaves turns the
--    stake off ('declined' or 'expired'); the owner gets a stake_off push.
--    An early exit makes a pledge only for a 'live' stake. A pledge that
--    nobody acts on for 14 days closes itself (R23).
-- 3. Per-friend settings (R24): mute, "only tell me if they quit" and
--    "never make me referee". social_push_recipients applies them.
-- 4. Escalation level 3 (R25) reaches only friends who turned on "tell me
--    when friends struggle" (social_settings, off by default).
--
-- end_crew_session (20261215000001_crew_integrity.sql) is not replaced:
-- triggers turn the stake on or off around it, and apply_crew_streaks
-- picks the 'in' members.
--
-- Push recipients: social_push_recipients(type, ref) is the one place that
-- picks who gets a social push. The social_push Edge Function must call it
-- instead of reading crew_members and friendships itself.

-- ---------------------------------------------------------------------------
-- Columns
-- ---------------------------------------------------------------------------

-- Existing rows are 'in': those people were on the crew before consent.
alter table public.crew_members
  add column if not exists status text not null default 'in',
  add column if not exists responded_at timestamptz,
  add column if not exists left_at timestamptz;

alter table public.crew_members
  alter column status set default 'invited';

alter table public.crew_members
  drop constraint if exists crew_members_status_check;
alter table public.crew_members
  add constraint crew_members_status_check
  check (status in ('invited', 'in', 'declined'));

create index if not exists crew_members_member_status_idx
  on public.crew_members (member_id, status);

-- null: no stake. pending: the referee has not answered. live: the referee
-- said yes. declined: the referee said no or left. expired: no answer in
-- 10 minutes.
alter table public.crew_sessions
  add column if not exists stake_status text,
  add column if not exists stake_answer_by timestamptz;

alter table public.crew_sessions
  drop constraint if exists crew_sessions_stake_status_check;
alter table public.crew_sessions
  add constraint crew_sessions_stake_status_check
  check (stake_status is null or stake_status in ('pending', 'live', 'declined', 'expired'));

-- Stakes from before consent stay as they were.
update public.crew_sessions
set stake_status = 'live'
where stake_referee_id is not null
  and stake_status is null;

create index if not exists crew_sessions_stake_pending_idx
  on public.crew_sessions (stake_answer_by)
  where stake_status = 'pending';

-- True: the pledge closed itself after 14 days with no action (R23).
alter table public.stake_pledges
  add column if not exists auto_closed boolean not null default false;

-- ---------------------------------------------------------------------------
-- New tables
-- ---------------------------------------------------------------------------

-- R24. The settings of user_id about one friend (friend_id). No row: all off.
create table if not exists public.friend_settings (
  user_id uuid not null references auth.users (id) on delete cascade,
  friend_id uuid not null references auth.users (id) on delete cascade,
  -- No social push from this friend.
  muted boolean not null default false,
  -- Only quit pushes from this friend (no invites, reactions or answers).
  quit_only boolean not null default false,
  -- This friend cannot pick me as the referee of a stake.
  never_referee boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, friend_id),
  constraint friend_settings_not_self check (user_id <> friend_id)
);

create index if not exists friend_settings_friend_idx
  on public.friend_settings (friend_id) where never_referee;

-- R25. Settings of the user that are not about one friend. No row: all off.
create table if not exists public.social_settings (
  user_id uuid primary key references auth.users (id) on delete cascade,
  -- Level 3 quit alerts of friends who are not my crew (R14, R25).
  notify_friend_struggles boolean not null default false,
  updated_at timestamptz not null default now()
);

alter table public.friend_settings enable row level security;
alter table public.social_settings enable row level security;
revoke all on table public.friend_settings from anon, authenticated;
revoke all on table public.social_settings from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- RLS of crew_sessions and crew_members: invited and 'in' members can read
-- the session. A declined member cannot. A block hides it, as before.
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
      and m.status <> 'declined'
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = s.owner_id and b.blocked_id = m.member_id)
           or (b.blocker_id = m.member_id and b.blocked_id = s.owner_id)
      )
  );
$$;

-- Same as 20261215000001_crew_integrity.sql. Change: only 'in' members.
-- Exit requests (answer, status, badge) use it.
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
      and m.status = 'in'
      and public.are_friends(s.owner_id, m.member_id)
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = s.owner_id and b.blocked_id = m.member_id)
           or (b.blocker_id = m.member_id and b.blocked_id = s.owner_id)
      )
  );
$$;

revoke all on function public.is_session_crew(text, uuid) from public, anon, authenticated;

-- RLS of quit_alerts: the caller is an 'in' member of the session.
create or replace function public.is_crew_in(p_session_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
    and public.is_session_crew(p_session_id, auth.uid());
$$;

revoke all on function public.is_crew_in(text) from public, anon;
grant execute on function public.is_crew_in(text) to authenticated;

-- True if p_user turned on "tell me when friends struggle" (R25).
create or replace function public.wants_friend_struggles(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select s.notify_friend_struggles
    from public.social_settings s
    where s.user_id = p_user
  ), false);
$$;

revoke all on function public.wants_friend_struggles(uuid) from public, anon, authenticated;

-- RLS of quit_alerts: the caller opted in to level 3 alerts of friends.
create or replace function public.i_want_friend_struggles()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and public.wants_friend_struggles(auth.uid());
$$;

revoke all on function public.i_want_friend_struggles() from public, anon;
grant execute on function public.i_want_friend_struggles() to authenticated;

-- R24: may a push of p_type with actor p_actor go to p_recipient?
-- - muted: nothing from the actor.
-- - quit_only: only pushes about a quit (the quit alert, its photo, an exit
--   request and its close) and the stake pushes, which need an answer.
create or replace function public.social_push_allowed(
  p_recipient uuid,
  p_actor uuid,
  p_type text
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case
    when p_actor is null or p_recipient = p_actor then true
    else coalesce((
      select not fs.muted
        and (
          not fs.quit_only
          or p_type in ('quit_alert', 'photo_added', 'exit_request', 'exit_closed', 'stake_owed', 'stake_off')
        )
      from public.friend_settings fs
      where fs.user_id = p_recipient
        and fs.friend_id = p_actor
    ), true)
  end;
$$;

revoke all on function public.social_push_allowed(uuid, uuid, text) from public, anon, authenticated;

-- True if no block exists in either direction.
create or replace function public.no_block_between(p_a uuid, p_b uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select not exists (
    select 1
    from public.blocks b
    where (b.blocker_id = p_a and b.blocked_id = p_b)
       or (b.blocker_id = p_b and b.blocked_id = p_a)
  );
$$;

revoke all on function public.no_block_between(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Trigger: a new stake waits for the referee (R22)
-- ---------------------------------------------------------------------------

-- start_crew_session (20261213000001_crew_v2.sql) checks the stake and
-- inserts the session. This trigger then:
-- - refuses a referee who said "never make me referee" for the owner
--   (referee_not_allowed);
-- - sets stake_status = 'pending' and stake_answer_by = start + 10 minutes
--   (or the planned end, if sooner).
create or replace function public.crew_sessions_stake_consent()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.stake_referee_id is null then
    new.stake_status := null;
    new.stake_answer_by := null;
    return new;
  end if;

  if exists (
    select 1
    from public.friend_settings fs
    where fs.user_id = new.stake_referee_id
      and fs.friend_id = new.owner_id
      and fs.never_referee
  ) then
    raise exception 'referee_not_allowed' using errcode = '42501';
  end if;

  new.stake_status := 'pending';
  new.stake_answer_by := least(new.started_at + interval '10 minutes', new.planned_end_at);
  return new;
end;
$$;

revoke all on function public.crew_sessions_stake_consent() from public, anon, authenticated;

drop trigger if exists crew_sessions_stake_consent on public.crew_sessions;
create trigger crew_sessions_stake_consent
before insert on public.crew_sessions
for each row execute function public.crew_sessions_stake_consent();

-- ---------------------------------------------------------------------------
-- Trigger: a pledge only for a live stake (R22)
-- ---------------------------------------------------------------------------

-- end_crew_session inserts a pledge on an early exit when the session has a
-- stake. The pledge is skipped (no row, no stake_owed push) unless the
-- referee accepted the stake.
create or replace function public.stake_pledges_need_live_stake()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1
    from public.crew_sessions s
    where s.session_id = new.session_id
      and s.stake_status = 'live'
  ) then
    return null;
  end if;
  return new;
end;
$$;

revoke all on function public.stake_pledges_need_live_stake() from public, anon, authenticated;

drop trigger if exists stake_pledges_need_live_stake on public.stake_pledges;
create trigger stake_pledges_need_live_stake
before insert on public.stake_pledges
for each row execute function public.stake_pledges_need_live_stake();

-- ---------------------------------------------------------------------------
-- Trigger: tell the owner when the stake is off (R22)
-- ---------------------------------------------------------------------------

create or replace function public.social_push_stake_off_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if old.stake_status in ('pending', 'live')
    and new.stake_status in ('declined', 'expired')
    and new.ended_at is null
  then
    perform public.notify_social_push('stake_off', new.session_id);
  end if;
  return new;
exception when others then
  return new;
end;
$$;

revoke all on function public.social_push_stake_off_trigger() from public, anon, authenticated;

drop trigger if exists crew_sessions_stake_off_push on public.crew_sessions;
create trigger crew_sessions_stake_off_push
after update of stake_status on public.crew_sessions
for each row execute function public.social_push_stake_off_trigger();

-- ---------------------------------------------------------------------------
-- RPC: answer_crew_invite (R21, R22)
-- ---------------------------------------------------------------------------

-- The caller answers the invite to an open session.
-- - p_in false: 'declined'. A referee who says no also turns the stake off.
-- - p_in true: 'in'. For the referee of a pending stake, p_referee true
--   makes the stake live and false turns it off; null leaves the question
--   open (the 10 minute window still runs).
-- A member can change the answer while the session is open.
-- Returns {session_id, status, is_referee, stake_status}.
create or replace function public.answer_crew_invite(
  p_session_id text,
  p_in boolean,
  p_referee boolean default null
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_session public.crew_sessions;
  v_member public.crew_members;
  v_is_referee boolean;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_in is null then
    raise exception 'invalid_argument' using errcode = '22023';
  end if;

  select * into v_session
  from public.crew_sessions
  where session_id = p_session_id
  for update;

  if not found then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  select * into v_member
  from public.crew_members
  where session_id = p_session_id
    and member_id = v_me
  for update;

  -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
  if not found
    or not public.are_friends(v_session.owner_id, v_me)
    or not public.no_block_between(v_session.owner_id, v_me)
  then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if v_session.ended_at is not null or v_session.planned_end_at <= now() then
    raise exception 'session_ended' using errcode = '22023';
  end if;

  v_is_referee := v_session.stake_referee_id = v_me;

  if p_referee is not null and not v_is_referee then
    raise exception 'not_referee' using errcode = '22023';
  end if;

  -- The job may not have run yet.
  if v_session.stake_status = 'pending' and now() >= v_session.stake_answer_by then
    v_session.stake_status := 'expired';
  end if;

  update public.crew_members
  set status = case when p_in then 'in' else 'declined' end,
      responded_at = now(),
      left_at = case when not p_in and v_member.status = 'in' then now() end
  where session_id = p_session_id
    and member_id = v_me;

  if v_is_referee then
    if not p_in and v_session.stake_status in ('pending', 'live') then
      v_session.stake_status := 'declined';
    elsif p_in and v_session.stake_status = 'pending' and p_referee is not null then
      v_session.stake_status := case when p_referee then 'live' else 'declined' end;
    elsif p_in and v_session.stake_status = 'live' and p_referee is false then
      v_session.stake_status := 'declined';
    end if;
  end if;

  update public.crew_sessions
  set stake_status = v_session.stake_status
  where session_id = p_session_id
    and stake_status is distinct from v_session.stake_status;

  return json_build_object(
    'session_id', p_session_id,
    'status', case when p_in then 'in' else 'declined' end,
    'is_referee', coalesce(v_is_referee, false),
    'stake_status', v_session.stake_status
  );
end;
$$;

revoke all on function public.answer_crew_invite(text, boolean, boolean) from public, anon;
grant execute on function public.answer_crew_invite(text, boolean, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- RPC: leave_crew (R21)
-- ---------------------------------------------------------------------------

-- The caller leaves the crew of an open session (status 'declined',
-- left_at set). No alert, no streak change for anyone. A referee who
-- leaves turns the stake off.
create or replace function public.leave_crew(p_session_id text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_session public.crew_sessions;
  v_member public.crew_members;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_session
  from public.crew_sessions
  where session_id = p_session_id
  for update;

  if found then
    select * into v_member
    from public.crew_members
    where session_id = p_session_id
      and member_id = v_me
    for update;
  end if;

  if v_session.session_id is null or v_member.session_id is null then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if v_session.ended_at is not null then
    raise exception 'session_ended' using errcode = '22023';
  end if;

  if v_member.status = 'declined' then
    return;
  end if;

  update public.crew_members
  set status = 'declined',
      responded_at = now(),
      left_at = now()
  where session_id = p_session_id
    and member_id = v_me;

  if v_session.stake_referee_id = v_me and v_session.stake_status in ('pending', 'live') then
    update public.crew_sessions
    set stake_status = 'declined'
    where session_id = p_session_id;
  end if;
end;
$$;

revoke all on function public.leave_crew(text) from public, anon;
grant execute on function public.leave_crew(text) to authenticated;

-- ---------------------------------------------------------------------------
-- RPC: crew_rsvps (the owner sees the answers)
-- ---------------------------------------------------------------------------

-- Returns {session_id, stake_status, stake_answer_by, members: [{member_id,
-- username, display_name, status, is_referee, responded_at}]}.
create or replace function public.crew_rsvps(p_session_id text)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_session public.crew_sessions;
  v_stake text;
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

  v_stake := v_session.stake_status;
  if v_stake = 'pending' and now() >= v_session.stake_answer_by then
    v_stake := 'expired';
  end if;

  return json_build_object(
    'session_id', v_session.session_id,
    'stake_status', v_stake,
    'stake_answer_by', v_session.stake_answer_by,
    'members', coalesce((
      select json_agg(
        json_build_object(
          'member_id', m.member_id,
          'username', p.username::text,
          'display_name', p.display_name,
          'status', m.status,
          'is_referee', m.member_id = v_session.stake_referee_id,
          'responded_at', m.responded_at
        )
        order by p.username
      )
      from public.crew_members m
      join public.profiles p on p.user_id = m.member_id
      where m.session_id = v_session.session_id
    ), '[]'::json)
  );
end;
$$;

revoke all on function public.crew_rsvps(text) from public, anon;
grant execute on function public.crew_rsvps(text) to authenticated;

-- ---------------------------------------------------------------------------
-- RPC: my_crew_invites (open questions for the caller)
-- ---------------------------------------------------------------------------

-- Open sessions of friends where the caller is invited, or is the referee
-- of a stake that waits for an answer.
create or replace function public.my_crew_invites()
returns table (
  session_id text,
  owner_id uuid,
  username text,
  display_name text,
  started_at timestamptz,
  planned_end_at timestamptz,
  task_title text,
  status text,
  is_referee boolean,
  stake_cents int,
  stake_charity text,
  stake_status text,
  stake_answer_by timestamptz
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
      m.status,
      s.stake_referee_id is not distinct from v_me,
      case when s.stake_referee_id = v_me then s.stake_cents end,
      case when s.stake_referee_id = v_me then s.stake_charity end,
      case
        when s.stake_referee_id is distinct from v_me then null
        when s.stake_status = 'pending' and now() >= s.stake_answer_by then 'expired'
        else s.stake_status
      end,
      case when s.stake_referee_id = v_me then s.stake_answer_by end
    from public.crew_members m
    join public.crew_sessions s on s.session_id = m.session_id
    join public.profiles p on p.user_id = s.owner_id
    where m.member_id = v_me
      and s.ended_at is null
      and s.planned_end_at > now()
      and (
        m.status = 'invited'
        or (
          m.status = 'in'
          and s.stake_referee_id = v_me
          and s.stake_status = 'pending'
          and now() < s.stake_answer_by
        )
      )
      -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
      and public.are_friends(v_me, s.owner_id)
      and public.no_block_between(v_me, s.owner_id)
    order by s.started_at desc;
end;
$$;

revoke all on function public.my_crew_invites() from public, anon;
grant execute on function public.my_crew_invites() to authenticated;

-- ---------------------------------------------------------------------------
-- RPCs: per-friend settings (R24)
-- ---------------------------------------------------------------------------

create or replace function public.my_friend_settings()
returns table (
  friend_id uuid,
  muted boolean,
  quit_only boolean,
  never_referee boolean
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
    select fs.friend_id, fs.muted, fs.quit_only, fs.never_referee
    from public.friend_settings fs
    where fs.user_id = v_me;
end;
$$;

-- Sets all three settings about one accepted friend. All false deletes the row.
create or replace function public.set_friend_settings(
  p_friend uuid,
  p_muted boolean,
  p_quit_only boolean,
  p_never_referee boolean
)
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

  if p_friend is null or p_friend = v_me
    or p_muted is null or p_quit_only is null or p_never_referee is null
  then
    raise exception 'invalid_argument' using errcode = '22023';
  end if;

  -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
  if not public.are_friends(v_me, p_friend) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if not (p_muted or p_quit_only or p_never_referee) then
    delete from public.friend_settings
    where user_id = v_me
      and friend_id = p_friend;
    return;
  end if;

  insert into public.friend_settings (user_id, friend_id, muted, quit_only, never_referee, updated_at)
  values (v_me, p_friend, p_muted, p_quit_only, p_never_referee, now())
  on conflict (user_id, friend_id) do update
    set muted = excluded.muted,
        quit_only = excluded.quit_only,
        never_referee = excluded.never_referee,
        updated_at = excluded.updated_at;
end;
$$;

-- My friends who said "never make me referee" about me. The crew picker
-- leaves them out of the referee list.
create or replace function public.referee_opt_outs()
returns setof uuid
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
    select fs.user_id
    from public.friend_settings fs
    where fs.friend_id = v_me
      and fs.never_referee
      and public.are_friends(v_me, fs.user_id);
end;
$$;

revoke all on function public.my_friend_settings() from public, anon;
revoke all on function public.set_friend_settings(uuid, boolean, boolean, boolean) from public, anon;
revoke all on function public.referee_opt_outs() from public, anon;
grant execute on function public.my_friend_settings() to authenticated;
grant execute on function public.set_friend_settings(uuid, boolean, boolean, boolean) to authenticated;
grant execute on function public.referee_opt_outs() to authenticated;

-- ---------------------------------------------------------------------------
-- RPCs: social settings (R25)
-- ---------------------------------------------------------------------------

-- Returns {notify_friend_struggles}.
create or replace function public.my_social_settings()
returns json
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

  return json_build_object(
    'notify_friend_struggles', public.wants_friend_struggles(v_me)
  );
end;
$$;

create or replace function public.set_notify_friend_struggles(p_value boolean)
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

  if p_value is null then
    raise exception 'invalid_argument' using errcode = '22023';
  end if;

  insert into public.social_settings (user_id, notify_friend_struggles, updated_at)
  values (v_me, p_value, now())
  on conflict (user_id) do update
    set notify_friend_struggles = excluded.notify_friend_struggles,
        updated_at = excluded.updated_at;
end;
$$;

revoke all on function public.my_social_settings() from public, anon;
revoke all on function public.set_notify_friend_struggles(boolean) from public, anon;
grant execute on function public.my_social_settings() to authenticated;
grant execute on function public.set_notify_friend_struggles(boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- Helper: apply_crew_streaks ('in' members only)
-- ---------------------------------------------------------------------------

-- Same as 20261215000001_crew_integrity.sql. Change: only members with
-- status 'in' get the day or the break. An invited or declined friend was
-- never part of the session.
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
      and m.status = 'in'
      and public.no_block_between(p_owner, m.member_id)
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
    and m.status = 'in'
    -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
    and public.are_friends(p_owner, m.member_id)
    and public.no_block_between(p_owner, m.member_id)
  on conflict (user_low, user_high) do update
    set current = case
          when public.crew_streaks.last_day = excluded.last_day - 1
            then public.crew_streaks.current + 1
          else 1
        end,
        best = greatest(
          public.crew_streaks.best,
          case
            when public.crew_streaks.last_day = excluded.last_day - 1
              then public.crew_streaks.current + 1
            else 1
          end
        ),
        last_day = excluded.last_day,
        broken_at = null,
        broken_by = null
    where public.crew_streaks.last_day is null
       or public.crew_streaks.last_day < excluded.last_day;
end;
$$;

revoke all on function public.apply_crew_streaks(text, uuid, timestamptz, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- RLS: quit_alerts ('in' crew; level 3 only for opted-in friends)
-- ---------------------------------------------------------------------------

drop policy if exists "quit_alerts_select_owner_member_or_friend" on public.quit_alerts;
create policy "quit_alerts_select_owner_member_or_friend"
on public.quit_alerts
for select
to authenticated
using (
  auth.uid() = owner_id
  or (kind <> 'lost_day' and public.is_crew_in(session_id))
  or (kind = 'lost_day' and public.is_unblocked_friend(owner_id))
  or (
    kind = 'early_exit'
    and escalation_level = 3
    and public.is_unblocked_friend(owner_id)
    and public.i_want_friend_struggles()
  )
);

-- ---------------------------------------------------------------------------
-- RPC: react_to_alert ('in' crew; level 3 only for opted-in friends)
-- ---------------------------------------------------------------------------

-- Same as 20261213000001_crew_v2.sql. Changes: a crew member must be 'in';
-- a friend can react to a level 3 alert only with notify_friend_struggles.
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
          and m.status = 'in'
      )
      -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
      and not (
        v_alert.kind = 'early_exit'
        and v_alert.escalation_level = 3
        and public.are_friends(v_me, v_alert.owner_id)
        and public.wants_friend_struggles(v_me)
      )
    )
    or (v_alert.kind = 'lost_day' and not public.are_friends(v_me, v_alert.owner_id))
    or not public.no_block_between(v_me, v_alert.owner_id)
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
-- RPC: crew_activity ('in' only)
-- ---------------------------------------------------------------------------

-- Same as 20261215000001_crew_integrity.sql. Change: only sessions where the
-- caller said "I'm in". Invites are in my_crew_invites.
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
    join public.crew_members m
      on m.session_id = s.session_id and m.member_id = v_me and m.status = 'in'
    join public.profiles p on p.user_id = s.owner_id
    where s.ended_at is null
      and s.planned_end_at > now()
      -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
      and public.are_friends(v_me, s.owner_id)
      and public.no_block_between(v_me, s.owner_id)
    order by s.planned_end_at;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: social_badge_counts (+ crew_invites)
-- ---------------------------------------------------------------------------

-- Same as 20261213000001_crew_v2.sql. Changes: alerts of a crew count only
-- for 'in' members; level 3 alerts of friends only with
-- notify_friend_struggles; a new key crew_invites (open invites and
-- referee questions, see my_crew_invites).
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
  v_invites int;
  v_struggles boolean;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  v_struggles := public.wants_friend_struggles(v_me);

  select s.alerts_seen_at into v_seen
  from public.social_seen s
  where s.user_id = v_me;

  select count(*)::int into v_requests
  from public.friendships f
  where f.addressee_id = v_me
    and f.status = 'pending'
    and public.no_block_between(v_me, f.requester_id);

  select count(*)::int into v_alerts
  from public.quit_alerts a
  where a.owner_id <> v_me
    and a.created_at > coalesce(v_seen, '-infinity'::timestamptz)
    and public.no_block_between(v_me, a.owner_id)
    and (
      (a.kind <> 'lost_day' and exists (
        select 1
        from public.crew_members m
        where m.session_id = a.session_id
          and m.member_id = v_me
          and m.status = 'in'
      ))
      or (a.kind = 'lost_day' and public.are_friends(v_me, a.owner_id))
      or (
        a.kind = 'early_exit' and a.escalation_level = 3
        and v_struggles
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

  select count(*)::int into v_invites
  from public.my_crew_invites();

  return json_build_object(
    'incoming_requests', v_requests,
    'unseen_alerts', v_alerts,
    'open_exit_requests', v_exits,
    'crew_invites', v_invites
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Push recipients (one place for all consent rules)
-- ---------------------------------------------------------------------------

-- Who gets the social push p_type for the row p_ref (the same "id" that the
-- social_push body carries). role: 'crew', 'referee', 'friend', 'owner' or
-- 'addressee'. Rules:
-- - Blocks in either direction remove a recipient.
-- - crew_started: invited members (the invite). The referee of a pending
--   stake has role 'referee'.
-- - quit_alert, photo_added: interrupted: nobody. lost_day: accepted
--   friends. Else 'in' members, plus at level 3 the accepted friends with
--   notify_friend_struggles (role 'friend').
-- - exit_request, exit_closed: 'in' members.
-- - exit_response: the owner. reaction: the alert owner.
-- - stake_owed: the referee (pledge still owed). stake_off: the owner.
-- - friend_request: the addressee. friend_accepted: the requester.
-- - social_push_allowed (mute, quit_only) applies to all of them. The
--   referee invite skips quit_only (it needs an answer in 10 minutes).
create or replace function public.social_push_recipients(p_type text, p_ref text)
returns table (recipient_id uuid, role text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_session public.crew_sessions;
  v_alert public.quit_alerts;
  v_request public.exit_requests;
  v_pledge public.stake_pledges;
  v_left text := split_part(coalesce(p_ref, ''), ':', 1);
  v_right text := split_part(coalesce(p_ref, ''), ':', 2);
  v_actor uuid;
begin
  if p_type = 'crew_started' then
    select * into v_session from public.crew_sessions where session_id = p_ref;
    if not found or v_session.ended_at is not null then
      return;
    end if;
    return query
      select m.member_id,
        case
          when m.member_id = v_session.stake_referee_id and v_session.stake_status = 'pending'
            then 'referee'
          else 'crew'
        end
      from public.crew_members m
      where m.session_id = v_session.session_id
        and m.status = 'invited'
        and public.are_friends(v_session.owner_id, m.member_id)
        and public.no_block_between(v_session.owner_id, m.member_id)
        and (
          public.social_push_allowed(m.member_id, v_session.owner_id, 'crew_started')
          or (
            m.member_id = v_session.stake_referee_id
            and v_session.stake_status = 'pending'
            and public.social_push_allowed(m.member_id, v_session.owner_id, 'stake_off')
          )
        );
    return;
  end if;

  if p_type in ('quit_alert', 'photo_added') then
    begin
      select * into v_alert from public.quit_alerts where id = p_ref::uuid;
    exception when invalid_text_representation then
      return;
    end;
    if not found or v_alert.kind = 'interrupted' then
      return;
    end if;

    if v_alert.kind = 'lost_day' then
      return query
        select f.friend_id, 'friend'::text
        from (
          select case when fr.requester_id = v_alert.owner_id then fr.addressee_id else fr.requester_id end as friend_id
          from public.friendships fr
          where fr.status = 'accepted'
            and (fr.requester_id = v_alert.owner_id or fr.addressee_id = v_alert.owner_id)
        ) f
        where public.no_block_between(v_alert.owner_id, f.friend_id)
          and public.social_push_allowed(f.friend_id, v_alert.owner_id, p_type);
      return;
    end if;

    return query
      with crew as (
        select m.member_id as id
        from public.crew_members m
        where m.session_id = v_alert.session_id
          and m.status = 'in'
          and m.member_id <> v_alert.owner_id
          and public.are_friends(v_alert.owner_id, m.member_id)
      ),
      struggling as (
        select case when fr.requester_id = v_alert.owner_id then fr.addressee_id else fr.requester_id end as id
        from public.friendships fr
        where v_alert.kind = 'early_exit'
          and v_alert.escalation_level >= 3
          and fr.status = 'accepted'
          and (fr.requester_id = v_alert.owner_id or fr.addressee_id = v_alert.owner_id)
      )
      select x.id, x.role
      from (
        select c.id, 'crew'::text as role from crew c
        union all
        select s.id, 'friend'::text
        from struggling s
        where public.wants_friend_struggles(s.id)
          and not exists (select 1 from crew c where c.id = s.id)
      ) x
      where public.no_block_between(v_alert.owner_id, x.id)
        and public.social_push_allowed(x.id, v_alert.owner_id, p_type);
    return;
  end if;

  if p_type in ('exit_request', 'exit_closed') then
    begin
      select * into v_request from public.exit_requests where id = p_ref::uuid;
    exception when invalid_text_representation then
      return;
    end;
    if not found then
      return;
    end if;
    return query
      select m.member_id, 'crew'::text
      from public.crew_members m
      where m.session_id = v_request.session_id
        and public.is_session_crew(v_request.session_id, m.member_id)
        and public.social_push_allowed(m.member_id, v_request.owner_id, p_type);
    return;
  end if;

  if p_type = 'exit_response' then
    begin
      select * into v_request from public.exit_requests where id = v_left::uuid;
      v_actor := v_right::uuid;
    exception when invalid_text_representation then
      return;
    end;
    if not found then
      return;
    end if;
    return query
      select v_request.owner_id, 'owner'::text
      where public.no_block_between(v_request.owner_id, v_actor)
        and public.social_push_allowed(v_request.owner_id, v_actor, p_type);
    return;
  end if;

  if p_type = 'reaction' then
    begin
      select * into v_alert from public.quit_alerts where id = v_left::uuid;
      v_actor := v_right::uuid;
    exception when invalid_text_representation then
      return;
    end;
    if not found then
      return;
    end if;
    return query
      select v_alert.owner_id, 'owner'::text
      where v_alert.owner_id <> v_actor
        and public.no_block_between(v_alert.owner_id, v_actor)
        and public.social_push_allowed(v_alert.owner_id, v_actor, p_type);
    return;
  end if;

  if p_type = 'stake_owed' then
    begin
      select * into v_pledge from public.stake_pledges where id = p_ref::uuid;
    exception when invalid_text_representation then
      return;
    end;
    if not found or v_pledge.status <> 'owed' then
      return;
    end if;
    return query
      select v_pledge.referee_id, 'referee'::text
      where public.no_block_between(v_pledge.owner_id, v_pledge.referee_id)
        and public.social_push_allowed(v_pledge.referee_id, v_pledge.owner_id, p_type);
    return;
  end if;

  if p_type = 'stake_off' then
    select * into v_session from public.crew_sessions where session_id = p_ref;
    if not found
      or v_session.ended_at is not null
      or v_session.stake_status not in ('declined', 'expired')
    then
      return;
    end if;
    return query
      select v_session.owner_id, 'owner'::text
      where v_session.stake_referee_id is null
         or (
           public.no_block_between(v_session.owner_id, v_session.stake_referee_id)
           and public.social_push_allowed(v_session.owner_id, v_session.stake_referee_id, p_type)
         );
    return;
  end if;

  if p_type = 'friend_request' then
    begin
      return query
        select e.addressee_id, 'addressee'::text
        from public.friend_request_events e
        where e.id = p_ref::uuid
          and public.no_block_between(e.requester_id, e.addressee_id);
    exception when invalid_text_representation then
      return;
    end;
    return;
  end if;

  if p_type = 'friend_accepted' then
    begin
      return query
        select e.requester_id, 'addressee'::text
        from public.friend_accept_events e
        where e.id = p_ref::uuid
          and public.no_block_between(e.requester_id, e.addressee_id);
    exception when invalid_text_representation then
      return;
    end;
    return;
  end if;

  return;
end;
$$;

revoke all on function public.social_push_recipients(text, text) from public, anon, authenticated;
grant execute on function public.social_push_recipients(text, text) to service_role;

-- ---------------------------------------------------------------------------
-- Jobs (pg_cron)
-- ---------------------------------------------------------------------------

-- R22: a stake with no referee answer 10 minutes after the start is off.
-- The update fires the stake_off push to the owner (open sessions only).
create or replace function public.expire_stake_invites(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count int;
begin
  update public.crew_sessions
  set stake_status = 'expired'
  where stake_status = 'pending'
    and stake_answer_by <= coalesce(p_now, now());
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- R23: a pledge that nobody acts on for 14 days closes itself.
-- owed -> forgiven (the referee never answered).
-- paid_claimed -> confirmed (the owner said it is paid; honor system).
create or replace function public.close_stale_pledges(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_count int;
begin
  update public.stake_pledges
  set status = case when status = 'owed' then 'forgiven' else 'confirmed' end,
      auto_closed = true,
      updated_at = v_now
  where status in ('owed', 'paid_claimed')
    and updated_at <= v_now - interval '14 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.expire_stake_invites(timestamptz) from public, anon, authenticated;
revoke all on function public.close_stale_pledges(timestamptz) from public, anon, authenticated;

-- A second run of this migration replaces each job.
select cron.unschedule(jobid) from cron.job where jobname = 'expire_stake_invites';
select cron.schedule('expire_stake_invites', '* * * * *', $$select public.expire_stake_invites()$$);

select cron.unschedule(jobid) from cron.job where jobname = 'close_stale_pledges';
select cron.schedule('close_stale_pledges', '17 * * * *', $$select public.close_stale_pledges()$$);
