-- Migration: Social fixes (v1)
--
-- Purpose:
-- - Let the requester cancel a request that the addressee declined.
--   The row stays (it holds the 7-day push rule), but the requester no longer
--   sees it (friendships.requester_cancelled).
-- - Correct the clock of the device. The app sends its own time
--   (p_client_now). The server adds the difference to each time from the app.
--   Thus a fast or slow device clock does not make a false quit alert.
-- - Use the real end time of a session. The app sends the time of the end
--   (p_ended_at). Thus an end that the app sends later (for example, after
--   a time with no network) gets the correct minutes.
--
-- Notes:
-- - The server trusts the times from the app, as it trusts the end reason.
--   It keeps each end time between started_at and now().
-- - The new parameters have defaults. Thus the old calls with fewer
--   arguments still work.
--
-- Apply with Supabase CLI:
--   supabase db push

alter table public.friendships
  add column if not exists requester_cancelled boolean not null default false;

-- ---------------------------------------------------------------------------
-- RPC: send_friend_request (a new request clears requester_cancelled)
-- ---------------------------------------------------------------------------

create or replace function public.send_friend_request(p_addressee uuid)
returns public.friendships
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.friendships;
  v_notify boolean := false;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_addressee is null or p_addressee = v_me then
    raise exception 'invalid_target' using errcode = '22023';
  end if;

  if not exists (select 1 from public.profiles where user_id = v_me) then
    raise exception 'profile_required' using errcode = 'P0002';
  end if;

  if not exists (select 1 from public.profiles where user_id = p_addressee) then
    raise exception 'profile_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1
    from public.blocks b
    where (b.blocker_id = v_me and b.blocked_id = p_addressee)
       or (b.blocker_id = p_addressee and b.blocked_id = v_me)
  ) then
    raise exception 'request_not_allowed' using errcode = '42501';
  end if;

  select * into v_row
  from public.friendships f
  where least(f.requester_id, f.addressee_id) = least(v_me, p_addressee)
    and greatest(f.requester_id, f.addressee_id) = greatest(v_me, p_addressee)
  for update;

  if not found then
    insert into public.friendships (requester_id, addressee_id, status)
    values (v_me, p_addressee, 'pending')
    returning * into v_row;
    v_notify := true;
  elsif v_row.status = 'declined' then
    if v_row.requester_id = v_me then
      v_notify := v_row.declined_at is null
        or v_row.declined_at <= now() - interval '7 days';
      update public.friendships
      set status = 'pending',
          requester_cancelled = false,
          updated_at = now()
      where id = v_row.id
      returning * into v_row;
    else
      update public.friendships
      set requester_id = v_me,
          addressee_id = p_addressee,
          status = 'pending',
          declined_at = null,
          requester_cancelled = false,
          updated_at = now()
      where id = v_row.id
      returning * into v_row;
      v_notify := true;
    end if;
  end if;

  if v_notify then
    insert into public.friend_request_events (friendship_id, requester_id, addressee_id)
    values (v_row.id, v_row.requester_id, v_row.addressee_id);
  end if;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: remove_friend (the requester can cancel a declined request)
-- ---------------------------------------------------------------------------

-- Rules:
-- - A pending request after a decline goes back to declined.
-- - A declined row stays (7-day push rule). If the caller is the requester,
--   the row gets requester_cancelled = true. Then the app does not show it.
-- - All other rows for the pair are deleted.
create or replace function public.remove_friend(p_other uuid)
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

  if p_other is null or p_other = v_me then
    raise exception 'invalid_target' using errcode = '22023';
  end if;

  update public.friendships
  set status = 'declined',
      updated_at = now()
  where least(requester_id, addressee_id) = least(v_me, p_other)
    and greatest(requester_id, addressee_id) = greatest(v_me, p_other)
    and status = 'pending'
    and declined_at is not null;

  update public.friendships
  set requester_cancelled = true,
      updated_at = now()
  where requester_id = v_me
    and addressee_id = p_other
    and status = 'declined';

  delete from public.friendships
  where least(requester_id, addressee_id) = least(v_me, p_other)
    and greatest(requester_id, addressee_id) = greatest(v_me, p_other)
    and status <> 'declined';
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: block_user (a block also hides a declined request of the blocker)
-- ---------------------------------------------------------------------------

create or replace function public.block_user(p_other uuid)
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

  if p_other is null or p_other = v_me then
    raise exception 'invalid_target' using errcode = '22023';
  end if;

  insert into public.blocks (blocker_id, blocked_id)
  values (v_me, p_other)
  on conflict (blocker_id, blocked_id) do nothing;

  -- A request again after a decline goes back to declined (same as remove_friend).
  update public.friendships
  set status = 'declined',
      updated_at = now()
  where least(requester_id, addressee_id) = least(v_me, p_other)
    and greatest(requester_id, addressee_id) = greatest(v_me, p_other)
    and status = 'pending'
    and declined_at is not null;

  update public.friendships
  set requester_cancelled = true,
      updated_at = now()
  where requester_id = v_me
    and addressee_id = p_other
    and status = 'declined';

  delete from public.friendships
  where least(requester_id, addressee_id) = least(v_me, p_other)
    and greatest(requester_id, addressee_id) = greatest(v_me, p_other)
    and status <> 'declined';
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: start_crew_session (with the clock correction)
-- ---------------------------------------------------------------------------

-- A new parameter changes the signature. Drop the old function first.
-- Otherwise a call with 5 arguments matches two functions.
drop function if exists public.start_crew_session(text, timestamptz, uuid[], text, boolean);

-- p_client_now is the time of the device when it sent the call.
-- The server moves p_planned_end_at by (now() - p_client_now).
-- Thus planned_end_at uses the server clock.
create or replace function public.start_crew_session(
  p_session_id text,
  p_planned_end_at timestamptz,
  p_member_ids uuid[],
  p_task_title text,
  p_hide_task_name boolean,
  p_client_now timestamptz default null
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

  if p_hide_task_name then
    v_task_title := null;
  else
    v_task_title := nullif(trim(coalesce(p_task_title, '')), '');
  end if;

  insert into public.crew_sessions (
    session_id, owner_id, planned_end_at, task_title, hide_task_name, started_at, last_heartbeat_at
  )
  values (p_session_id, v_me, v_planned_end_at, v_task_title, p_hide_task_name, now(), now())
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
-- RPC: end_crew_session (with the real end time and the clock correction)
-- ---------------------------------------------------------------------------

drop function if exists public.end_crew_session(text, text);

-- p_ended_at is the time of the end on the device. p_client_now is the time
-- of the device when it sent the call. The end time is
-- p_ended_at + (now() - p_client_now), kept between started_at and now().
-- With no p_ended_at, the end time is now().
-- All other rules are the same as in 20261204000002_crew_sessions.sql.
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

  if p_ended_at is not null then
    v_end := p_ended_at + coalesce(now() - p_client_now, interval '0');
    v_end := least(now(), greatest(v_end, v_session.started_at));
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
-- Function privileges
-- ---------------------------------------------------------------------------

revoke all on function public.start_crew_session(text, timestamptz, uuid[], text, boolean, timestamptz)
  from public, anon;
revoke all on function public.end_crew_session(text, text, timestamptz, timestamptz)
  from public, anon;

grant execute on function public.start_crew_session(text, timestamptz, uuid[], text, boolean, timestamptz)
  to authenticated;
grant execute on function public.end_crew_session(text, text, timestamptz, timestamptz)
  to authenticated;
