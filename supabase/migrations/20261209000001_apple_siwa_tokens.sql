-- Migration: Sign in with Apple tokens (v1)
--
-- Purpose:
-- - Apple guideline 5.1.1(v): when a user with Sign in with Apple deletes the
--   account, the app must revoke the Apple token.
-- - To revoke, the server needs an Apple refresh token. The Edge Function
--   apple_siwa gets the token from the authorization code at sign-in and
--   keeps it in public.apple_siwa_tokens.
--
-- Design:
-- - Only the service role can read or write the table. RLS is on and has no
--   policy. The anon and authenticated roles have no privileges. Thus no
--   client can read a refresh token, also not the token of its own user.
-- - One row for each user. A new sign-in replaces the token (upsert).
-- - user_id has "on delete cascade" to auth.users. delete_my_account also
--   deletes the row explicitly, the same as the other user tables.
-- - The function apple_siwa revokes the token before the app calls
--   delete_my_account. If the revoke fails, the deletion continues.
--
-- Apply with Supabase CLI:
--   supabase db push

create table if not exists public.apple_siwa_tokens (
  user_id uuid primary key references auth.users (id) on delete cascade,
  -- The "sub" claim of the Apple identity token.
  apple_sub text not null,
  refresh_token text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint apple_siwa_tokens_sub_length check (char_length(apple_sub) between 1 and 255),
  constraint apple_siwa_tokens_token_length check (char_length(refresh_token) between 1 and 4096)
);

comment on table public.apple_siwa_tokens is
  'Apple refresh tokens for the revoke at account deletion. Service role only.';

alter table public.apple_siwa_tokens enable row level security;
alter table public.apple_siwa_tokens force row level security;

revoke all on table public.apple_siwa_tokens from public, anon, authenticated;
grant select, insert, update, delete on table public.apple_siwa_tokens to service_role;

-- ---------------------------------------------------------------------------
-- RPC: delete_my_account (also the Apple tokens)
-- ---------------------------------------------------------------------------

-- Same as 20261208000003_day_task_ledger.sql. Change:
-- - The function deletes the apple_siwa_tokens row of the user.
-- The function still sets app.skip_task_ledger.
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

  -- Clown photos. The alerts that point to them are gone.
  -- Some Storage versions have a trigger that stops a direct delete on
  -- storage.objects. This local setting lets the delete run. Other versions
  -- ignore the setting.
  perform pg_catalog.set_config('storage.allow_delete_query', 'true', true);
  delete from storage.objects
  where bucket_id = 'clown-photos'
    and (storage.foldername(name))[1] = v_me::text;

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

  -- The Apple refresh token. The function apple_siwa revokes it before the
  -- app calls this function.
  delete from public.apple_siwa_tokens where user_id = v_me;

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

-- create or replace keeps the grants. Set them again to make the rules clear.
revoke all on function public.delete_my_account() from public, anon;

grant execute on function public.delete_my_account() to authenticated;
