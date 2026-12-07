-- Migration: Social graph (v1) — profiles, friendships, blocks
--
-- Purpose:
-- - Give each user a unique username for the social features.
-- - Keep friend requests and friendships (one row for each pair of users).
-- - Let a user block another user.
-- - Record each friend request that must send a push (friend_request_events).
--   A later migration adds a trigger on that table.
--
-- Security:
-- - Clients read profiles, friendships and blocks through RLS.
-- - Clients write friendships and blocks only through the RPCs below.
-- - A client can update only display_name and discoverable_by_email on the own profile.
--
-- Apply with Supabase CLI:
--   supabase db push

create extension if not exists citext with schema extensions;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table if not exists public.profiles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  -- Qualified type name: the migration does not depend on the search_path.
  username extensions.citext not null unique,
  display_name text,
  discoverable_by_email boolean not null default true,
  created_at timestamptz not null default now(),
  constraint profiles_username_format check (username::text ~ '^[a-z0-9_]{3,20}$'),
  constraint profiles_display_name_length check (
    display_name is null or char_length(display_name) between 1 and 50
  )
);

create table if not exists public.friendships (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references auth.users (id) on delete cascade,
  addressee_id uuid not null references auth.users (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined')),
  declined_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint friendships_not_self check (requester_id <> addressee_id)
);

-- One row for each pair of users, in either direction.
create unique index if not exists friendships_pair_key
  on public.friendships (least(requester_id, addressee_id), greatest(requester_id, addressee_id));
create index if not exists friendships_requester_id_idx on public.friendships (requester_id);
create index if not exists friendships_addressee_id_idx on public.friendships (addressee_id);

create table if not exists public.blocks (
  blocker_id uuid not null references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  constraint blocks_not_self check (blocker_id <> blocked_id)
);

create index if not exists blocks_blocked_id_idx on public.blocks (blocked_id);

-- One row for each friend request that must send a push.
create table if not exists public.friend_request_events (
  id uuid primary key default gen_random_uuid(),
  friendship_id uuid not null references public.friendships (id) on delete cascade,
  requester_id uuid not null references auth.users (id) on delete cascade,
  addressee_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create index if not exists friend_request_events_friendship_id_idx
  on public.friend_request_events (friendship_id);

-- ---------------------------------------------------------------------------
-- Privileges and RLS
-- ---------------------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.friendships enable row level security;
alter table public.blocks enable row level security;
alter table public.friend_request_events enable row level security;

-- The default privileges of Supabase give all table privileges to anon and
-- authenticated. Remove them, then give back only the necessary privileges.
revoke all on table public.profiles from anon, authenticated;
revoke all on table public.friendships from anon, authenticated;
revoke all on table public.blocks from anon, authenticated;
revoke all on table public.friend_request_events from anon, authenticated;

grant select on table public.profiles to authenticated;
grant update (display_name, discoverable_by_email) on table public.profiles to authenticated;
grant select on table public.friendships to authenticated;
grant select on table public.blocks to authenticated;
-- friend_request_events: no client privileges and no policies.

drop policy if exists "profiles_select_authenticated" on public.profiles;
create policy "profiles_select_authenticated"
on public.profiles
for select
to authenticated
using (true);

drop policy if exists "profiles_update_own" on public.profiles;
create policy "profiles_update_own"
on public.profiles
for update
to authenticated
using (auth.uid() = user_id)
with check (auth.uid() = user_id);

drop policy if exists "friendships_select_parties" on public.friendships;
create policy "friendships_select_parties"
on public.friendships
for select
to authenticated
using (auth.uid() = requester_id or auth.uid() = addressee_id);

-- Only the blocker can see a block (spec 7.10). The blocked user gets no signal.
drop policy if exists "blocks_select_blocker" on public.blocks;
create policy "blocks_select_blocker"
on public.blocks
for select
to authenticated
using (auth.uid() = blocker_id);

-- ---------------------------------------------------------------------------
-- user_feedback: add the kind user_report
-- ---------------------------------------------------------------------------

-- Drop each check constraint on user_feedback that uses the kind column.
-- The name of the inline constraint is not fixed, thus find it in pg_constraint.
do $$
declare
  v_name text;
begin
  for v_name in
    select c.conname
    from pg_constraint c
    where c.conrelid = 'public.user_feedback'::regclass
      and c.contype = 'c'
      and pg_get_constraintdef(c.oid) ilike '%kind%'
  loop
    execute format('alter table public.user_feedback drop constraint %I', v_name);
  end loop;
end
$$;

alter table public.user_feedback
  add constraint user_feedback_kind_check
  check (kind in ('bug', 'improvement', 'user_report'));

-- ---------------------------------------------------------------------------
-- Helper: are_friends
-- ---------------------------------------------------------------------------

-- Security invoker on purpose. In a security definer function (owner postgres)
-- it sees all rows. For a client, RLS limits it to the rows of the caller.
-- Thus a client cannot learn the friends of other users.
create or replace function public.are_friends(a uuid, b uuid)
returns boolean
language sql
stable
set search_path = public
as $$
  select exists (
    select 1
    from public.friendships f
    where a is not null
      and b is not null
      and f.status = 'accepted'
      and least(f.requester_id, f.addressee_id) = least(a, b)
      and greatest(f.requester_id, f.addressee_id) = greatest(a, b)
  );
$$;

-- ---------------------------------------------------------------------------
-- RPC: claim_username
-- ---------------------------------------------------------------------------

-- Make or change the profile of the caller. The username is stored in lowercase.
create or replace function public.claim_username(p_username text, p_display_name text)
returns public.profiles
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_username text := lower(trim(coalesce(p_username, '')));
  v_display_name text := nullif(trim(coalesce(p_display_name, '')), '');
  v_row public.profiles;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if v_username !~ '^[a-z0-9_]{3,20}$' then
    raise exception 'invalid_username' using errcode = '22023';
  end if;

  -- A username of another user causes a unique_violation (23505).
  insert into public.profiles (user_id, username, display_name)
  values (v_me, v_username, v_display_name)
  on conflict (user_id) do update
    set username = excluded.username,
        display_name = excluded.display_name
  returning * into v_row;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: search_profiles
-- ---------------------------------------------------------------------------

-- Prefix search on username. The result excludes the caller and blocks in either direction.
create or replace function public.search_profiles(p_query text)
returns setof public.profiles
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_query text := lower(trim(coalesce(p_query, '')));
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if v_query = '' then
    return;
  end if;

  -- starts_with has no wildcards. Thus "_" in the query is a literal character.
  return query
    select p.*
    from public.profiles p
    where starts_with(p.username::text, v_query)
      and p.user_id <> v_me
      and not exists (
        select 1
        from public.blocks b
        where (b.blocker_id = v_me and b.blocked_id = p.user_id)
           or (b.blocker_id = p.user_id and b.blocked_id = v_me)
      )
    order by p.username::text
    limit 20;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: send_friend_request
-- ---------------------------------------------------------------------------

-- Rules:
-- - No row for the pair: insert a pending row and a push event.
-- - Pending or accepted row: return the row. Make no change and no push event.
-- - Declined row, same requester: set the row to pending. Make a push event
--   only if the decline is older than 7 days.
-- - Declined row, the caller was the addressee: change the direction of the row,
--   set it to pending and make a push event. The 7-day rule protects only the
--   user who declined.
create or replace function public.send_friend_request(p_addressee uuid)
returns public.friendships
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.friendships;
  v_notify boolean := false;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_addressee is null or p_addressee = v_me then
    raise exception 'invalid_target' using errcode = '22023';
  end if;

  if not exists (select 1 from public.profiles where user_id = v_me) then
    raise exception 'profile_required' using errcode = 'P0002';
  end if;

  if not exists (select 1 from public.profiles where user_id = p_addressee) then
    raise exception 'profile_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1
    from public.blocks b
    where (b.blocker_id = v_me and b.blocked_id = p_addressee)
       or (b.blocker_id = p_addressee and b.blocked_id = v_me)
  ) then
    raise exception 'request_not_allowed' using errcode = '42501';
  end if;

  select * into v_row
  from public.friendships f
  where least(f.requester_id, f.addressee_id) = least(v_me, p_addressee)
    and greatest(f.requester_id, f.addressee_id) = greatest(v_me, p_addressee)
  for update;

  if not found then
    insert into public.friendships (requester_id, addressee_id, status)
    values (v_me, p_addressee, 'pending')
    returning * into v_row;
    v_notify := true;
  elsif v_row.status = 'declined' then
    if v_row.requester_id = v_me then
      v_notify := v_row.declined_at is null
        or v_row.declined_at <= now() - interval '7 days';
      update public.friendships
      set status = 'pending',
          updated_at = now()
      where id = v_row.id
      returning * into v_row;
    else
      update public.friendships
      set requester_id = v_me,
          addressee_id = p_addressee,
          status = 'pending',
          declined_at = null,
          updated_at = now()
      where id = v_row.id
      returning * into v_row;
      v_notify := true;
    end if;
  end if;

  if v_notify then
    insert into public.friend_request_events (friendship_id, requester_id, addressee_id)
    values (v_row.id, v_row.requester_id, v_row.addressee_id);
  end if;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: respond_friend_request
-- ---------------------------------------------------------------------------

-- Only the addressee can accept or decline a pending request.
-- A decline keeps the row with declined_at for the 7-day push rule.
create or replace function public.respond_friend_request(p_friendship uuid, p_accept boolean)
returns public.friendships
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_row public.friendships;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_accept is null then
    raise exception 'invalid_argument' using errcode = '22023';
  end if;

  select * into v_row
  from public.friendships
  where id = p_friendship
  for update;

  if not found or v_row.addressee_id <> v_me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if v_row.status <> 'pending' then
    raise exception 'not_pending' using errcode = '22023';
  end if;

  if p_accept then
    update public.friendships
    set status = 'accepted',
        declined_at = null,
        updated_at = now()
    where id = v_row.id
    returning * into v_row;
  else
    update public.friendships
    set status = 'declined',
        declined_at = now(),
        updated_at = now()
    where id = v_row.id
    returning * into v_row;
  end if;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: remove_friend
-- ---------------------------------------------------------------------------

-- Remove a friend, or cancel a pending request (either user can do this).
-- A declined row stays, because it holds the 7-day push rule.
-- A pending request after a decline goes back to declined. Thus a cancel
-- followed by a new request cannot skip the 7-day rule.
create or replace function public.remove_friend(p_other uuid)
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

  if p_other is null or p_other = v_me then
    raise exception 'invalid_target' using errcode = '22023';
  end if;

  update public.friendships
  set status = 'declined',
      updated_at = now()
  where least(requester_id, addressee_id) = least(v_me, p_other)
    and greatest(requester_id, addressee_id) = greatest(v_me, p_other)
    and status = 'pending'
    and declined_at is not null;

  delete from public.friendships
  where least(requester_id, addressee_id) = least(v_me, p_other)
    and greatest(requester_id, addressee_id) = greatest(v_me, p_other)
    and status <> 'declined';
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: block_user / unblock_user
-- ---------------------------------------------------------------------------

-- A block also deletes the accepted row and a first-time pending row for the pair.
-- A row with a decline (status declined, or pending with declined_at) stays
-- as declined, because it holds the 7-day push rule. Thus a block followed
-- by an unblock cannot skip that rule. While the block exists,
-- send_friend_request rejects requests in both directions.
create or replace function public.block_user(p_other uuid)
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

  if p_other is null or p_other = v_me then
    raise exception 'invalid_target' using errcode = '22023';
  end if;

  insert into public.blocks (blocker_id, blocked_id)
  values (v_me, p_other)
  on conflict (blocker_id, blocked_id) do nothing;

  -- A request again after a decline goes back to declined (same as remove_friend).
  update public.friendships
  set status = 'declined',
      updated_at = now()
  where least(requester_id, addressee_id) = least(v_me, p_other)
    and greatest(requester_id, addressee_id) = greatest(v_me, p_other)
    and status = 'pending'
    and declined_at is not null;

  delete from public.friendships
  where least(requester_id, addressee_id) = least(v_me, p_other)
    and greatest(requester_id, addressee_id) = greatest(v_me, p_other)
    and status <> 'declined';
end;
$$;

create or replace function public.unblock_user(p_other uuid)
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

  delete from public.blocks
  where blocker_id = v_me
    and blocked_id = p_other;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: match_contacts
-- ---------------------------------------------------------------------------

-- Compare normalized emails with auth.users.email. The function stores no email.
-- The result has only user_id, username and display_name. discoverable_by_email
-- is always true in the result, and created_at is null.
-- Limits: 2000 emails for each call, 5 calls for each 3600 s for each user.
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

-- ---------------------------------------------------------------------------
-- Function privileges
-- ---------------------------------------------------------------------------

-- The default privileges of Supabase give execute to anon. Remove it.
revoke all on function public.are_friends(uuid, uuid) from public, anon;
revoke all on function public.claim_username(text, text) from public, anon;
revoke all on function public.search_profiles(text) from public, anon;
revoke all on function public.send_friend_request(uuid) from public, anon;
revoke all on function public.respond_friend_request(uuid, boolean) from public, anon;
revoke all on function public.remove_friend(uuid) from public, anon;
revoke all on function public.block_user(uuid) from public, anon;
revoke all on function public.unblock_user(uuid) from public, anon;
revoke all on function public.match_contacts(text[]) from public, anon;

grant execute on function public.are_friends(uuid, uuid) to authenticated;
grant execute on function public.claim_username(text, text) to authenticated;
grant execute on function public.search_profiles(text) to authenticated;
grant execute on function public.send_friend_request(uuid) to authenticated;
grant execute on function public.respond_friend_request(uuid, boolean) to authenticated;
grant execute on function public.remove_friend(uuid) to authenticated;
grant execute on function public.block_user(uuid) to authenticated;
grant execute on function public.unblock_user(uuid) to authenticated;
grant execute on function public.match_contacts(text[]) to authenticated;
