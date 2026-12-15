-- Migration: data retention limits
--
-- The privacy policy promises fixed retention times. This file makes the
-- database keep them:
--
-- 1. Reported clown photos. A reported photo is moved to "review/<path>"
--    for moderation (20261215000002_push_privacy.sql). Before, the review
--    copy stayed forever. Now it expires 90 days after the report
--    (quit_alerts.photo_reported_at + 90 days). The Edge Function
--    clown_photo_expiry removes it through the Storage API and clears
--    quit_alerts.review_photo_path. expire_clown_photos (pg_cron, each 15
--    minutes) also calls the function when a review copy is due.
--
-- 2. Account deletion and reported photos. Choice (keep it simple):
--    - A photo tied to a report less than 90 days old is kept as evidence
--      for the moderation of that report, also when its owner deletes the
--      account. It still expires 90 days after the report. This applies to
--      the review copy and to a reported photo that the job did not move
--      yet (it is still at "<user_id>/<session>.png").
--    - All other photos of the user go with the account, review copies
--      included.
--    The alerts are deleted with the account, so the paths and their due
--    times go to the new table clown_photo_removals. No user id is stored
--    there (only the storage path). No client can read a kept photo: the
--    storage select policy matches only quit_alerts.photo_path (the alert is
--    gone) and the owner's own folder (the owner is gone).
--    The review folder is not readable or deletable by clients, so the
--    Storage API delete runs in clown_photo_expiry (service role), at most
--    15 minutes after the account deletion (remove_after = now()).
--
-- 3. rate_limits: the job purge_rate_limits (each hour) deletes the
--    counters not updated for 2 days. The longest window of
--    rate_limit_check is 1 day, so no live counter is lost.
--    delete_my_account now deletes every counter whose key contains the
--    user id (assistant:user:<id>, social_push:pair:<a>:<b>, and any later
--    key with the id), and the reaction counters of the user's alerts
--    (social_push:reaction:<alert_id>).
--
-- 4. delete_my_account deletes the apple_siwa_tokens row explicitly again
--    (the "on delete cascade" to auth.users also removes it).

-- ---------------------------------------------------------------------------
-- 1. Review copies expire 90 days after the report
-- ---------------------------------------------------------------------------

-- The job looks for review copies whose report is older than 90 days.
create index if not exists quit_alerts_review_photo_idx
  on public.quit_alerts (photo_reported_at)
  where review_photo_path is not null;

-- Photos whose alert is gone (account deletion) and that the Storage API
-- must remove at remove_after. Only the service role uses this table.
create table if not exists public.clown_photo_removals (
  -- The object name in the bucket clown-photos.
  path text primary key,
  -- When clown_photo_expiry removes the file. now() for "as soon as
  -- possible"; report time + 90 days for a photo kept as evidence.
  remove_after timestamptz not null,
  created_at timestamptz not null default now()
);

comment on table public.clown_photo_removals is
  'Clown photos to remove through the Storage API (clown_photo_expiry) at remove_after. Filled by delete_my_account.';

create index if not exists clown_photo_removals_remove_after_idx
  on public.clown_photo_removals (remove_after);

alter table public.clown_photo_removals enable row level security;
alter table public.clown_photo_removals force row level security;
revoke all on table public.clown_photo_removals from public, anon, authenticated;
grant select, insert, update, delete on table public.clown_photo_removals to service_role;

-- Same as 20261213000001_crew_v2.sql. Changes: also counts the review copies
-- whose report is older than 90 days, and the due rows of
-- clown_photo_removals. Returns the number of due photos (0: no call).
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
  select
    (select count(*)::int
     from public.quit_alerts a
     where a.photo_path is not null
       and a.photo_expires_at <= v_now)
    + (select count(*)::int
       from public.quit_alerts a
       where a.review_photo_path is not null
         and a.photo_reported_at <= v_now - interval '90 days')
    + (select count(*)::int
       from public.clown_photo_removals r
       where r.remove_after <= v_now)
  into v_count;

  if v_count > 0 then
    perform public.call_edge_function('clown_photo_expiry', '{}'::jsonb);
  end if;

  return v_count;
end;
$$;

revoke all on function public.expire_clown_photos(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. rate_limits purge
-- ---------------------------------------------------------------------------

-- Deletes the counters not updated for 2 days. Returns the number of rows.
create or replace function public.purge_rate_limits(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count int;
begin
  delete from public.rate_limits
  where updated_at < coalesce(p_now, now()) - interval '2 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.purge_rate_limits(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2, 3, 4. RPC: delete_my_account
-- ---------------------------------------------------------------------------

-- Same as 20261213000001_crew_v2.sql (no later migration replaced it).
-- Changes:
-- - Reported photos: see point 2 at the top. Before the alerts are deleted,
--   their review copies and their young reported photos go to
--   clown_photo_removals. The review copies of the user with no alert go
--   there too. The SQL delete of storage rows skips the kept paths.
-- - rate_limits: every key that contains the user id, and the reaction keys
--   of the user's alerts.
-- - apple_siwa_tokens: explicit delete.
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

  -- Reported photos (point 2 at the top of this file). Must run before the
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

  -- Clown photos in the user's folder. The alerts that point to them are
  -- gone. A reported photo kept as evidence (clown_photo_removals) stays;
  -- clown_photo_expiry removes it later. The review copies are not deleted
  -- here: a SQL delete removes only the row and leaves the file, so
  -- clown_photo_expiry removes them through the Storage API.
  -- Some Storage versions have a trigger that stops a direct delete on
  -- storage.objects. This local setting lets the delete run. Other versions
  -- ignore the setting.
  perform pg_catalog.set_config('storage.allow_delete_query', 'true', true);
  delete from storage.objects o
  where o.bucket_id = 'clown-photos'
    and (storage.foldername(o.name))[1] = v_me::text
    and not exists (select 1 from public.clown_photo_removals r where r.path = o.name);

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
  -- before this call. The FK to auth.users cascades too; this is explicit.
  delete from public.apple_siwa_tokens where user_id = v_me;

  -- Last: the auth user. Sessions, refresh tokens and identities cascade in
  -- the auth schema.
  delete from auth.users where id = v_me;
end;
$$;

comment on function public.delete_my_account() is
  'Deletes all data of the signed-in user and the auth.users row. Apple guideline 5.1.1(v). Photos tied to a report less than 90 days old are kept (no user id) until 90 days after the report.';

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- ---------------------------------------------------------------------------
-- Schedule
-- ---------------------------------------------------------------------------

-- A second run of this migration replaces the job.
select cron.unschedule(jobid) from cron.job where jobname = 'purge_rate_limits';
select cron.schedule('purge_rate_limits', '23 * * * *', $$select public.purge_rate_limits()$$);
