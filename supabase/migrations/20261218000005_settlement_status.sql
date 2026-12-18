-- Count only, available to operations without disclosing account IDs.
create function public.unsettleable_task_users() returns bigint
language sql stable security definer set search_path = public as $$
  select count(distinct t.user_id)
  from public.tasks t
  left join public.day_settings s on s.user_id = t.user_id
  where t.type = 'must-win' and t.deleted_at is null
    and not exists (select from pg_catalog.pg_timezone_names z where z.name = s.timezone)
$$;
revoke all on function public.unsettleable_task_users() from public, anon, authenticated;
grant execute on function public.unsettleable_task_users() to service_role;
