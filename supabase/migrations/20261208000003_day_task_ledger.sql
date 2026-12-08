-- Migration: Must-Win ledger for the day results (v1)
--
-- Purpose:
-- - settle_day_results settles yesterday at 03:00 local time. Before 03:00,
--   a user can move an open Must-Win of yesterday to today, delete it,
--   change its type to nice-to-do, or soft delete it. Without a record, the L
--   of yesterday becomes a W or no result.
-- - day_task_ledger keeps a record of each Must-Win that leaves a past day
--   that has no result yet. settle_day_results counts these records.
-- - A change of completed on a past day is still allowed. The app syncs late
--   when it is offline. That is why the 3-hour grace exists. Such a change
--   adds no record.
--
-- Security:
-- - A user reads only the own ledger rows. Clients do not write the ledger.
--   Only the trigger on tasks and the functions below write it.
--
-- Apply with Supabase CLI:
--   supabase db push

-- ---------------------------------------------------------------------------
-- Table: day_task_ledger
-- ---------------------------------------------------------------------------

create table if not exists public.day_task_ledger (
  user_id uuid not null references auth.users (id) on delete cascade,
  -- The local date that the Must-Win had (the same as tasks.date).
  date date not null,
  -- No foreign key. The app deletes task rows, and the record must stay.
  task_id uuid not null,
  -- The completed value at the time of the change.
  completed boolean not null,
  recorded_at timestamptz not null default now(),
  primary key (task_id, date)
);

create index if not exists day_task_ledger_user_date_idx
  on public.day_task_ledger (user_id, date);

alter table public.day_task_ledger enable row level security;

-- The default privileges of Supabase give all table privileges to anon and
-- authenticated. Remove them, then give back only select.
revoke all on table public.day_task_ledger from anon, authenticated;
grant select on table public.day_task_ledger to authenticated;

drop policy if exists "day_task_ledger_select_own" on public.day_task_ledger;
create policy "day_task_ledger_select_own"
on public.day_task_ledger
for select
to authenticated
using (auth.uid() = user_id);

-- ---------------------------------------------------------------------------
-- Trigger: record_must_win_leave
-- ---------------------------------------------------------------------------

-- Before an update or a delete of a task. The function adds a ledger row if
-- all of these conditions are true:
-- - The transaction-local setting app.skip_task_ledger is not 'on'.
--   delete_my_account sets it, because it deletes all tasks and all ledger
--   rows of the user.
-- - The old row is a live Must-Win (type 'must-win', deleted_at is null).
-- - The task leaves the day: a delete, a new date, a new type, or a soft
--   delete.
-- - The old date is before the local today of the user. The time zone comes
--   from day_settings. If it is null or not valid, the function uses 'UTC'.
-- - The auth user exists, and no day_results row exists for the user and
--   the old date.
-- The first record of a task and date stays (on conflict do nothing).
--
-- Speed: a statement can delete many tasks. Thus the cheap checks come
-- first. No local date is later than the UTC date + 1 (the largest offset
-- is +14 hours). Thus a task with a date after the UTC date is never on a
-- past day, and the function stops before it reads other tables. The
-- function does not read pg_timezone_names (a slow view). It catches the
-- error of a time zone name that is not valid.
-- Security definer: clients cannot write day_task_ledger.
create or replace function public.record_must_win_leave()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tz text;
  v_utc_today date := (now() at time zone 'UTC')::date;
  v_today date;
begin
  if coalesce(current_setting('app.skip_task_ledger', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if old.type is distinct from 'must-win' or old.deleted_at is not null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if tg_op = 'UPDATE'
    and new.date is not distinct from old.date
    and new.type is not distinct from old.type
    and new.deleted_at is null
  then
    -- Only completed or other fields change. This is allowed.
    return new;
  end if;

  -- The local today is at most the UTC date + 1. A date after the UTC date
  -- is not before the local today in any time zone.
  if old.date is null or old.date > v_utc_today then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  -- The delete of an auth user cascades to tasks. Then the auth user is
  -- already gone, and a ledger row would break its foreign key.
  if not exists (select 1 from auth.users u where u.id = old.user_id) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if exists (
    select 1
    from public.day_results r
    where r.user_id = old.user_id
      and r.date = old.date
  ) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  select s.timezone into v_tz
  from public.day_settings s
  where s.user_id = old.user_id;

  begin
    v_today := (now() at time zone coalesce(v_tz, 'UTC'))::date;
  exception when others then
    -- The time zone name is not valid.
    v_today := v_utc_today;
  end;

  if old.date < v_today then
    insert into public.day_task_ledger (user_id, date, task_id, completed)
    values (old.user_id, old.date, old.id, old.completed)
    on conflict (task_id, date) do nothing;
  end if;

  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

revoke all on function public.record_must_win_leave() from public, anon, authenticated;

drop trigger if exists record_must_win_leave on public.tasks;
create trigger record_must_win_leave
before update or delete on public.tasks
for each row
execute function public.record_must_win_leave();

-- ---------------------------------------------------------------------------
-- Job: settle_day_results (count the ledger)
-- ---------------------------------------------------------------------------

-- Same as 20261208000002_day_results.sql. Changes:
-- - The Must-Wins of the day also include the ledger rows of that date whose
--   task is no longer a live Must-Win on that date. Thus a user with only
--   ledger rows also gets a result.
-- - The function deletes ledger rows older than 14 days.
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
  -- Clean up: a ledger row older than 14 days has no use. The job settles
  -- only yesterday.
  delete from public.day_task_ledger
  where date < (v_now at time zone 'UTC')::date - 14;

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

    -- The Must-Wins of the day are:
    -- - the live Must-Wins that are still on that date, and
    -- - the ledger rows of that date whose task is no longer a live Must-Win
    --   on that date. A ledger row uses its stored completed value.
    with live as (
      select t.id, t.completed
      from public.tasks t
      where t.user_id = v_profile.user_id
        and t.date = v_day
        and t.type = 'must-win'
        and t.deleted_at is null
    ),
    day_tasks as (
      select l.id, l.completed from live l
      union all
      select g.task_id, g.completed
      from public.day_task_ledger g
      where g.user_id = v_profile.user_id
        and g.date = v_day
        and not exists (select 1 from live l where l.id = g.task_id)
    )
    select count(*)::int, count(*) filter (where d.completed)::int
    into v_total, v_done
    from day_tasks d;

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
-- RPC: delete_my_account (also the ledger)
-- ---------------------------------------------------------------------------

-- Same as 20261208000002_day_results.sql. Changes:
-- - The function sets the transaction-local setting app.skip_task_ledger.
--   Thus the ledger trigger does no work for each deleted task.
-- - The function deletes the day_task_ledger rows of the user.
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
revoke all on function public.settle_day_results(timestamptz) from public, anon, authenticated;

grant execute on function public.delete_my_account() to authenticated;
