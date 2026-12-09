-- Migration: Day results, lost-day alerts and clown photos (v1)
--
-- Purpose:
-- - Record a W or an L for each day of each user (day_results).
--   See docs/launch/ROUND_2.md, "Day result".
-- - Keep the time zone of each user (day_settings.timezone). The server uses
--   it to know when the local day of the user ends.
-- - Let a user stop the share of the day results with friends
--   (day_settings.share_day_results, default true).
-- - Settle yesterday for each user when the local time is 03:00 or later
--   (settle_day_results). pg_cron runs the job each hour.
-- - Make a quit alert of kind lost_day for an L. All accepted friends get a
--   push and can react.
-- - Keep the clown photo of an early exit in the private bucket clown-photos
--   at "<owner_id>/<session_id>.png". The alert keeps the path (photo_path).
-- - Delete the day results, the day settings and the clown photos in
--   delete_my_account.
--
-- Security:
-- - day_settings is a table, not columns on profiles. A user can skip the
--   username step and have no profile.
-- - A user reads only the own day_settings row. The time zone tells where a
--   user lives. Clients write day_settings only through the RPCs below.
-- - A friend reads day_results and lost_day alerts only if the friendship is
--   accepted and no block exists in either direction. For day_results, the
--   owner must also share the day results.
-- - Clients do not write day_results. Only postgres (pg_cron) runs
--   settle_day_results.
--
-- Apply with Supabase CLI:
--   supabase db push

create extension if not exists pg_cron with schema pg_catalog;

-- ---------------------------------------------------------------------------
-- Table: day_settings
-- ---------------------------------------------------------------------------

-- One row for each user. A user can skip the username step and have no
-- profile. Thus these settings are not on profiles.
create table if not exists public.day_settings (
  user_id uuid primary key references auth.users (id) on delete cascade,
  -- A name in pg_timezone_names. Null until the app sends it.
  timezone text,
  share_day_results boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.day_settings enable row level security;

-- The time zone tells where a user lives. Thus a user reads only the own row.
-- Clients write only through the RPCs below.
revoke all on table public.day_settings from anon, authenticated;
grant select on table public.day_settings to authenticated;

drop policy if exists "day_settings_select_own" on public.day_settings;
create policy "day_settings_select_own"
on public.day_settings
for select
to authenticated
using (auth.uid() = user_id);

-- ---------------------------------------------------------------------------
-- RPC: set_my_timezone
-- ---------------------------------------------------------------------------

-- p_tz must be a name in pg_timezone_names (for example 'America/Chicago').
-- The function makes the row of the caller if it does not exist.
create or replace function public.set_my_timezone(p_tz text)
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

  if p_tz is null
    or not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = p_tz)
  then
    raise exception 'invalid_timezone' using errcode = '22023';
  end if;

  insert into public.day_settings (user_id, timezone)
  values (v_me, p_tz)
  on conflict (user_id) do update
    set timezone = excluded.timezone,
        updated_at = now()
    where public.day_settings.timezone is distinct from excluded.timezone;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: set_share_day_results
-- ---------------------------------------------------------------------------

-- Setting "Tell friends when I lose a day". When it is false, friends cannot
-- read the day results of the caller, and an L makes no lost_day alert.
-- The function makes the row of the caller if it does not exist.
create or replace function public.set_share_day_results(p_value boolean)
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

  insert into public.day_settings (user_id, share_day_results)
  values (v_me, p_value)
  on conflict (user_id) do update
    set share_day_results = excluded.share_day_results,
        updated_at = now();
end;
$$;

-- ---------------------------------------------------------------------------
-- Helper for RLS: shares_day_results
-- ---------------------------------------------------------------------------

-- True if p_user shares the day results. A user with no row shares them
-- (the default is true).
-- Security definer: a client reads only the own day_settings row.
-- The helper returns only this one setting. It does not return the time zone.
create or replace function public.shares_day_results(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select s.share_day_results from public.day_settings s where s.user_id = p_user),
    true
  );
$$;

-- ---------------------------------------------------------------------------
-- Helper for RLS: is_unblocked_friend
-- ---------------------------------------------------------------------------

-- True only if the caller and p_other have an accepted friendship and no block
-- exists in either direction.
-- Security definer: a client can read only the blocks where the client is the
-- blocker. The helper must also see a block by p_other.
-- The helper checks only the caller (auth.uid()). Thus a client cannot learn
-- the friends of other users.
create or replace function public.is_unblocked_friend(p_other uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
    and p_other is not null
    and public.are_friends(auth.uid(), p_other)
    and not exists (
      select 1
      from public.blocks b
      where (b.blocker_id = auth.uid() and b.blocked_id = p_other)
         or (b.blocker_id = p_other and b.blocked_id = auth.uid())
    );
$$;

-- ---------------------------------------------------------------------------
-- Table: day_results
-- ---------------------------------------------------------------------------

create table if not exists public.day_results (
  user_id uuid not null references auth.users (id) on delete cascade,
  -- The local date of the user (the same as tasks.date).
  date date not null,
  result text not null check (result in ('win', 'loss')),
  must_wins_total int not null check (must_wins_total >= 1),
  must_wins_done int not null check (must_wins_done >= 0),
  settled_at timestamptz not null default now(),
  primary key (user_id, date),
  constraint day_results_done_le_total check (must_wins_done <= must_wins_total)
);

alter table public.day_results enable row level security;

-- The default privileges of Supabase give all table privileges to anon and
-- authenticated. Remove them, then give back only select.
revoke all on table public.day_results from anon, authenticated;
grant select on table public.day_results to authenticated;

drop policy if exists "day_results_select_own_or_friend" on public.day_results;
create policy "day_results_select_own_or_friend"
on public.day_results
for select
to authenticated
using (
  auth.uid() = user_id
  or (public.shares_day_results(user_id) and public.is_unblocked_friend(user_id))
);

-- ---------------------------------------------------------------------------
-- quit_alerts: kind lost_day and photo_path
-- ---------------------------------------------------------------------------

-- A lost_day alert has no session and no minutes.
alter table public.quit_alerts
  alter column session_id drop not null,
  alter column minutes_in drop not null;

alter table public.quit_alerts
  add column if not exists day date,
  add column if not exists must_wins_total int,
  add column if not exists must_wins_done int,
  -- The name of the clown photo in the bucket clown-photos. Null if no photo.
  add column if not exists photo_path text;

alter table public.quit_alerts drop constraint if exists quit_alerts_kind_check;
alter table public.quit_alerts
  add constraint quit_alerts_kind_check
  check (kind in ('early_exit', 'went_dark', 'lost_day'));

alter table public.quit_alerts drop constraint if exists quit_alerts_kind_shape;
alter table public.quit_alerts
  add constraint quit_alerts_kind_shape
  check (
    case
      when kind = 'lost_day' then
        session_id is null
        and minutes_in is null
        and photo_path is null
        and day is not null
        and must_wins_total is not null
        and must_wins_done is not null
        and must_wins_total >= 1
        and must_wins_done between 0 and must_wins_total
      else
        session_id is not null
        and minutes_in is not null
        and day is null
        and must_wins_total is null
        and must_wins_done is null
    end
  );

-- One lost_day alert for each user and day.
create unique index if not exists quit_alerts_lost_day_key
  on public.quit_alerts (owner_id, day)
  where kind = 'lost_day';

-- The storage policy finds the alert of a photo by photo_path.
create index if not exists quit_alerts_photo_path_idx
  on public.quit_alerts (photo_path)
  where photo_path is not null;

-- The owner reads all own alerts. A crew member with no block reads the alert
-- of a session. An accepted friend with no block reads a lost_day alert.
drop policy if exists "quit_alerts_select_owner_or_member" on public.quit_alerts;
drop policy if exists "quit_alerts_select_owner_member_or_friend" on public.quit_alerts;
create policy "quit_alerts_select_owner_member_or_friend"
on public.quit_alerts
for select
to authenticated
using (
  auth.uid() = owner_id
  or (kind <> 'lost_day' and public.is_crew_member(session_id))
  or (kind = 'lost_day' and public.is_unblocked_friend(owner_id))
);

-- The policy "reactions_select_owner_or_reactor" does not change. Its subquery
-- reads quit_alerts with the policy above. That policy does not read reactions.

-- ---------------------------------------------------------------------------
-- RPC: react_to_alert (a friend can react to a lost_day alert)
-- ---------------------------------------------------------------------------

-- Rules:
-- - early_exit and went_dark: the caller must be a crew member of the alert
--   session.
-- - lost_day: the caller must be an accepted friend of the alert owner.
-- - For all kinds: no block in either direction between the caller and the
--   alert owner.
-- All other rules are the same as in 20261204000002_crew_sessions.sql.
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
      )
    )
    -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
    or (v_alert.kind = 'lost_day' and not public.are_friends(v_me, v_alert.owner_id))
    or exists (
      select 1
      from public.blocks b
      where (b.blocker_id = v_me and b.blocked_id = v_alert.owner_id)
         or (b.blocker_id = v_alert.owner_id and b.blocked_id = v_me)
    )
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
-- Job: settle_day_results
-- ---------------------------------------------------------------------------

-- For each day_settings row with a time zone, when the local time at p_now is 03:00 or
-- later, settle the local date before today. The function settles only that
-- one date. It does not settle older dates.
-- - The function counts the live Must-Wins of the user on that date
--   (type 'must-win', deleted_at is null).
-- - 0 Must-Wins: no result and no alert.
-- - All Must-Wins done: 'win'. Else: 'loss'.
-- - A settled date does not change. A second run inserts nothing.
-- - A new 'loss' makes a lost_day alert if share_day_results is true and the
--   user has one or more accepted friends with no block. The insert trigger
--   on quit_alerts sends the push.
-- Returns the number of day_results rows that the function made.
create or replace function public.settle_day_results(p_now timestamptz default now())
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_profile record;
  v_local timestamp;
  v_day date;
  v_total int;
  v_done int;
  v_result text;
  v_inserted boolean;
  v_count int := 0;
begin
  for v_profile in
    select s.user_id, s.timezone, s.share_day_results
    from public.day_settings s
    where s.timezone is not null
      -- A time zone name that is no longer valid must not stop the job.
      and s.timezone in (select z.name from pg_catalog.pg_timezone_names z)
  loop
    v_local := v_now at time zone v_profile.timezone;

    if v_local::time < time '03:00' then
      continue;
    end if;

    v_day := v_local::date - 1;

    if exists (
      select 1
      from public.day_results r
      where r.user_id = v_profile.user_id
        and r.date = v_day
    ) then
      continue;
    end if;

    select count(*)::int, count(*) filter (where t.completed)::int
    into v_total, v_done
    from public.tasks t
    where t.user_id = v_profile.user_id
      and t.date = v_day
      and t.type = 'must-win'
      and t.deleted_at is null;

    if v_total = 0 then
      continue;
    end if;

    v_result := case when v_done = v_total then 'win' else 'loss' end;

    insert into public.day_results (user_id, date, result, must_wins_total, must_wins_done)
    values (v_profile.user_id, v_day, v_result, v_total, v_done)
    on conflict (user_id, date) do nothing;

    v_inserted := found;
    if not v_inserted then
      continue;
    end if;

    v_count := v_count + 1;

    if v_result = 'loss'
      and v_profile.share_day_results
      and exists (
        select 1
        from public.friendships f
        where f.status = 'accepted'
          and (f.requester_id = v_profile.user_id or f.addressee_id = v_profile.user_id)
          and not exists (
            select 1
            from public.blocks b
            where (b.blocker_id = f.requester_id and b.blocked_id = f.addressee_id)
               or (b.blocker_id = f.addressee_id and b.blocked_id = f.requester_id)
          )
      )
    then
      insert into public.quit_alerts (
        session_id, owner_id, kind, minutes_left, minutes_in, task_title,
        day, must_wins_total, must_wins_done
      )
      values (null, v_profile.user_id, 'lost_day', null, null, null, v_day, v_total, v_done)
      on conflict (owner_id, day) where kind = 'lost_day' do nothing;
    end if;
  end loop;

  return v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- Storage: bucket clown-photos
-- ---------------------------------------------------------------------------

-- Private bucket. PNG only, 3 MB maximum.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('clown-photos', 'clown-photos', false, 3145728, array['image/png'])
on conflict (id) do nothing;

-- Path format: "<owner_id>/<session_id>.png". A user writes only into the
-- own folder. The folder must be the first and only folder of the name.
drop policy if exists "clown_photos_insert_own" on storage.objects;
create policy "clown_photos_insert_own"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'clown-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
  and array_length(storage.foldername(name), 1) = 1
);

drop policy if exists "clown_photos_update_own" on storage.objects;
create policy "clown_photos_update_own"
on storage.objects
for update
to authenticated
using (
  bucket_id = 'clown-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
)
with check (
  bucket_id = 'clown-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
  and array_length(storage.foldername(name), 1) = 1
);

-- A user reads the own photos. A user also reads a photo of an alert that the
-- user can read. The subquery uses the RLS of quit_alerts (owner, or crew
-- member with no block).
drop policy if exists "clown_photos_select_own_or_alert" on storage.objects;
create policy "clown_photos_select_own_or_alert"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'clown-photos'
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or exists (
      select 1
      from public.quit_alerts a
      where a.photo_path = objects.name
    )
  )
);

-- ---------------------------------------------------------------------------
-- Helper: clown_photo_path
-- ---------------------------------------------------------------------------

-- Returns "<owner_id>/<session_id>.png" if that object exists in the bucket
-- clown-photos. Else returns null.
create or replace function public.clown_photo_path(p_owner_id uuid, p_session_id text)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select o.name
  from storage.objects o
  where o.bucket_id = 'clown-photos'
    and o.name = p_owner_id::text || '/' || p_session_id || '.png'
  limit 1;
$$;

-- ---------------------------------------------------------------------------
-- RPC: end_crew_session (attach the clown photo)
-- ---------------------------------------------------------------------------

-- Same as 20261204000005_social_fixes.sql. Change: a new early_exit alert gets
-- photo_path if the app uploaded the clown photo before the call.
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
    insert into public.quit_alerts (session_id, owner_id, kind, minutes_left, minutes_in, task_title, photo_path)
    values (
      v_session.session_id,
      v_session.owner_id,
      'early_exit',
      greatest(0, ceil(extract(epoch from (v_session.planned_end_at - v_end)) / 60))::int,
      greatest(0, floor(extract(epoch from (v_end - v_session.started_at)) / 60))::int,
      v_session.task_title,
      public.clown_photo_path(v_session.owner_id, v_session.session_id)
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
-- RPC: attach_alert_photo
-- ---------------------------------------------------------------------------

-- The app calls this function when the upload of the clown photo ends after
-- end_crew_session. The caller must own the session.
-- If the session has an alert and the photo exists, the function sets
-- photo_path and returns the alert id. Else it returns null.
-- The update makes no second push. The push trigger fires only on insert.
create or replace function public.attach_alert_photo(p_session_id text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_session public.crew_sessions;
  v_path text;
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

  if v_session.alert_id is null then
    return null;
  end if;

  v_path := public.clown_photo_path(v_session.owner_id, v_session.session_id);
  if v_path is null then
    return null;
  end if;

  update public.quit_alerts
  set photo_path = v_path
  where id = v_session.alert_id
    and owner_id = v_me;

  if not found then
    return null;
  end if;

  return v_session.alert_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: delete_my_account (also day results and clown photos)
-- ---------------------------------------------------------------------------

-- Same as 20261208000001_delete_my_account.sql. Changes:
-- - The function deletes the day_results and day_settings rows of the user.
-- - The function deletes the storage.objects rows of the user in the bucket
--   clown-photos (the folder "<user_id>/"). This removes the metadata rows.
--   The Storage API does not remove the files of rows that SQL deletes.
--   Thus the app removes the files through the Storage API first.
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
  delete from public.day_results where user_id = v_me;
  delete from public.day_settings where user_id = v_me;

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

-- The default privileges of Supabase give execute to anon and authenticated. Remove it.
-- create or replace keeps the grants. Set them again to make the rules clear.
revoke all on function public.set_my_timezone(text) from public, anon;
revoke all on function public.set_share_day_results(boolean) from public, anon;
revoke all on function public.is_unblocked_friend(uuid) from public, anon;
revoke all on function public.shares_day_results(uuid) from public, anon;
revoke all on function public.react_to_alert(uuid, text) from public, anon;
revoke all on function public.end_crew_session(text, text, timestamptz, timestamptz) from public, anon;
revoke all on function public.attach_alert_photo(text) from public, anon;
revoke all on function public.delete_my_account() from public, anon;
-- Only the functions above call clown_photo_path. Only postgres (pg_cron)
-- runs settle_day_results.
revoke all on function public.clown_photo_path(uuid, text) from public, anon, authenticated;
revoke all on function public.settle_day_results(timestamptz) from public, anon, authenticated;

grant execute on function public.set_my_timezone(text) to authenticated;
grant execute on function public.set_share_day_results(boolean) to authenticated;
-- The RLS policies call is_unblocked_friend and shares_day_results as the caller. Thus authenticated needs execute.
grant execute on function public.is_unblocked_friend(uuid) to authenticated;
grant execute on function public.shares_day_results(uuid) to authenticated;
grant execute on function public.react_to_alert(uuid, text) to authenticated;
grant execute on function public.end_crew_session(text, text, timestamptz, timestamptz) to authenticated;
grant execute on function public.attach_alert_photo(text) to authenticated;
grant execute on function public.delete_my_account() to authenticated;

-- ---------------------------------------------------------------------------
-- Schedule
-- ---------------------------------------------------------------------------

-- Each hour at minute 5. A second run of this migration replaces the job.
select cron.unschedule(jobid) from cron.job where jobname = 'settle_day_results';
select cron.schedule('settle_day_results', '5 * * * *', $$select public.settle_day_results()$$);
