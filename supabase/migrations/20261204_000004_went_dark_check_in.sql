-- Migration: went-dark alert from a missing check-in (v2)
--
-- Purpose:
-- - The heartbeat is a foreground timer in the app, and iOS suspends the app
--   when the phone locks. Thus a heartbeat gap is not a reliable signal.
-- - New rule (owner decision, 2026-12-04): if a crew session has no end report
--   30 minutes after planned_end_at, the server sends a went_dark alert
--   ("NAME never checked in from focus.").
-- - The job runs each minute with pg_cron.
--
-- Notes:
-- - The heartbeat stays. The server does not use it for alerts.
-- - A late "completed" report after the alert ends the session and keeps the alert.
-- - minutes_in for a went_dark alert = the planned length of the session in whole minutes.
--
-- Apply with Supabase CLI:
--   supabase db push

create extension if not exists pg_cron with schema pg_catalog;

drop index if exists public.crew_sessions_open_heartbeat_idx;

create index if not exists crew_sessions_open_planned_end_idx
  on public.crew_sessions (planned_end_at)
  where ended_at is null and alert_id is null;

-- Make a went_dark alert for each open session with no alert, when p_now is
-- 30 minutes or more after planned_end_at.
-- The scan ignores sessions with a planned end more than 1 day before p_now.
-- The function sets alert_id and leaves ended_at null. Thus a later
-- end_crew_session ends the session and makes no second alert.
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
      and v_now >= s.planned_end_at + interval '30 minutes'
      and s.planned_end_at > v_now - interval '1 day'
    for update skip locked
  loop
    insert into public.quit_alerts (session_id, owner_id, kind, minutes_left, minutes_in, task_title)
    values (
      v_session.session_id,
      v_session.owner_id,
      'went_dark',
      null,
      greatest(0, floor(extract(epoch from (v_session.planned_end_at - v_session.started_at)) / 60))::int,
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

-- create or replace keeps the grants. Set them again to make the rule clear.
revoke all on function public.detect_went_dark(timestamptz) from public, anon, authenticated;

-- Schedule the job one time. A second run of this migration replaces the job.
select cron.unschedule(jobid) from cron.job where jobname = 'detect_went_dark';
select cron.schedule('detect_went_dark', '* * * * *', $$select public.detect_went_dark()$$);
