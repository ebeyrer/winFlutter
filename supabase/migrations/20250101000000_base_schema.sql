-- Migration: base schema (baseline)
--
-- The live project made these tables in the dashboard, so no migration created them.
-- Sources: win/supabase/migrations (001, 002) and docs/SUPABASE_TASK_DETAILS_SCHEMA.sql.
-- This file runs first, so that the later migrations find public.tasks.

-- ---- from 001_initial_schema.sql ----
-- Create tasks table
CREATE TABLE IF NOT EXISTS tasks (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  type TEXT NOT NULL CHECK (type IN ('must-win', 'nice-to-do')),
  date DATE NOT NULL,
  completed BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
  updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Create habits table
CREATE TABLE IF NOT EXISTS habits (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
  updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Create habit_completions table
CREATE TABLE IF NOT EXISTS habit_completions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  habit_id UUID NOT NULL REFERENCES habits(id) ON DELETE CASCADE,
  date DATE NOT NULL,
  completed BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
  UNIQUE(habit_id, date)
);

-- Create indexes for better query performance
CREATE INDEX IF NOT EXISTS idx_tasks_user_date ON tasks(user_id, date);
CREATE INDEX IF NOT EXISTS idx_tasks_user_type_date ON tasks(user_id, type, date);
CREATE INDEX IF NOT EXISTS idx_habits_user ON habits(user_id);
CREATE INDEX IF NOT EXISTS idx_habit_completions_habit_date ON habit_completions(habit_id, date);

-- Enable Row Level Security (RLS)
ALTER TABLE tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE habits ENABLE ROW LEVEL SECURITY;
ALTER TABLE habit_completions ENABLE ROW LEVEL SECURITY;

-- Create RLS policies for tasks
CREATE POLICY "Users can view their own tasks"
  ON tasks FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own tasks"
  ON tasks FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update their own tasks"
  ON tasks FOR UPDATE
  USING (auth.uid() = user_id);

CREATE POLICY "Users can delete their own tasks"
  ON tasks FOR DELETE
  USING (auth.uid() = user_id);

-- Create RLS policies for habits
CREATE POLICY "Users can view their own habits"
  ON habits FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own habits"
  ON habits FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update their own habits"
  ON habits FOR UPDATE
  USING (auth.uid() = user_id);

CREATE POLICY "Users can delete their own habits"
  ON habits FOR DELETE
  USING (auth.uid() = user_id);

-- Create RLS policies for habit_completions
CREATE POLICY "Users can view their own habit completions"
  ON habit_completions FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM habits
      WHERE habits.id = habit_completions.habit_id
      AND habits.user_id = auth.uid()
    )
  );

CREATE POLICY "Users can insert their own habit completions"
  ON habit_completions FOR INSERT
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM habits
      WHERE habits.id = habit_completions.habit_id
      AND habits.user_id = auth.uid()
    )
  );

CREATE POLICY "Users can update their own habit completions"
  ON habit_completions FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM habits
      WHERE habits.id = habit_completions.habit_id
      AND habits.user_id = auth.uid()
    )
  );

CREATE POLICY "Users can delete their own habit completions"
  ON habit_completions FOR DELETE
  USING (
    EXISTS (
      SELECT 1 FROM habits
      WHERE habits.id = habit_completions.habit_id
      AND habits.user_id = auth.uid()
    )
  );

-- Create function to update updated_at timestamp
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Create triggers to automatically update updated_at
CREATE TRIGGER update_tasks_updated_at
  BEFORE UPDATE ON tasks
  FOR EACH ROW
  EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_habits_updated_at
  BEFORE UPDATE ON habits
  FOR EACH ROW
  EXECUTE FUNCTION update_updated_at_column();

-- ---- from 002_add_reflections.sql ----
-- Create daily_reflections table
CREATE TABLE IF NOT EXISTS daily_reflections (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  date DATE NOT NULL,
  note TEXT NOT NULL DEFAULT '',
  created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
  updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
  UNIQUE(user_id, date)
);

-- Create index for better query performance
CREATE INDEX IF NOT EXISTS idx_daily_reflections_user_date ON daily_reflections(user_id, date);

-- Enable Row Level Security (RLS)
ALTER TABLE daily_reflections ENABLE ROW LEVEL SECURITY;

-- Create RLS policies for daily_reflections
CREATE POLICY "Users can view their own reflections"
  ON daily_reflections FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own reflections"
  ON daily_reflections FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update their own reflections"
  ON daily_reflections FOR UPDATE
  USING (auth.uid() = user_id);

CREATE POLICY "Users can delete their own reflections"
  ON daily_reflections FOR DELETE
  USING (auth.uid() = user_id);

-- Create trigger to automatically update updated_at
CREATE TRIGGER update_daily_reflections_updated_at
  BEFORE UPDATE ON daily_reflections
  FOR EACH ROW
  EXECUTE FUNCTION update_updated_at_column();

-- ---- from 002_scoring_settings.sql ----
-- Per-user scoring settings (categories + weights)
-- Stores weights as "points" that should sum to 100 across configured categories.
-- The app may exclude empty categories from a given day's max score.

CREATE TABLE IF NOT EXISTS scoring_settings (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  categories JSONB NOT NULL,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
  updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_scoring_settings_user ON scoring_settings(user_id);

ALTER TABLE scoring_settings ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can view their own scoring settings"
  ON scoring_settings FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own scoring settings"
  ON scoring_settings FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update their own scoring settings"
  ON scoring_settings FOR UPDATE
  USING (auth.uid() = user_id);

CREATE POLICY "Users can delete their own scoring settings"
  ON scoring_settings FOR DELETE
  USING (auth.uid() = user_id);

-- Reuse update_updated_at_column() defined in 001_initial_schema.sql
CREATE TRIGGER update_scoring_settings_updated_at
  BEFORE UPDATE ON scoring_settings
  FOR EACH ROW
  EXECUTE FUNCTION update_updated_at_column();



-- ---- from SUPABASE_TASK_DETAILS_SCHEMA.sql ----
-- Supabase schema changes required for Task Details (notes/tracking/subtasks)
-- Apply these in the Supabase SQL editor.

-- 1) Add detail fields to `tasks`
alter table public.tasks
  add column if not exists notes text,
  add column if not exists estimate_minutes integer,
  add column if not exists actual_minutes integer,
  add column if not exists next_step text;

-- Focus v2 (MVP): add task fields used by Focus mode
alter table public.tasks
  add column if not exists starter_step text,
  add column if not exists estimated_minutes integer;

-- 2) Create `task_subtasks`
create table if not exists public.task_subtasks (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  title text not null,
  completed boolean not null default false,
  sort_order integer,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists task_subtasks_task_id_idx on public.task_subtasks(task_id);

-- 3) RLS policies
alter table public.task_subtasks enable row level security;

-- Users can read subtasks for their own tasks
drop policy if exists "task_subtasks_select_own" on public.task_subtasks;
create policy "task_subtasks_select_own"
on public.task_subtasks
for select
using (
  exists (
    select 1
    from public.tasks t
    where t.id = task_subtasks.task_id
      and t.user_id = auth.uid()
  )
);

-- Users can insert subtasks for their own tasks
drop policy if exists "task_subtasks_insert_own" on public.task_subtasks;
create policy "task_subtasks_insert_own"
on public.task_subtasks
for insert
with check (
  exists (
    select 1
    from public.tasks t
    where t.id = task_subtasks.task_id
      and t.user_id = auth.uid()
  )
);

-- Users can update subtasks for their own tasks
drop policy if exists "task_subtasks_update_own" on public.task_subtasks;
create policy "task_subtasks_update_own"
on public.task_subtasks
for update
using (
  exists (
    select 1
    from public.tasks t
    where t.id = task_subtasks.task_id
      and t.user_id = auth.uid()
  )
)
with check (
  exists (
    select 1
    from public.tasks t
    where t.id = task_subtasks.task_id
      and t.user_id = auth.uid()
  )
);

-- Users can delete subtasks for their own tasks
drop policy if exists "task_subtasks_delete_own" on public.task_subtasks;
create policy "task_subtasks_delete_own"
on public.task_subtasks
for delete
using (
  exists (
    select 1
    from public.tasks t
    where t.id = task_subtasks.task_id
      and t.user_id = auth.uid()
  )
);



