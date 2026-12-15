-- Migration: push, privacy and content filter fixes (App Review 1.2 / 5.1)
--
-- What it does:
-- 1. exit_closed push: when an exit request stops being pending (approved,
--    withdrawn, expired, used), a table trigger calls social_push with type
--    'exit_closed'. The push has the same apns-collapse-id as the request, so
--    it replaces the request on the lock screen. A stale request cannot then
--    be answered silently (respond_exit_request already raises
--    request_closed; the app shows a message).
-- 2. Content filter (Guideline 1.2): a small blocklist table, the function
--    content_is_objectionable(text) and BEFORE INSERT/UPDATE triggers on
--    profiles (username, display_name), crew_sessions (stake_charity) and
--    exit_requests (reason). A match raises 'objectionable_content'
--    (errcode 22023, detail = the field). The app maps it to a friendly
--    message.
-- 3. Reports with content: report_content(...) stores a user report with the
--    alert id, the photo path and a snapshot of the alert text. A reported
--    photo is kept for review: quit_alerts.photo_reported_at marks it, and
--    the Edge Function clown_photo_expiry moves it to "review/<path>" (no
--    client can read it) instead of deleting it. The path goes to
--    quit_alerts.review_photo_path.
--
-- Quiet hours (22:00 to 08:00 in the recipient's time zone) need no SQL:
-- social_push reads day_settings.timezone and writes push_outbox rows with a
-- release_after at 08:00 local time.
--
-- This migration does not replace any crew session function (end_crew_session,
-- request_exit, respond_exit_request, remove_friend, streak functions). It
-- uses table triggers only.

-- ---------------------------------------------------------------------------
-- 1. exit_closed push
-- ---------------------------------------------------------------------------

create or replace function public.social_push_exit_closed_trigger()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.status = 'pending' and new.status is distinct from 'pending' then
    perform public.notify_social_push('exit_closed', new.id::text);
  end if;
  return new;
end;
$$;

revoke all on function public.social_push_exit_closed_trigger() from public, anon, authenticated;

drop trigger if exists exit_requests_push_after_close on public.exit_requests;
create trigger exit_requests_push_after_close
after update of status on public.exit_requests
for each row
when (old.status = 'pending' and new.status is distinct from 'pending')
execute function public.social_push_exit_closed_trigger();

-- ---------------------------------------------------------------------------
-- 2. Content filter
-- ---------------------------------------------------------------------------

-- match_mode:
-- - 'substring': the term matches anywhere in the compact text (lowercase,
--   leetspeak folded, only letters). For terms that are almost never part of
--   a harmless word.
-- - 'word': the term matches a whole word of the normalized text (lowercase,
--   leetspeak folded, other characters become spaces).
-- An admin can add rows in the dashboard. No client can read or write it.
create table if not exists public.content_blocklist (
  term text primary key check (term ~ '^[a-z ]{2,40}$'),
  match_mode text not null default 'word' check (match_mode in ('substring', 'word')),
  created_at timestamptz not null default now()
);

alter table public.content_blocklist enable row level security;
revoke all on table public.content_blocklist from anon, authenticated;

insert into public.content_blocklist (term, match_mode) values
  -- Slurs and hate.
  ('nigger', 'substring'),
  ('nigga', 'substring'),
  ('faggot', 'substring'),
  ('fag', 'word'),
  ('kike', 'word'),
  ('spic', 'word'),
  ('chink', 'word'),
  ('wetback', 'substring'),
  ('tranny', 'substring'),
  ('retard', 'substring'),
  ('nazi', 'word'),
  ('hitler', 'substring'),
  ('kkk', 'word'),
  ('white power', 'word'),
  ('heil', 'word'),
  -- Sexual and profane.
  ('fuck', 'substring'),
  ('cunt', 'substring'),
  ('shit', 'word'),
  ('bullshit', 'substring'),
  ('bitch', 'substring'),
  ('whore', 'substring'),
  ('slut', 'substring'),
  ('asshole', 'substring'),
  ('dick', 'word'),
  ('cock', 'word'),
  ('pussy', 'word'),
  ('twat', 'word'),
  ('porn', 'substring'),
  ('rape', 'word'),
  ('rapist', 'substring'),
  ('pedo', 'word'),
  ('pedophile', 'substring'),
  -- Self-harm taunts.
  ('kys', 'word'),
  ('kill yourself', 'word'),
  ('killyourself', 'substring')
on conflict (term) do nothing;

-- True when p_text contains a blocklisted term. Null or empty text is fine.
create or replace function public.content_is_objectionable(p_text text)
returns boolean
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_folded text;
  v_words text;
  v_compact text;
begin
  if p_text is null or btrim(p_text) = '' then
    return false;
  end if;

  -- Lowercase, then fold common leetspeak.
  v_folded := translate(lower(p_text), '013457@$!', 'oieastasi');
  -- Words: every run of non-letters becomes one space.
  v_words := ' ' || btrim(regexp_replace(v_folded, '[^a-z]+', ' ', 'g')) || ' ';
  -- Compact: letters only ("f_u.c k" -> "fuck").
  v_compact := regexp_replace(v_folded, '[^a-z]+', '', 'g');

  return exists (
    select 1
    from public.content_blocklist b
    where (b.match_mode = 'substring' and strpos(v_compact, replace(b.term, ' ', '')) > 0)
       or (b.match_mode = 'word' and strpos(v_words, ' ' || b.term || ' ') > 0)
  );
end;
$$;

revoke all on function public.content_is_objectionable(text) from public, anon;
grant execute on function public.content_is_objectionable(text) to authenticated;

-- Raises objectionable_content when the text matches.
create or replace function public.assert_clean_content(p_text text, p_field text)
returns void
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if public.content_is_objectionable(p_text) then
    raise exception 'objectionable_content'
      using errcode = '22023',
            detail = p_field,
            hint = 'Choose different words.';
  end if;
end;
$$;

revoke all on function public.assert_clean_content(text, text) from public, anon, authenticated;

create or replace function public.profiles_content_filter()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' or new.username is distinct from old.username then
    perform public.assert_clean_content(new.username::text, 'username');
  end if;
  if tg_op = 'INSERT' or new.display_name is distinct from old.display_name then
    perform public.assert_clean_content(new.display_name, 'display_name');
  end if;
  return new;
end;
$$;

create or replace function public.crew_sessions_content_filter()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' or new.stake_charity is distinct from old.stake_charity then
    perform public.assert_clean_content(new.stake_charity, 'stake_charity');
  end if;
  return new;
end;
$$;

create or replace function public.exit_requests_content_filter()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' or new.reason is distinct from old.reason then
    perform public.assert_clean_content(new.reason, 'reason');
  end if;
  return new;
end;
$$;

revoke all on function public.profiles_content_filter() from public, anon, authenticated;
revoke all on function public.crew_sessions_content_filter() from public, anon, authenticated;
revoke all on function public.exit_requests_content_filter() from public, anon, authenticated;

drop trigger if exists profiles_content_filter on public.profiles;
create trigger profiles_content_filter
before insert or update of username, display_name on public.profiles
for each row execute function public.profiles_content_filter();

drop trigger if exists crew_sessions_content_filter on public.crew_sessions;
create trigger crew_sessions_content_filter
before insert or update of stake_charity on public.crew_sessions
for each row execute function public.crew_sessions_content_filter();

drop trigger if exists exit_requests_content_filter on public.exit_requests;
create trigger exit_requests_content_filter
before insert or update of reason on public.exit_requests
for each row execute function public.exit_requests_content_filter();

-- ---------------------------------------------------------------------------
-- 3. Reports with content, and reported photos kept for review
-- ---------------------------------------------------------------------------

alter table public.quit_alerts
  add column if not exists photo_reported_at timestamptz,
  add column if not exists review_photo_path text;

-- report_content: one user report. The alert (optional) must be readable by
-- the caller under the same rules as the quit_alerts select policy, and its
-- owner must be the reported user. p_photo_path is accepted only when it is
-- the alert's own photo. A photo that is still there is marked for review.
create or replace function public.report_content(
  p_reported_user uuid,
  p_reason text,
  p_alert_id uuid default null,
  p_photo_path text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_alert public.quit_alerts;
  v_photo text;
  v_context jsonb;
  v_id uuid;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_reported_user is null or p_reported_user = v_me then
    raise exception 'invalid_report' using errcode = '22023';
  end if;
  if v_reason is null or char_length(v_reason) > 280 then
    raise exception 'invalid_report' using errcode = '22023';
  end if;

  v_context := jsonb_build_object('reported_user_id', p_reported_user);

  if p_alert_id is not null then
    select * into v_alert from public.quit_alerts where id = p_alert_id;
    if not found
      or v_alert.owner_id <> p_reported_user
      or not (
        (v_alert.kind <> 'lost_day' and public.is_crew_member(v_alert.session_id))
        or (v_alert.kind = 'lost_day' and public.is_unblocked_friend(v_alert.owner_id))
        or (v_alert.kind = 'early_exit' and v_alert.escalation_level = 3
            and public.is_unblocked_friend(v_alert.owner_id))
      )
    then
      raise exception 'alert_not_found' using errcode = 'P0002';
    end if;

    v_photo := v_alert.photo_path;
    if p_photo_path is not null and p_photo_path is distinct from v_photo then
      -- A stale or foreign path: keep the alert's own photo only.
      p_photo_path := null;
    end if;

    v_context := v_context || jsonb_build_object(
      'alert_id', v_alert.id,
      'alert_kind', v_alert.kind,
      'session_id', v_alert.session_id,
      'task_title', v_alert.task_title,
      'photo_path', v_photo,
      'alert_created_at', v_alert.created_at
    );

    if v_photo is not null then
      update public.quit_alerts
      set photo_reported_at = coalesce(photo_reported_at, now())
      where id = v_alert.id;
    end if;
  end if;

  insert into public.user_feedback (user_id, kind, description, context)
  values (v_me, 'user_report', v_reason, v_context)
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.report_content(uuid, text, uuid, text) from public, anon;
grant execute on function public.report_content(uuid, text, uuid, text) to authenticated;
