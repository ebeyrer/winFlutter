-- Keep the existing row policies for ordinary session and alert fields.
revoke select on public.crew_sessions, public.quit_alerts from public, anon, authenticated;
grant select (session_id, owner_id, planned_end_at, task_title, hide_task_name,
  started_at, last_heartbeat_at, ended_at, end_reason, alert_id, pause_count,
  paused_at, paused_seconds, auto_completed, end_verified)
  on public.crew_sessions to authenticated;
grant select (id, session_id, owner_id, kind, minutes_left, minutes_in,
  task_title, created_at, day, must_wins_total, must_wins_done, photo_path,
  escalation_level, photo_expires_at) on public.quit_alerts to authenticated;

-- The owner dashboard needs the stake. Referees use my_crew_invites.
create function public.my_crew_session(p_session_id text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'session_id', s.session_id, 'planned_end_at', s.planned_end_at,
    'task_title', s.task_title, 'hide_task_name', s.hide_task_name,
    'stake_cents', s.stake_cents, 'stake_charity', s.stake_charity,
    'paused_at', s.paused_at, 'ended_at', s.ended_at,
    'crew_members', (select jsonb_agg(jsonb_build_object('member_id', m.member_id))
                     from public.crew_members m where m.session_id = s.session_id)
  ) from public.crew_sessions s
  where s.session_id = p_session_id and s.owner_id = auth.uid()
$$;
revoke all on function public.my_crew_session(text) from public, anon;
grant execute on function public.my_crew_session(text) to authenticated;
