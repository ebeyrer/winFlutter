-- Security hardening from the audit pass on 2026-12-15.
--
-- 1. is_admin(uuid): a caller can ask only about the own account, unless the
--    caller is an admin. Before, any signed-in user (and anon, through the
--    default PUBLIC grant) could test any user id and list who the admins are.
--    The app calls it with the own id (lib/app/admin.dart), so that keeps
--    working.
-- 2. admin_list_users and is_admin(uuid): no execute for anon. Both are only
--    useful to a signed-in user.
-- 3. notify_remote_focus_command: this SECURITY DEFINER trigger reads the
--    service role key from the vault, but had no fixed search_path. Pin it, and
--    take away direct execute (a trigger does not need it to fire).

-- ---------------------------------------------------------------------------
-- 1. is_admin(uuid)
-- ---------------------------------------------------------------------------
create or replace function public.is_admin(user_id_param uuid)
returns boolean
language sql
security definer
set search_path = public
stable
as $$
  select (user_id_param = auth.uid() or public.is_admin())
     and exists (
       select 1
       from public.admin_users
       where admin_users.user_id = user_id_param
     );
$$;

-- ---------------------------------------------------------------------------
-- 2. No anon execute on the admin functions
-- ---------------------------------------------------------------------------
revoke execute on function public.is_admin(uuid) from public, anon;
revoke execute on function public.admin_list_users() from public, anon;
grant execute on function public.is_admin(uuid) to authenticated;
grant execute on function public.admin_list_users() to authenticated;

-- ---------------------------------------------------------------------------
-- 3. notify_remote_focus_command
-- ---------------------------------------------------------------------------
-- The body uses only qualified names (vault.*, net.*) and built-ins.
alter function public.notify_remote_focus_command() set search_path = '';
revoke execute on function public.notify_remote_focus_command()
  from public, anon, authenticated;
