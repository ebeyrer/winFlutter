-- The push event cascades on remove_friend, so keep the cooldown separately.
create table public.friend_request_cooldowns (
  requester_id uuid references auth.users on delete cascade,
  addressee_id uuid references auth.users on delete cascade,
  notified_at timestamptz not null,
  primary key (requester_id, addressee_id)
);
alter table public.friend_request_cooldowns enable row level security;
revoke all on public.friend_request_cooldowns from public, anon, authenticated;
insert into public.friend_request_cooldowns
select requester_id, addressee_id, max(created_at)
from public.friend_request_events where created_at > now() - interval '7 days'
group by requester_id, addressee_id;

select cron.schedule('purge_friend_request_cooldowns', '37 3 * * *',
  $$delete from public.friend_request_cooldowns where notified_at <= now() - interval '7 days'$$);

alter policy profiles_select_authenticated on public.profiles using (
  user_id = auth.uid() or exists (
    select from public.friendships f where (
      f.status in ('pending', 'accepted')
      -- The client shows uncancelled outgoing declines as still pending.
      or (f.status = 'declined' and f.requester_id = auth.uid() and not f.requester_cancelled)
    )
      and (f.requester_id, f.addressee_id) in ((auth.uid(), user_id), (user_id, auth.uid()))
  )
);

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
    raise exception 'request_not_allowed' using errcode = '42501';
  end if;

  if exists (
    select 1
    from public.blocks b
    where (b.blocker_id = v_me and b.blocked_id = p_addressee)
       or (b.blocker_id = p_addressee and b.blocked_id = v_me)
  ) then
    raise exception 'request_not_allowed' using errcode = '42501';
  end if;

  if not (select ok from public.rate_limit_check('friend_request:' || v_me, 3600, 20))
     or not (select ok from public.rate_limit_check('friend_request_day:' || v_me, 86400, 100)) then
    raise exception 'rate_limit' using errcode = 'PT429';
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
          requester_cancelled = false,
          updated_at = now()
      where id = v_row.id
      returning * into v_row;
    else
      update public.friendships
      set requester_id = v_me,
          addressee_id = p_addressee,
          status = 'pending',
          declined_at = null,
          requester_cancelled = false,
          updated_at = now()
      where id = v_row.id
      returning * into v_row;
      v_notify := true;
    end if;
  end if;

  if v_notify then
    insert into public.friend_request_cooldowns values (v_me, p_addressee, now())
    on conflict (requester_id, addressee_id) do update set notified_at = now()
      where friend_request_cooldowns.notified_at <= now() - interval '7 days';
    if not found then return v_row; end if;
    insert into public.friend_request_events (friendship_id, requester_id, addressee_id)
    values (v_row.id, v_row.requester_id, v_row.addressee_id);
  end if;

  return v_row;
end;
$$;
