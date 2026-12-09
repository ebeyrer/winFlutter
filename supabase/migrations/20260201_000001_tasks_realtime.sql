-- Note: Row-level security (RLS) is already enabled on tasks.
-- Realtime subscriptions will only receive events for rows the user owns
-- because of the existing RLS policy filtering by user_id.

-- Enable Supabase Realtime on the tasks table.
-- This allows clients to subscribe to INSERT/UPDATE/DELETE events
-- for cross-device task synchronization.
--
-- When a task is added/edited/deleted on one device, other devices
-- receive instant updates via Supabase Realtime channels.

-- Add tasks table to the realtime publication
-- Idempotent: add the table only if the publication exists and does not have it yet.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tasks'
     ) then
    alter publication supabase_realtime add table public.tasks;
  end if;
end;
$$;
