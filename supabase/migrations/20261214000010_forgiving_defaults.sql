-- Migration: Forgiving defaults for the day results
--
-- Purpose:
-- - Sharing a lost day with friends becomes opt-in. New users start with
--   day_settings.share_day_results = false. The app asks during onboarding
--   ("Tell friends when I miss a day", off by default).
-- - Existing users keep the value they have today. Users who already have a
--   day_settings row keep it. Users with no row yet shared by default
--   (shares_day_results() returned true for no row), so they get a row with
--   share_day_results = true before the defaults change.
--
-- Not changed:
-- - settle_day_results already skips a day with no Must-Wins (v_total = 0):
--   such a day gets no day_results row and no lost_day alert. Thus a day
--   with no plan, or a day away, is neither a W nor an L on the server.
--
-- Apply with Supabase CLI:
--   supabase db push

-- 1. Keep the current behavior for existing users with no row.
insert into public.day_settings (user_id, share_day_results)
select u.id, true
from auth.users u
where not exists (
  select 1 from public.day_settings s where s.user_id = u.id
)
on conflict (user_id) do nothing;

-- 2. New rows (new users) do not share.
alter table public.day_settings
  alter column share_day_results set default false;

-- 3. A user with no row does not share.
-- Same as 20261208000002_day_results.sql. Change: the fallback for no row
-- is false.
create or replace function public.shares_day_results(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select s.share_day_results from public.day_settings s where s.user_id = p_user),
    false
  );
$$;
