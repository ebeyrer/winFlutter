alter policy admin_users_select_admin on public.admin_users using (public.is_admin());

-- Apply the existing social content filter to titles shared with the crew.
create or replace function public.crew_sessions_content_filter()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.stake_charity is distinct from old.stake_charity then
    perform public.assert_clean_content(new.stake_charity, 'stake_charity');
  end if;
  if tg_op = 'INSERT' or new.task_title is distinct from old.task_title then
    perform public.assert_clean_content(new.task_title, 'task_title');
  end if;
  return new;
end;
$$;
drop trigger crew_sessions_content_filter on public.crew_sessions;
create trigger crew_sessions_content_filter
before insert or update of stake_charity, task_title on public.crew_sessions
for each row execute function public.crew_sessions_content_filter();

-- Respect current sharing for old loss alerts and their reactions.
drop policy quit_alerts_select_owner_member_or_friend on public.quit_alerts;
create policy "quit_alerts_select_owner_member_or_friend"
on public.quit_alerts
for select
to authenticated
using (
  auth.uid() = owner_id
  or (kind <> 'lost_day' and public.is_crew_in(session_id))
  or (kind = 'lost_day' and public.shares_day_results(owner_id) and public.is_unblocked_friend(owner_id))
  or (
    kind = 'early_exit'
    and escalation_level = 3
    and public.is_unblocked_friend(owner_id)
    and public.i_want_friend_struggles()
  )
);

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
          and m.status = 'in'
      )
      -- are_friends is security invoker. Here it runs as the function owner and sees all rows.
      and not (
        v_alert.kind = 'early_exit'
        and v_alert.escalation_level = 3
        and public.are_friends(v_me, v_alert.owner_id)
        and public.wants_friend_struggles(v_me)
      )
    )
    or (v_alert.kind = 'lost_day' and (not public.shares_day_results(v_alert.owner_id)
        or not public.are_friends(v_me, v_alert.owner_id)))
    or not public.no_block_between(v_me, v_alert.owner_id)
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
