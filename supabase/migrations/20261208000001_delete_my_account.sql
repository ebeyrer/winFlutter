-- Migration: Delete my account (v1)
--
-- Purpose:
-- - Apple guideline 5.1.1(v): a user must be able to delete the account in the app.
-- - public.delete_my_account() deletes all the data of the signed-in user and
--   then deletes the auth.users row.
--
-- Design:
-- - Most user tables have "on delete cascade" to auth.users. The function
--   still deletes from each table explicitly, in the order of the foreign keys.
--   Thus the function also works on a database where a table was made before
--   the migrations and has no cascade.
-- - admin_users.created_by has no "on delete" action. If the user gave admin
--   access to another user, that row would stop the delete of auth.users.
--   Thus the function sets created_by to null.
-- - rate_limits has no user_id column. The Edge Functions use the keys
--   'assistant:user:<id>' and 'prd:user:<id>'. The function deletes these keys.
-- - No migration makes a storage bucket or a policy on storage.objects.
--   Thus the function does not delete storage objects.
-- - Security definer with an empty search_path. All names are qualified.
-- - Only the authenticated role can call the function.
--
-- Apply with Supabase CLI:
--   supabase db push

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

  -- Crews, alerts and reactions.
  -- Reactions of this user, and reactions of other users on alerts of this user.
  delete from public.reactions
  where reactor_id = v_me
     or alert_id in (select a.id from public.quit_alerts a where a.owner_id = v_me);
  -- Membership of this user in a crew, and all members of the sessions of this user.
  delete from public.crew_members
  where member_id = v_me
     or session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me);
  -- crew_sessions.alert_id has "on delete set null". quit_alerts.session_id has
  -- "on delete cascade". Thus the alerts go first, then the sessions.
  delete from public.quit_alerts
  where owner_id = v_me
     or session_id in (select s.session_id from public.crew_sessions s where s.owner_id = v_me);
  delete from public.crew_sessions where owner_id = v_me;

  -- Social graph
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
  delete from public.rate_limits
  where key in ('assistant:user:' || v_me::text, 'prd:user:' || v_me::text);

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

revoke all on function public.delete_my_account() from public, anon;

grant execute on function public.delete_my_account() to authenticated;
