-- Manual only, invoked by tools/app_review_demo.py with two Auth IDs.
begin;
set local timezone = 'America/Indiana/Indianapolis';
select set_config('demo.reviewer', :'reviewer', true),
       set_config('demo.friend', :'friend', true);

do $$
declare
  me uuid := current_setting('demo.reviewer')::uuid;
  pal uuid := current_setting('demo.friend')::uuid;
  habit uuid := gen_random_uuid();
  tracker uuid := gen_random_uuid();
  alert uuid := gen_random_uuid();
  session text := 'review-' || me;
  started timestamptz := now() - interval '5 days';
  d date;
  won boolean;
  titles text[] := array['Outline the workshop', 'Edit the slides', 'Practice the opening',
                         'Review attendee questions', 'Update the handout'];
begin
  perform pg_advisory_xact_lock(hashtext(me::text));
  if not exists (select from auth.users where id = me and raw_app_meta_data->>'wty_review' = 'reviewer')
     or not exists (select from auth.users where id = pal and raw_app_meta_data->>'wty_review' = 'friend-' || me) then
    raise exception 'Check the demo accounts and database project';
  end if;

  -- This session is the completion marker. Preserve subsequent reviewer edits.
  if exists (select from public.crew_sessions where session_id = session and owner_id = me) then
    return;
  end if;

  insert into public.profiles(user_id, username, display_name, discoverable_by_email)
  values (me, 'alex_' || left(me::text, 8), 'Alex Morgan', false),
         (pal, 'sam_' || left(pal::text, 8), 'Sam Lee', false);
  insert into public.friendships(requester_id, addressee_id, status, created_at)
  values (me, pal, 'accepted', now() - interval '15 days');

  insert into public.habits(id, user_id, name, created_at)
  values (habit, me, 'Walk after lunch', current_date - 14);
  insert into public.trackers(id, user_id, name, items, created_at)
  values (tracker, me, 'Movement',
          '[{"key":"walk","emoji":"👟","description":"Lunch walk","targetCadence":"daily","targetValue":1}]',
          current_date - 14);
  insert into public.notes(user_id, title, content)
  values (me, 'Workshop checklist', 'Print handouts, test the projector and leave ten minutes for questions.');

  for i in 0..14 loop
    d := current_date - i;
    won := i not in (0, 5, 9, 12);
    insert into public.tasks(user_id, title, type, date, completed, created_at, updated_at)
    values (me, 'Read one chapter', 'must-win', d, true, d, d),
           (me, titles[1 + i % 5], 'must-win', d, won, d, d);
    if i > 0 then
      insert into public.day_results(user_id, date, result, must_wins_total, must_wins_done, settled_at)
      values (me, d, case when won then 'win' else 'loss' end, 2, 1 + won::int, d + 1);
      insert into public.habit_completions(habit_id, date, completed, created_at)
      values (habit, d, i % 4 <> 0, d);
      insert into public.tracker_tallies(user_id, tracker_id, item_key, date, count)
      values (me, tracker, 'walk', d::text, (i % 4 <> 0)::int);
    end if;
  end loop;

  insert into public.crew_sessions(session_id, owner_id, task_title, started_at,
      planned_end_at, last_heartbeat_at, ended_at, end_reason)
  values (session, me, titles[1], started, started + interval '25 minutes',
          started + interval '15 minutes', started + interval '15 minutes', 'early_exit');
  insert into public.crew_members(session_id, member_id, status, responded_at)
  values (session, pal, 'in', started);
  insert into public.quit_alerts(id, session_id, owner_id, kind, minutes_in, minutes_left, task_title, created_at)
  values (alert, session, me, 'early_exit', 15, 10, titles[1], started + interval '15 minutes');
  update public.crew_sessions set alert_id = alert where session_id = session;
  insert into public.reactions(alert_id, reactor_id, reaction_key, created_at)
  values (alert, pal, 'try_again', started + interval '17 minutes');
  insert into public.crew_streaks(user_low, user_high, current, best, last_day)
  values (least(me, pal), greatest(me, pal), 4, 4, current_date - 1);
end $$;
commit;
