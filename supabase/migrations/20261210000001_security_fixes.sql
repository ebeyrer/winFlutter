-- Security fixes from the review on 2026-12-09.
--
-- 1. rate_limit_check: only the service role and SECURITY DEFINER functions
--    may call it. Before, Supabase default privileges let anon and
--    authenticated call it, so a user could use up the limits of another user.
-- 2. note_templates: a user cannot insert a system template. Before, a user
--    could insert a row with is_system = true, and all users saw it.
-- 3. clown-photos: a user can delete the files in the own folder. Before,
--    storage had no delete policy, so account deletion left the files.
-- 4. match_contacts: match only confirmed emails, and new profiles are not
--    found by email until the user turns it on.

-- ---------------------------------------------------------------------------
-- 1. rate_limit_check
-- ---------------------------------------------------------------------------
revoke execute on function public.rate_limit_check(text, integer, integer)
  from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. note_templates
-- ---------------------------------------------------------------------------
drop policy if exists "note_templates_insert_own" on public.note_templates;
create policy "note_templates_insert_own"
on public.note_templates
for insert
with check (auth.uid() = user_id and is_system = false);

-- ---------------------------------------------------------------------------
-- 3. clown-photos delete
-- ---------------------------------------------------------------------------
drop policy if exists "clown_photos_delete_own" on storage.objects;
create policy "clown_photos_delete_own"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'clown-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
);

-- ---------------------------------------------------------------------------
-- 4. match_contacts
-- ---------------------------------------------------------------------------
-- Existing profiles keep their current value. Only new profiles change.
alter table public.profiles
  alter column discoverable_by_email set default false;

create or replace function public.match_contacts(p_emails text[])
returns setof public.profiles
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_ok boolean;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if coalesce(cardinality(p_emails), 0) > 2000 then
    raise exception 'too_many_emails' using errcode = '22023';
  end if;

  select r.ok into v_ok
  from public.rate_limit_check('match_contacts:' || v_me::text, 3600, 5) r;

  -- PostgREST sends the PT429 code as HTTP status 429.
  if not coalesce(v_ok, false) then
    raise exception 'rate_limited' using errcode = 'PT429';
  end if;

  return query
    select p.user_id, p.username, p.display_name, p.discoverable_by_email, null::timestamptz
    from public.profiles p
    join auth.users u on u.id = p.user_id
    where lower(u.email) in (
        select lower(trim(e))
        from unnest(p_emails) as e
        where e is not null
      )
      -- An unconfirmed email can belong to another person.
      and u.email_confirmed_at is not null
      and p.discoverable_by_email
      and p.user_id <> v_me
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = v_me and b.blocked_id = p.user_id)
           or (b.blocker_id = p.user_id and b.blocked_id = v_me)
      )
    order by p.username::text;
end;
$$;
