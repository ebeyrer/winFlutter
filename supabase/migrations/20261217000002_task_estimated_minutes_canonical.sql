-- Migration: tasks.estimated_minutes is the one canonical task estimate.
--
-- `tasks.estimated_minutes` (Focus v2, read by `Task.fromDbJson`) is the
-- estimate that the app, Task Details and the Daily Coach use. The column is
-- nullable (no estimate) and holds 1 to 1440 minutes (one day). 1440 is the
-- cap the Task Details screen already applies, and the same 1..1440 range is
-- used by the `task.setEstimate` tool, `PlanItem.estimateMinutes` in
-- PLAN_PROPOSAL_SCHEMA and the heuristic planner.
--
-- The base schema also has an older `tasks.estimate_minutes` column, which
-- Task Details wrote in Supabase mode. This migration:
--   1. copies a valid `estimate_minutes` value into `estimated_minutes` where
--      `estimated_minutes` is still null, so no saved estimate is lost,
--   2. makes old `estimated_minutes` values valid:
--        - 0 or less means "no estimate" and becomes null,
--        - more than 1440 becomes 1440,
--   3. adds and validates the check `tasks_estimated_minutes_range`, so that
--      a later update of another column of an old row never fails on the
--      estimate,
--   4. marks `estimate_minutes` as deprecated with a column comment.
--
-- Steps 1 to 3 run once, when the check does not exist yet. The migration is
-- safe to run again.
--
-- `estimate_minutes` is NOT dropped here (dropping is irreversible). A later
-- migration can drop it once no client reads it.
--
-- Apply with Supabase CLI:
--   supabase db push

do $$
begin
  if to_regclass('public.tasks') is null then
    raise notice 'Skipping task estimate migration: public.tasks does not exist';
    return;
  end if;

  execute 'alter table public.tasks add column if not exists estimated_minutes integer';

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.tasks'::regclass
      and conname = 'tasks_estimated_minutes_range'
  ) then
    -- 1. Keep estimates that only the deprecated column has.
    if exists (
      select 1
      from information_schema.columns
      where table_schema = 'public'
        and table_name = 'tasks'
        and column_name = 'estimate_minutes'
    ) then
      execute $sql$
        update public.tasks
        set estimated_minutes = least(estimate_minutes, 1440)
        where estimated_minutes is null
          and estimate_minutes >= 1
      $sql$;
    end if;

    -- 2. Make old values valid.
    execute $sql$
      update public.tasks
      set estimated_minutes = case
        when estimated_minutes < 1 then null
        else 1440
      end
      where estimated_minutes < 1 or estimated_minutes > 1440
    $sql$;

    -- 3. The range check.
    execute $sql$
      alter table public.tasks
      add constraint tasks_estimated_minutes_range
      check (estimated_minutes is null or estimated_minutes between 1 and 1440)
    $sql$;
  end if;

  -- Inside the guard: without public.tasks there is no column to comment.
  execute $sql$
    comment on column public.tasks.estimated_minutes is
      'Canonical task estimate: planned minutes (1 to 1440), or null for no estimate.'
  $sql$;

  -- 4. Deprecate the unused column. A later migration can drop it.
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tasks'
      and column_name = 'estimate_minutes'
  ) then
    execute $sql$
      comment on column public.tasks.estimate_minutes is
        'DEPRECATED: use tasks.estimated_minutes. Copied into estimated_minutes by 20261217000002_task_estimated_minutes_canonical.sql; no longer read or written by the app. A later migration can drop it.'
    $sql$;
  end if;
end
$$;
