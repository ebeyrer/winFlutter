-- Only unsuccessful or skipped revocations still have a token at deletion.
create table public.apple_revoke_queue (
  id uuid primary key default gen_random_uuid(),
  refresh_token text not null,
  attempted_at timestamptz
);
alter table public.apple_revoke_queue enable row level security;
revoke all on public.apple_revoke_queue from public, anon, authenticated;
grant select, update, delete on public.apple_revoke_queue to service_role;
select cron.schedule('retry_apple_revocations', '43 * * * *', $job$
  select public.call_edge_function('apple_siwa', '{}'::jsonb)
    where exists (select from public.apple_revoke_queue);
$job$);

comment on column public.clown_photo_removals.path is
  'Storage object path containing the former account UUID until removal.';

create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := auth.uid();
  v_now timestamptz := now();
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

  -- Reaction rate counters of the alerts that this function deletes
  -- (social_push:reaction:<alert_id>). The keys hold no user id.
  delete from public.rate_limits
  where key in (
    select 'social_push:reaction:' || a.id::text
    from public.quit_alerts a
    where a.owner_id = v_me
       or a.session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me)
  );

  -- Reported photos. Must run before the
  -- alerts are deleted. Each path gets one due time; a path with a report
  -- less than 90 days old keeps report time + 90 days, all others now().
  insert into public.clown_photo_removals (path, remove_after)
  select p.path, max(p.remove_after)
  from (
    -- Review copies of the deleted alerts.
    select a.review_photo_path as path,
           case
             when a.photo_reported_at > v_now - interval '90 days'
               then a.photo_reported_at + interval '90 days'
             else v_now
           end as remove_after
    from public.quit_alerts a
    where a.review_photo_path is not null
      and (a.owner_id = v_me
           or a.session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me))
    union all
    -- Reported photos that the job did not move to review/ yet.
    select a.photo_path, a.photo_reported_at + interval '90 days'
    from public.quit_alerts a
    where a.photo_path is not null
      and a.photo_reported_at > v_now - interval '90 days'
      and (a.owner_id = v_me
           or a.session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me))
    union all
    -- Any other review copy of the user ("review/<user_id>/...").
    select o.name, v_now
    from storage.objects o
    where o.bucket_id = 'clown-photos'
      and (storage.foldername(o.name))[1] = 'review'
      and (storage.foldername(o.name))[2] = v_me::text
  ) p
  group by p.path
  on conflict (path) do update
    set remove_after = greatest(public.clown_photo_removals.remove_after, excluded.remove_after);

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

  -- Keep metadata until the Storage API has removed the bytes.
  insert into public.clown_photo_removals(path, remove_after)
  select o.name, now() from storage.objects o
  where o.bucket_id = 'clown-photos' and (storage.foldername(o.name))[1] = v_me::text
  on conflict (path) do nothing;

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

  -- Rate limit counters that name this user (see supabase/functions/*/index.ts
  -- and social_push/policy.ts): assistant:user:<id>, prd:user:<id>,
  -- social_push:pair:<a>:<b>, and any other key with the id.
  delete from public.rate_limits
  where strpos(key, v_me::text) > 0;

  -- Apple Sign in tokens. The client asks apple_siwa to revoke the token
  -- before this call. Transfer any remaining token before the FK cascades.
  with remaining as (
    delete from public.apple_siwa_tokens where user_id = v_me returning refresh_token
  )
  insert into public.apple_revoke_queue(refresh_token) select refresh_token from remaining;

  -- Last: the auth user. Sessions, refresh tokens and identities cascade in
  -- the auth schema.
  delete from auth.users where id = v_me;
end;
$$;
