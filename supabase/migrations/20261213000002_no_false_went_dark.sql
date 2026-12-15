-- Migration: no false "never checked in" alerts (UX simulation finding F1)
--
-- Problem:
-- - iOS suspends the app when the phone locks. A crew session that ends on
--   time while the app sleeps sends no end report until the user opens the
--   app again. 30 minutes after the planned end, detect_went_dark then told
--   the crew "NAME never checked in from focus." for a session that the
--   user completed. This is the most common way a session ends.
-- - An early exit in the app is reported at once (or queued while offline),
--   so the went_dark alert caught almost no real quits.
--
-- New rule (replaces 20261204000004_went_dark_check_in.sql):
-- - 30 minutes after the planned end, an open crew session with no report
--   ends as completed at its planned end (auto_completed = true). The job
--   makes no alert and no push. Each pair streak gets its day (R9).
-- - A late early_exit report (for example from the offline queue) with an
--   end time before the planned end still counts: end_crew_session opens
--   an auto-completed session again (for 24 hours after the planned end)
--   and handles the report as usual (alert, streak reset, pledge).
-- - The kind went_dark stays valid for old alerts. The job makes no new ones.
-- - The cron job name stays detect_went_dark. Thus no cron change is needed.

alter table public.crew_sessions
  add column if not exists auto_completed boolean not null default false;

-- ---------------------------------------------------------------------------
-- Job: detect_went_dark (now: auto-complete)
-- ---------------------------------------------------------------------------

-- Returns the number of sessions that the job ended.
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
        planned_end_at = v_end,
        paused_at = null
    where session_id = v_session.session_id;

    update public.exit_requests
    set status = 'withdrawn'
    where session_id = v_session.session_id
      and status = 'pending';

    -- Old abandoned sessions end too, but only a recent one adds a streak day.
    if v_end > v_now - interval '1 day' then
      perform public.apply_crew_streaks(v_session.session_id, v_session.owner_id, v_end, false);
    end if;

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

revoke all on function public.detect_went_dark(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- RPC: end_crew_session (a late early exit opens an auto-completed session)
-- ---------------------------------------------------------------------------

-- The v2 body stays as is under a new name. Only this wrapper can call it.
alter function public.end_crew_session(text, text, timestamptz, timestamptz)
  rename to end_crew_session_v2;

revoke all on function public.end_crew_session_v2(text, text, timestamptz, timestamptz)
  from public, anon, authenticated;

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
  v_end timestamptz;
begin
  if v_me is not null and p_reason = 'early_exit' and p_ended_at is not null then
    select * into v_session
    from public.crew_sessions
    where session_id = p_session_id
      and owner_id = v_me
    for update;

    if found
      and v_session.auto_completed
      and v_session.alert_id is null
      and now() < v_session.planned_end_at + interval '1 day'
    then
      -- The same clock correction as end_crew_session_v2.
      v_end := p_ended_at + coalesce(now() - p_client_now, interval '0');
      if v_end < v_session.planned_end_at - interval '60 seconds' then
        update public.crew_sessions
        set ended_at = null,
            end_reason = null,
            auto_completed = false
        where session_id = p_session_id;
      end if;
    end if;
  end if;

  return public.end_crew_session_v2(p_session_id, p_reason, p_ended_at, p_client_now);
end;
$$;

revoke all on function public.end_crew_session(text, text, timestamptz, timestamptz)
  from public, anon;
grant execute on function public.end_crew_session(text, text, timestamptz, timestamptz)
  to authenticated;
