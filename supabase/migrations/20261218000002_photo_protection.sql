-- Protect evidence immediately, even when the Storage worker is down.
-- Outside the PostgREST schemas. Only the stored policy needs to resolve it.
create schema photo_policy;
revoke all on schema photo_policy from public, anon, authenticated;
create function photo_policy.is_locked(p_path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select from public.quit_alerts
    where owner_id = auth.uid() and photo_reported_at is not null
      and (photo_path = p_path or review_photo_path = 'review/' || p_path))
$$;
revoke all on function photo_policy.is_locked(text) from public, anon;
grant execute on function photo_policy.is_locked(text) to authenticated;

alter policy clown_photos_insert_own on storage.objects with check (
  bucket_id = 'clown-photos' and not photo_policy.is_locked(name)
  and (storage.foldername(name))[1] = auth.uid()::text
  and array_length(storage.foldername(name), 1) = 1
);

drop policy if exists "clown_photos_delete_own" on storage.objects;
create policy "clown_photos_delete_own"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'clown-photos' and not photo_policy.is_locked(name)
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists "clown_photos_update_own" on storage.objects;
create policy "clown_photos_update_own"
on storage.objects
for update
to authenticated
using (
  bucket_id = 'clown-photos' and not photo_policy.is_locked(name)
  and (storage.foldername(name))[1] = auth.uid()::text
)
with check (
  bucket_id = 'clown-photos' and not photo_policy.is_locked(name)
  and (storage.foldername(name))[1] = auth.uid()::text
  and array_length(storage.foldername(name), 1) = 1
);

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
      where a.photo_path = objects.name and a.photo_expires_at > now()
    )
  )
);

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

  if not (select ok from public.rate_limit_check('report:' || v_me, 3600, 20)) then
    raise exception 'rate_limit' using errcode = 'PT429';
  end if;

  v_context := jsonb_build_object('reported_user_id', p_reported_user);

  if p_alert_id is not null then
    select * into v_alert from public.quit_alerts where id = p_alert_id;
    if not found
      or v_alert.owner_id <> p_reported_user
      or not (
        (v_alert.kind <> 'lost_day' and public.is_crew_in(v_alert.session_id))
        or (v_alert.kind = 'lost_day' and public.shares_day_results(v_alert.owner_id) and public.is_unblocked_friend(v_alert.owner_id))
        or (v_alert.kind = 'early_exit' and v_alert.escalation_level = 3
            and public.is_unblocked_friend(v_alert.owner_id) and public.i_want_friend_struggles())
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
      where id = v_alert.id and photo_reported_at is null;
      if found then
        perform public.call_edge_function('clown_photo_expiry', '{}'::jsonb);
      end if;
    end if;
  end if;

  insert into public.user_feedback (user_id, kind, description, context)
  values (v_me, 'user_report', v_reason, v_context)
  returning id into v_id;

  return v_id;
end;
$$;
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
       and (a.photo_expires_at <= v_now or a.photo_reported_at is not null))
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

alter policy user_feedback_insert_own on public.user_feedback
  with check (auth.uid() = user_id and kind <> 'user_report'
    and coalesce(octet_length(context::text), 0) <= 16384);
