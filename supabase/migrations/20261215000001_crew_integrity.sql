-- Migration: crew session integrity
--
-- Contract: docs/CREW_V2_SPEC.md (R8, R9, R16, R17 and "Auto-complete").
-- A persona review found cases where the server credited a quit or shamed
-- an honest user. This file fixes the database part:
--
-- 1. Call pause (R16): the end report carries the pause time that the
--    client measured (p_client_paused_seconds). The server credits at most
--    that much pause time. A failed resume call (the server stays paused
--    and later adds up to 600 s) no longer turns an on-time end into an
--    early exit.
-- 2. Streaks (R9): a streak day counts only if the last day was the day
--    before. After a missed day the streak starts again at 1.
-- 3. Streaks (R9): only a session with at least 15 minutes of planned focus
--    (pause time not counted) earns a streak day. A shorter session still
--    completes.
-- 4. Unfriend: remove_friend deletes the removed friend from the crew of
--    each open session of both users. is_session_crew and the streak need
--    an accepted friendship, and so does crew_activity. A counted streak day
--    clears broken_at and broken_by.
-- 5. Exit requests (R8, R17): one request of each kind for each session in
--    2 minutes (else rate_limited). A retry while the same kind is pending
--    returns the pending request and sends no new push. An approved
--    emergency counts as approved_exit only if the end comes within
--    5 minutes after the approval (exit_requests.approved_at).
-- 6. Auto-complete: a session that the server closed with no end report
--    (detect_went_dark) is unverified (crew_sessions.end_verified = false)
--    and earns no streak day. A late completed (or interrupted) report with
--    an end at the planned end verifies it and adds the streak day then.
--
-- end_crew_session gets a 5th argument. The old 4-argument function and
-- its inner end_crew_session_v2 are dropped: one function now has all the
-- rules. An old client that sends 4 named arguments still matches.

-- ---------------------------------------------------------------------------
-- Columns
-- ---------------------------------------------------------------------------

-- False: the server closed the session with no end report (auto-complete).
-- Such a session earns no streak day until a late report verifies it.
alter table public.crew_sessions
  add column if not exists end_verified boolean not null default true;

-- The time of the first release of an emergency request (R17).
alter table public.exit_requests
  add column if not exists approved_at timestamptz;

create index if not exists exit_requests_session_kind_idx
  on public.exit_requests (session_id, kind, created_at);

-- ---------------------------------------------------------------------------
-- Helper: crew_streak_eligible (R9, min 15 minutes)
-- ---------------------------------------------------------------------------

-- True if the session has at least 15 minutes of planned focus. The planned
-- focus is planned_end_at - started_at minus the credited pause time
-- (a pause moves planned_end_at).
create or replace function public.crew_streak_eligible(p_session public.crew_sessions)
returns boolean
language sql
immutable
set search_path = public
as $$
  select coalesce(
    extract(epoch from (p_session.planned_end_at - p_session.started_at))
      - coalesce(p_session.paused_seconds, 0) >= 900,
    false
  );
$$;

revoke all on function public.crew_streak_eligible(public.crew_sessions) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Helper: apply_crew_streaks (R9: reset after a missed day, friends only)
-- ---------------------------------------------------------------------------

-- Same as 20261213000001_crew_v2.sql. Changes (p_broken false):
-- - last_day = day - 1: one more day. last_day older (or null): the streak
--   starts again at 1. last_day = day or later: no change.
-- - A member that is no longer an accepted friend of the owner is skipped.
-- - A counted day clears broken_at and broken_by (the streak is live again).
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
    -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
    and public.are_friends(p_owner, m.member_id)
    and not exists (
      select 1
      from public.blocks b
      where (b.blocker_id = p_owner and b.blocked_id = m.member_id)
         or (b.blocker_id = m.member_id and b.blocked_id = p_owner)
    )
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
        -- A live streak is not broken: clear the old break.
        broken_at = null,
        broken_by = null
    where public.crew_streaks.last_day is null
       or public.crew_streaks.last_day < excluded.last_day;
end;
$$;

revoke all on function public.apply_crew_streaks(text, uuid, timestamptz, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Job: detect_went_dark (auto-complete, unverified, no streak)
-- ---------------------------------------------------------------------------

-- Same as 20261213000002_no_false_went_dark.sql. Change: the session ends
-- with end_verified = false and gets no streak day. The server has no proof
-- that the user stayed (no end report). A late end report can verify it
-- (see end_crew_session).
create or replace function public.detect_went_dark(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_session public.crew_sessions;
  v_end timestamptz;
  v_count int := 0;
begin
  for v_session in
    select *
    from public.crew_sessions s
    where s.ended_at is null
      and s.alert_id is null
      and v_now >= s.planned_end_at + interval '30 minutes'
    for update skip locked
  loop
    -- A paused session resumes at the planned end. The pause adds at most 600 s.
    v_end := v_session.planned_end_at;
    if v_session.paused_at is not null then
      v_end := v_end + make_interval(
        secs => least(600, greatest(0, floor(extract(epoch from (v_now - v_session.paused_at)))))
      );
    end if;

    update public.crew_sessions
    set ended_at = v_end,
        end_reason = 'completed',
        auto_completed = true,
        end_verified = false,
        planned_end_at = v_end,
        paused_seconds = paused_seconds
          + floor(extract(epoch from (v_end - v_session.planned_end_at)))::int,
        paused_at = null
    where session_id = v_session.session_id;

    update public.exit_requests
    set status = 'withdrawn'
    where session_id = v_session.session_id
      and status = 'pending';

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

revoke all on function public.detect_went_dark(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- RPC: end_crew_session (one function, 5 arguments)
-- ---------------------------------------------------------------------------

drop function if exists public.end_crew_session(text, text, timestamptz, timestamptz);
drop function if exists public.end_crew_session_v2(text, text, timestamptz, timestamptz);

-- The rules of end_crew_session_v2 (20261213000001_crew_v2.sql) and of its
-- wrapper (20261213000002_no_false_went_dark.sql), plus:
-- - p_client_paused_seconds: the total call pause time that the client
--   measured. The credited pause time (closed pauses plus the open pause,
--   max 600 s each) is at most this value. The extra time comes off
--   planned_end_at again. Null: no cap (an old client).
-- - approved_exit needs the newest approved emergency request, and the end
--   must come at most 5 minutes after its approval (and not before the
--   request). Else the end is an early_exit.
-- - completed: the streak day needs at least 15 minutes of planned focus.
-- - An auto-completed, unverified session: a late early_exit report with an
--   end before the planned end opens it again (24 hours, as before). A late
--   completed or interrupted report with an end at the planned end (60 s
--   slack) verifies it and adds the streak day (7 days, the client queue
--   limit). Other late reports change nothing.
-- Returns the new alert (early_exit or interrupted), or null.
create or replace function public.end_crew_session(
  p_session_id text,
  p_reason text,
  p_ended_at timestamptz default null,
  p_client_now timestamptz default null,
  p_client_paused_seconds int default null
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
  v_open_pause int := 0;
  v_total_pause int;
  v_credit int;
  v_request public.exit_requests;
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

  -- The clock correction. The end is between the start and now.
  if p_ended_at is not null then
    v_end := p_ended_at + coalesce(now() - p_client_now, interval '0');
    v_end := least(now(), greatest(v_end, v_session.started_at));
  end if;

  if v_session.ended_at is not null then
    if not v_session.auto_completed or v_session.alert_id is not null then
      return null;
    end if;

    -- A late report for an auto-completed session.
    if v_reason = 'early_exit'
      and p_ended_at is not null
      and now() < v_session.planned_end_at + interval '1 day'
      and v_end < v_session.planned_end_at - interval '60 seconds'
    then
      -- The quit counts: open the session again and handle it below.
      v_session.ended_at := null;
      v_session.end_reason := null;
      v_session.auto_completed := false;
      v_session.end_verified := true;
    elsif v_reason in ('completed', 'interrupted')
      and not v_session.end_verified
      and now() < v_session.planned_end_at + interval '7 days'
      and v_end >= v_session.planned_end_at - interval '60 seconds'
    then
      update public.crew_sessions
      set end_verified = true
      where session_id = v_session.session_id;

      if public.crew_streak_eligible(v_session) then
        perform public.apply_crew_streaks(
          v_session.session_id, v_session.owner_id, v_session.ended_at, false
        );
      end if;
      return null;
    else
      return null;
    end if;
  end if;

  -- A paused session resumes at the end time (max 600 s for this pause).
  if v_session.paused_at is not null then
    v_open_pause := least(600, greatest(0, floor(extract(epoch from (v_end - v_session.paused_at)))))::int;
  end if;
  v_total_pause := v_session.paused_seconds + v_open_pause;
  v_credit := v_total_pause;
  if p_client_paused_seconds is not null then
    -- The client resumed earlier than the server knows (a failed resume
    -- call, or the 10 minute job). Credit only the pause the client saw.
    v_credit := least(v_total_pause, greatest(0, p_client_paused_seconds));
  end if;
  v_session.planned_end_at := v_session.planned_end_at
    + make_interval(secs => v_open_pause - (v_total_pause - v_credit));
  v_session.paused_seconds := v_credit;
  v_session.paused_at := null;

  if v_reason in ('completed', 'interrupted', 'approved_exit')
    and v_end >= v_session.planned_end_at - interval '60 seconds'
  then
    v_reason := 'completed';
  elsif v_reason = 'completed' then
    v_reason := 'early_exit';
  end if;

  if v_reason = 'approved_exit' then
    -- Only the newest approval counts, and only for 5 minutes.
    select * into v_request
    from public.exit_requests r
    where r.session_id = v_session.session_id
      and r.kind = 'emergency'
      and r.status = 'approved'
    order by coalesce(r.approved_at, r.created_at) desc
    limit 1
    for update;

    if found
      and v_end >= v_request.created_at - interval '60 seconds'
      and v_end <= coalesce(v_request.approved_at, v_request.created_at) + interval '5 minutes'
    then
      update public.exit_requests
      set status = 'used'
      where id = v_request.id;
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
  elsif v_reason = 'completed' and public.crew_streak_eligible(v_session) then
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
      auto_completed = false,
      end_verified = true,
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

revoke all on function public.end_crew_session(text, text, timestamptz, timestamptz, int)
  from public, anon;
grant execute on function public.end_crew_session(text, text, timestamptz, timestamptz, int)
  to authenticated;

-- ---------------------------------------------------------------------------
-- RPC: remove_friend (also leaves the open crews)
-- ---------------------------------------------------------------------------

-- Same as 20261204000005_social_fixes.sql. Change: the removed friend
-- leaves the crew of each open session of the caller, and the caller leaves
-- the crew of each open session of the removed friend. Ended sessions keep
-- their crew (the history and the alerts stay).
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

  delete from public.crew_members m
  using public.crew_sessions s
  where s.session_id = m.session_id
    and s.ended_at is null
    and (
      (s.owner_id = v_me and m.member_id = p_other)
      or (s.owner_id = p_other and m.member_id = v_me)
    );
end;
$$;

revoke all on function public.remove_friend(uuid) from public, anon;
grant execute on function public.remove_friend(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Helper: is_session_crew (accepted friends only)
-- ---------------------------------------------------------------------------

-- Same as 20261213000001_crew_v2.sql. Change: p_user must also be an
-- accepted friend of the owner.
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

-- ---------------------------------------------------------------------------
-- RPC: request_exit (cooldown)
-- ---------------------------------------------------------------------------

-- Same as 20261213000001_crew_v2.sql. Changes:
-- - A pending, unexpired request of the same kind is returned as is (a
--   retry sends no second push).
-- - Else a request of the same kind for the session in the last 2 minutes
--   raises rate_limited (PT429). Each new request sends a push to the crew.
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

  select * into v_row
  from public.exit_requests r
  where r.session_id = v_session.session_id
    and r.kind = p_kind
    and r.status = 'pending'
    and r.expires_at > now()
  order by r.created_at desc
  limit 1;

  if found then
    return v_row;
  end if;

  if exists (
    select 1
    from public.exit_requests r
    where r.session_id = v_session.session_id
      and r.kind = p_kind
      and r.created_at > now() - interval '2 minutes'
  ) then
    raise exception 'rate_limited' using errcode = 'PT429';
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

-- ---------------------------------------------------------------------------
-- RPC: respond_exit_request (approved_at)
-- ---------------------------------------------------------------------------

-- Same as 20261213000001_crew_v2.sql. Change: the approval sets approved_at.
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
    set status = 'approved',
        approved_at = now()
    where id = v_row.id
    returning * into v_row;
  end if;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: crew_activity (accepted friends only)
-- ---------------------------------------------------------------------------

-- Same as 20261213000001_crew_v2.sql. Change: the owner must be an accepted
-- friend of the caller. remove_friend deletes the crew rows of open
-- sessions; this also covers a friendship that ends in another way.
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
      -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
      and public.are_friends(v_me, s.owner_id)
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = v_me and b.blocked_id = s.owner_id)
           or (b.blocker_id = s.owner_id and b.blocked_id = v_me)
      )
    order by s.planned_end_at;
end;
$$;
