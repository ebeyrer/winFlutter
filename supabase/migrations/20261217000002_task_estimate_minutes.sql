-- Migration: tasks.estimate_minutes for the Daily Coach (M1).
--
-- The coach plans a day against the free minutes, so a task needs an
-- estimate. The column is nullable (no estimate) and holds 1 to 1440 minutes
-- (one day).
--
-- Older databases can already have the column (the Task Details schema added
-- it without a check). Those values are made valid first:
--   - 0 or less means "no estimate" and becomes null,
--   - more than 1440 becomes 1440 (the Task Details screen caps at 1440).
-- The check is then added and validated, so that a later update of another
-- column of an old row never fails on the estimate.
--
-- Note: `tasks.estimated_minutes` (Focus v2) is a different, older column.
-- This migration does not change it.
--
-- Apply with Supabase CLI:
--   supabase db push

do $$
begin
  if to_regclass('public.tasks') is null then
    raise notice 'Skipping task estimate migration: public.tasks does not exist';
    return;
  end if;

  execute 'alter table public.tasks add column if not exists estimate_minutes integer';

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.tasks'::regclass
      and conname = 'tasks_estimate_minutes_range'
  ) then
    execute $sql$
      update public.tasks
      set estimate_minutes = case
        when estimate_minutes < 1 then null
        else 1440
      end
      where estimate_minutes < 1 or estimate_minutes > 1440
    $sql$;

    execute $sql$
      alter table public.tasks
      add constraint tasks_estimate_minutes_range
      check (estimate_minutes is null or estimate_minutes between 1 and 1440)
    $sql$;
  end if;

  -- Inside the guard: without public.tasks there is no column to comment.
  execute $sql$
    comment on column public.tasks.estimate_minutes is
      'Planned minutes for the task (1 to 1440), or null for no estimate.'
  $sql$;
end
$$;
