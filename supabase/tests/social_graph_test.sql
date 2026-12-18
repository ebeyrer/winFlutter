-- pgTAP tests for the social graph schema (Task 1).
--
-- Run with: supabase test db
--
-- The file runs in one transaction and rolls back at the end.
-- The helpers below live in pg_temp. Thus the file needs no extra extension.

begin;

create extension if not exists pgtap with schema extensions;

select plan(81);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- Make a user in auth.users with a fixed id.
create function pg_temp.create_user(p_id uuid, p_email text)
returns void
language sql
as $$
  -- The email is confirmed, because match_contacts finds only confirmed emails.
  insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email, now(), '{}'::jsonb, '{}'::jsonb, now(), now());
$$;

-- Act as a signed-in user until the next "reset role" or the next call.
create function pg_temp.login_as(p_id uuid)
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_id::text, true);
end;
$$;

-- Count the push events for one pair of users (either direction).
create function pg_temp.event_count(p_a uuid, p_b uuid)
returns bigint
language sql
as $$
  select count(*)
  from public.friend_request_events e
  where least(e.requester_id, e.addressee_id) = least(p_a, p_b)
    and greatest(e.requester_id, e.addressee_id) = greatest(p_a, p_b);
$$;

-- Users:
--   A = 1111... alice@example.com (username alice)
--   B = 2222... abby@example.com  (username abby)
--   C = 3333... evan@example.com  (username evan)
select pg_temp.create_user('11111111-1111-1111-1111-111111111111', 'alice@example.com');
select pg_temp.create_user('22222222-2222-2222-2222-222222222222', 'abby@example.com');
select pg_temp.create_user('33333333-3333-3333-3333-333333333333', 'evan@example.com');

-- ---------------------------------------------------------------------------
-- claim_username_rejects_bad_format
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');

select throws_ok(
  $$select public.claim_username('Ab', null)$$,
  '22023', 'invalid_username',
  'claim_username_rejects_bad_format: too short'
);
select throws_ok(
  $$select public.claim_username('evan!', null)$$,
  '22023', 'invalid_username',
  'claim_username_rejects_bad_format: bad character'
);
select throws_ok(
  $$select public.claim_username('abcdefghijklmnopqrstu', null)$$,
  '22023', 'invalid_username',
  'claim_username_rejects_bad_format: 21 characters'
);

-- Profiles for the rest of the file.
select lives_ok(
  $$select public.claim_username('alice', 'Alice')$$,
  'A claims alice'
);
select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select lives_ok(
  $$select public.claim_username('abby', null)$$,
  'B claims abby'
);
select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select lives_ok(
  $$select public.claim_username('evan', null)$$,
  'C claims evan'
);

-- ---------------------------------------------------------------------------
-- claim_username_is_case_insensitive_unique
-- ---------------------------------------------------------------------------
select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select throws_ok(
  $$select public.claim_username('EVAN', null)$$,
  '23505', null::text,
  'claim_username_is_case_insensitive_unique: EVAN after evan throws'
);

reset role;

-- New profiles are not found by email until the user turns it on.
-- The match tests below need A, B and C to be found.
update public.profiles set discoverable_by_email = true;
select is(
  (select username::text from public.profiles where user_id = '22222222-2222-2222-2222-222222222222'),
  'abby',
  'B keeps the username abby after the failed claim'
);

-- The anon role cannot call the RPCs.
set local role anon;
select throws_ok(
  $$select public.claim_username('ghost', null)$$,
  '42501', null::text,
  'anon cannot call claim_username'
);
reset role;

-- ---------------------------------------------------------------------------
-- send_then_accept_makes_friends and only_addressee_can_respond
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.send_friend_request('22222222-2222-2222-2222-222222222222')$$,
  'A sends a request to B'
);

reset role;
select is(
  pg_temp.event_count('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222'),
  1::bigint,
  'the first request makes one push event'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select throws_ok(
  $$select public.respond_friend_request(
      (select id from public.friendships
       where requester_id = '11111111-1111-1111-1111-111111111111'
         and addressee_id = '22222222-2222-2222-2222-222222222222'),
      true)$$,
  '42501', 'not_allowed',
  'only_addressee_can_respond: the requester cannot respond'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select lives_ok(
  $$select public.respond_friend_request(
      (select id from public.friendships
       where requester_id = '11111111-1111-1111-1111-111111111111'
         and addressee_id = '22222222-2222-2222-2222-222222222222'),
      true)$$,
  'B accepts the request of A'
);

reset role;
select ok(
  public.are_friends('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222'),
  'send_then_accept_makes_friends: are_friends(A, B) is true'
);

-- are_friends is security invoker. RLS limits a client to its own rows.
select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select is(
  public.are_friends('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222'),
  false,
  'are_friends does not show the friends of other users to C'
);

-- ---------------------------------------------------------------------------
-- rls_friendships_visible_to_parties_only
-- ---------------------------------------------------------------------------
select is(
  (select count(*) from public.friendships),
  0::bigint,
  'rls_friendships_visible_to_parties_only: C sees 0 rows'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select count(*) from public.friendships),
  1::bigint,
  'A sees the friendship with B'
);

select throws_ok(
  $$select count(*) from public.friend_request_events$$,
  '42501', null::text,
  'clients cannot read friend_request_events'
);

-- ---------------------------------------------------------------------------
-- No duplicate request, no self request
-- ---------------------------------------------------------------------------
select lives_ok(
  $$select public.send_friend_request('22222222-2222-2222-2222-222222222222')$$,
  'A sends a request to B again'
);

reset role;
select is(
  (select status from public.friendships
   where requester_id = '11111111-1111-1111-1111-111111111111'
     and addressee_id = '22222222-2222-2222-2222-222222222222'),
  'accepted',
  'a request to a friend keeps the accepted row'
);
select is(
  pg_temp.event_count('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222'),
  1::bigint,
  'a request to a friend makes no push event'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select throws_ok(
  $$select public.send_friend_request('11111111-1111-1111-1111-111111111111')$$,
  '22023', 'invalid_target',
  'a user cannot send a request to self'
);

-- ---------------------------------------------------------------------------
-- decline_suppresses_push_for_7_days (C asks B)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select lives_ok(
  $$select public.send_friend_request('22222222-2222-2222-2222-222222222222')$$,
  'C sends a request to B'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select lives_ok(
  $$select public.respond_friend_request(
      (select id from public.friendships
       where requester_id = '33333333-3333-3333-3333-333333333333'
         and addressee_id = '22222222-2222-2222-2222-222222222222'),
      false)$$,
  'B declines the request of C'
);

reset role;
select ok(
  exists (
    select 1 from public.friendships
    where requester_id = '33333333-3333-3333-3333-333333333333'
      and addressee_id = '22222222-2222-2222-2222-222222222222'
      and status = 'declined'
      and declined_at is not null
  ),
  'a decline keeps the row with status declined and declined_at'
);

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select lives_ok(
  $$select public.send_friend_request('22222222-2222-2222-2222-222222222222')$$,
  'C sends a request to B again within 7 days'
);

reset role;
select is(
  (select status from public.friendships
   where requester_id = '33333333-3333-3333-3333-333333333333'
     and addressee_id = '22222222-2222-2222-2222-222222222222'),
  'pending',
  'decline_suppresses_push_for_7_days: the new request is pending'
);
select is(
  pg_temp.event_count('33333333-3333-3333-3333-333333333333', '22222222-2222-2222-2222-222222222222'),
  1::bigint,
  'decline_suppresses_push_for_7_days: 0 new push events within 7 days'
);

-- Move the decline and its preceding notification 8 days into the past.
update public.friend_request_cooldowns set notified_at = now() - interval '8 days'
where requester_id = '33333333-3333-3333-3333-333333333333';
update public.friendships
set status = 'declined', declined_at = now() - interval '8 days'
where requester_id = '33333333-3333-3333-3333-333333333333'
  and addressee_id = '22222222-2222-2222-2222-222222222222';

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select lives_ok(
  $$select public.send_friend_request('22222222-2222-2222-2222-222222222222')$$,
  'C sends a request to B 8 days after the decline'
);

reset role;
select is(
  pg_temp.event_count('33333333-3333-3333-3333-333333333333', '22222222-2222-2222-2222-222222222222'),
  2::bigint,
  'decline_suppresses_push_for_7_days: 1 new push event after 8 days'
);

-- ---------------------------------------------------------------------------
-- After a decline, the former addressee can send a request (other direction)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select lives_ok(
  $$select public.respond_friend_request(
      (select id from public.friendships
       where requester_id = '33333333-3333-3333-3333-333333333333'
         and addressee_id = '22222222-2222-2222-2222-222222222222'),
      false)$$,
  'B declines the request of C again'
);
select lives_ok(
  $$select public.send_friend_request('33333333-3333-3333-3333-333333333333')$$,
  'B sends a request to C after the decline'
);

reset role;
select ok(
  exists (
    select 1 from public.friendships
    where requester_id = '22222222-2222-2222-2222-222222222222'
      and addressee_id = '33333333-3333-3333-3333-333333333333'
      and status = 'pending'
      and declined_at is null
  ),
  'the row changes direction: B is the requester and the status is pending'
);
select is(
  pg_temp.event_count('33333333-3333-3333-3333-333333333333', '22222222-2222-2222-2222-222222222222'),
  3::bigint,
  'the request in the other direction makes a push event'
);

-- ---------------------------------------------------------------------------
-- A cancel of a request after a decline keeps the 7-day rule
-- ---------------------------------------------------------------------------
select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select lives_ok(
  $$select public.respond_friend_request(
      (select id from public.friendships
       where requester_id = '22222222-2222-2222-2222-222222222222'
         and addressee_id = '33333333-3333-3333-3333-333333333333'),
      false)$$,
  'C declines the request of B'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select lives_ok(
  $$select public.send_friend_request('33333333-3333-3333-3333-333333333333')$$,
  'B sends a request to C again within 7 days'
);
select lives_ok(
  $$select public.remove_friend('33333333-3333-3333-3333-333333333333')$$,
  'B cancels the request to C'
);

reset role;
select is(
  (select status from public.friendships
   where requester_id = '22222222-2222-2222-2222-222222222222'
     and addressee_id = '33333333-3333-3333-3333-333333333333'),
  'declined',
  'a cancel after a decline puts the row back to declined'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select lives_ok(
  $$select public.send_friend_request('33333333-3333-3333-3333-333333333333')$$,
  'B sends a request to C after the cancel'
);

reset role;
select is(
  pg_temp.event_count('33333333-3333-3333-3333-333333333333', '22222222-2222-2222-2222-222222222222'),
  3::bigint,
  'a cancel does not reset the 7-day rule'
);

-- ---------------------------------------------------------------------------
-- blocked_user_hidden_from_search_and_match (B blocks A)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select ok(
  exists (select 1 from public.search_profiles('a') where user_id = '22222222-2222-2222-2222-222222222222'),
  'before the block, search_profiles(a) as A returns B'
);
select ok(
  not exists (select 1 from public.search_profiles('a') where user_id = '11111111-1111-1111-1111-111111111111'),
  'search_profiles does not return self'
);
select is(
  (select count(*) from public.match_contacts(array[' ABBY@Example.com '])),
  1::bigint,
  'before the block, match_contacts as A finds B (input is normalized)'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select lives_ok(
  $$select public.block_user('11111111-1111-1111-1111-111111111111')$$,
  'B blocks A'
);

reset role;
select is(
  (select count(*) from public.friendships
   where least(requester_id, addressee_id) = '11111111-1111-1111-1111-111111111111'
     and greatest(requester_id, addressee_id) = '22222222-2222-2222-2222-222222222222'),
  0::bigint,
  'block_user deletes the friendship'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select ok(
  not exists (select 1 from public.search_profiles('a') where user_id = '22222222-2222-2222-2222-222222222222'),
  'blocked_user_hidden_from_search_and_match: search_profiles(a) as A does not return B'
);
select is(
  (select count(*) from public.match_contacts(array['abby@example.com'])),
  0::bigint,
  'blocked_user_hidden_from_search_and_match: match_contacts as A returns 0 rows'
);
select throws_ok(
  $$select public.send_friend_request('22222222-2222-2222-2222-222222222222')$$,
  '42501', 'request_not_allowed',
  'blocked_user_hidden_from_search_and_match: send_friend_request(B) as A throws'
);
select is(
  (select count(*) from public.blocks),
  0::bigint,
  'the blocked user cannot see the block'
);

select pg_temp.login_as('22222222-2222-2222-2222-222222222222');
select throws_ok(
  $$select public.send_friend_request('11111111-1111-1111-1111-111111111111')$$,
  '42501', 'request_not_allowed',
  'the blocker cannot send a request to the blocked user'
);
select is(
  (select count(*) from public.blocks),
  1::bigint,
  'the blocker sees the block'
);

select lives_ok(
  $$select public.unblock_user('11111111-1111-1111-1111-111111111111')$$,
  'B unblocks A'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select ok(
  exists (select 1 from public.search_profiles('a') where user_id = '22222222-2222-2222-2222-222222222222'),
  'after the unblock, search_profiles(a) as A returns B'
);

-- ---------------------------------------------------------------------------
-- A block and an unblock by the declined requester keep the 7-day rule (A asks C)
-- ---------------------------------------------------------------------------
select lives_ok(
  $$select public.send_friend_request('33333333-3333-3333-3333-333333333333')$$,
  'A sends a request to C'
);

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select lives_ok(
  $$select public.respond_friend_request(
      (select id from public.friendships
       where requester_id = '11111111-1111-1111-1111-111111111111'
         and addressee_id = '33333333-3333-3333-3333-333333333333'),
      false)$$,
  'C declines the request of A'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.block_user('33333333-3333-3333-3333-333333333333')$$,
  'A blocks C after the decline'
);

reset role;
select is(
  (select status from public.friendships
   where requester_id = '11111111-1111-1111-1111-111111111111'
     and addressee_id = '33333333-3333-3333-3333-333333333333'),
  'declined',
  'block_user keeps the declined row'
);
select ok(
  not public.are_friends('11111111-1111-1111-1111-111111111111', '33333333-3333-3333-3333-333333333333'),
  'are_friends(A, C) is false while the declined row stays'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.unblock_user('33333333-3333-3333-3333-333333333333')$$,
  'A unblocks C'
);
select lives_ok(
  $$select public.send_friend_request('33333333-3333-3333-3333-333333333333')$$,
  'A sends a request to C again within 7 days'
);

reset role;
select is(
  pg_temp.event_count('11111111-1111-1111-1111-111111111111', '33333333-3333-3333-3333-333333333333'),
  1::bigint,
  'a block and an unblock do not reset the 7-day rule'
);

-- Decline, request again, block, unblock, request: no new push event.
-- The A-C row is pending now, with declined_at from the decline of C.
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.block_user('33333333-3333-3333-3333-333333333333')$$,
  'A blocks C after the request again'
);

reset role;
select is(
  (select status from public.friendships
   where requester_id = '11111111-1111-1111-1111-111111111111'
     and addressee_id = '33333333-3333-3333-3333-333333333333'),
  'declined',
  'block_user puts a request again after a decline back to declined'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.unblock_user('33333333-3333-3333-3333-333333333333')$$,
  'A unblocks C again'
);
select lives_ok(
  $$select public.send_friend_request('33333333-3333-3333-3333-333333333333')$$,
  'A sends a request to C after the second unblock'
);

reset role;
select is(
  pg_temp.event_count('11111111-1111-1111-1111-111111111111', '33333333-3333-3333-3333-333333333333'),
  1::bigint,
  'decline, request again, block, unblock, request: 0 new push events'
);

-- A block deletes a first-time pending row (A asks B, no decline).
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.send_friend_request('22222222-2222-2222-2222-222222222222')$$,
  'A sends a first-time request to B'
);

reset role;
select ok(
  exists (
    select 1 from public.friendships
    where requester_id = '11111111-1111-1111-1111-111111111111'
      and addressee_id = '22222222-2222-2222-2222-222222222222'
      and status = 'pending'
      and declined_at is null
  ),
  'the A-B row is pending with no declined_at'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.block_user('22222222-2222-2222-2222-222222222222')$$,
  'A blocks B while the first-time request is pending'
);

reset role;
select is(
  (select count(*) from public.friendships
   where least(requester_id, addressee_id) = '11111111-1111-1111-1111-111111111111'
     and greatest(requester_id, addressee_id) = '22222222-2222-2222-2222-222222222222'),
  0::bigint,
  'block_user deletes a first-time pending row'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select lives_ok(
  $$select public.unblock_user('22222222-2222-2222-2222-222222222222')$$,
  'A unblocks B'
);

-- ---------------------------------------------------------------------------
-- match_contacts_respects_discoverable (C turns the setting off)
-- ---------------------------------------------------------------------------
select is(
  (select count(*) from public.match_contacts(array['evan@example.com'])),
  1::bigint,
  'match_contacts as A finds C while C is discoverable'
);

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select lives_ok(
  $$update public.profiles set discoverable_by_email = false
    where user_id = '33333333-3333-3333-3333-333333333333'$$,
  'C updates discoverable_by_email on the own row'
);

select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is(
  (select count(*) from public.match_contacts(array['evan@example.com'])),
  0::bigint,
  'match_contacts_respects_discoverable: 0 rows'
);

select pg_temp.login_as('33333333-3333-3333-3333-333333333333');
select throws_ok(
  $$update public.profiles set username = 'carl'
    where user_id = '33333333-3333-3333-3333-333333333333'$$,
  '42501', null::text,
  'a client cannot update the username directly'
);

-- ---------------------------------------------------------------------------
-- match_contacts_rate_limited (C makes 5 calls, then a 6th call)
-- ---------------------------------------------------------------------------
do $$
begin
  for i in 1..5 loop
    perform public.match_contacts(array['nobody@example.com']);
  end loop;
end
$$;

select throws_ok(
  $$select count(*) from public.match_contacts(array['nobody@example.com'])$$,
  'PT429', 'rate_limited',
  'match_contacts_rate_limited: the 6th call within 3600 s throws'
);

-- ---------------------------------------------------------------------------
-- Only report_content may create reports
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select throws_ok(
  $$insert into public.user_feedback (user_id, kind, description)
    values ('11111111-1111-1111-1111-111111111111', 'user_report', 'Bad username')$$,
  '42501', null::text, 'direct reports are denied'
);
select throws_ok(
  $$insert into public.user_feedback (user_id, kind, description)
    values ('11111111-1111-1111-1111-111111111111', 'spam', 'x')$$,
  '23514', null::text,
  'user_feedback rejects an unknown kind'
);

reset role;

delete from public.rate_limits where key like 'friend_request%';
delete from public.friend_request_cooldowns;
delete from public.friendships;
select pg_temp.login_as('11111111-1111-1111-1111-111111111111');
select is((select count(*) from public.profiles), 1::bigint, 'only self visible without edges');
select public.send_friend_request('22222222-2222-2222-2222-222222222222');
select public.remove_friend('22222222-2222-2222-2222-222222222222');
do $$begin
  for i in 1..19 loop
    perform public.send_friend_request('22222222-2222-2222-2222-222222222222');
  end loop;
end$$;
select throws_ok($$select public.send_friend_request('22222222-2222-2222-2222-222222222222')$$,
  'PT429', 'rate_limit', 'request 21 is throttled');
reset role;
select is((select count(*) from public.friend_request_events), 0::bigint,
  'removal cascades the original event and re-request creates no new push');
select * from finish();

rollback;
