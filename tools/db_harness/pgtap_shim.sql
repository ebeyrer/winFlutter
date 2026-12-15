-- A small pgTAP stand-in for the test files in supabase/tests.
--
-- The real pgTAP is not installed on this machine. This file has only the
-- functions that the tests use: plan, ok, is, isnt, lives_ok, throws_ok,
-- results_eq, has_table and finish. Each one returns one TAP line.
-- run.sh counts the lines that start with "not ok".
--
-- The counters live in settings (set_config). Thus each role can update
-- them, also after "set local role authenticated".
--
-- Differences from pgTAP:
-- - results_eq compares the text form of the rows, in order.
-- - The diagnostics are short.

create schema if not exists extensions;

create or replace function extensions._tap_next()
returns int
language plpgsql
as $$
declare
  v int := coalesce(nullif(current_setting('tap.n', true), ''), '0')::int + 1;
begin
  perform set_config('tap.n', v::text, false);
  return v;
end;
$$;

create or replace function extensions._tap_fail()
returns void
language plpgsql
as $$
begin
  perform set_config(
    'tap.failed',
    (coalesce(nullif(current_setting('tap.failed', true), ''), '0')::int + 1)::text,
    false
  );
end;
$$;

create or replace function extensions.plan(p_count int)
returns text
language plpgsql
as $$
begin
  perform set_config('tap.n', '0', false);
  perform set_config('tap.failed', '0', false);
  perform set_config('tap.plan', p_count::text, false);
  return '1..' || p_count;
end;
$$;

create or replace function extensions.ok(p_ok boolean, p_desc text default '')
returns text
language plpgsql
as $$
declare
  v_n int := extensions._tap_next();
begin
  if coalesce(p_ok, false) then
    return 'ok ' || v_n || ' - ' || coalesce(p_desc, '');
  end if;
  perform extensions._tap_fail();
  return 'not ok ' || v_n || ' - ' || coalesce(p_desc, '');
end;
$$;

create or replace function extensions.is(p_have anyelement, p_want anyelement, p_desc text default '')
returns text
language plpgsql
as $$
declare
  v_line text;
begin
  v_line := extensions.ok(p_have is not distinct from p_want, p_desc);
  if v_line like 'not ok%' then
    v_line := v_line || E'\n#   have: ' || coalesce(p_have::text, 'NULL')
      || E'\n#   want: ' || coalesce(p_want::text, 'NULL');
  end if;
  return v_line;
end;
$$;

create or replace function extensions.isnt(p_have anyelement, p_want anyelement, p_desc text default '')
returns text
language plpgsql
as $$
begin
  return extensions.ok(p_have is distinct from p_want, p_desc);
end;
$$;

create or replace function extensions.lives_ok(p_sql text, p_desc text default '')
returns text
language plpgsql
as $$
declare
  v_err text;
begin
  begin
    execute p_sql;
  exception when others then
    v_err := sqlstate || ': ' || sqlerrm;
  end;
  if v_err is null then
    return extensions.ok(true, p_desc);
  end if;
  return extensions.ok(false, p_desc) || E'\n#   died: ' || v_err;
end;
$$;

create or replace function extensions.throws_ok(
  p_sql text,
  p_errcode text,
  p_errmsg text default null,
  p_desc text default ''
)
returns text
language plpgsql
as $$
declare
  v_state text;
  v_msg text;
begin
  begin
    execute p_sql;
  exception when others then
    v_state := sqlstate;
    v_msg := sqlerrm;
  end;
  if v_state is null then
    return extensions.ok(false, p_desc) || E'\n#   no error';
  end if;
  if (p_errcode is null or v_state = p_errcode)
    and (p_errmsg is null or v_msg = p_errmsg)
  then
    return extensions.ok(true, p_desc);
  end if;
  return extensions.ok(false, p_desc)
    || E'\n#   caught: ' || v_state || ': ' || v_msg
    || E'\n#   wanted: ' || coalesce(p_errcode, '*') || ': ' || coalesce(p_errmsg, '*');
end;
$$;

create or replace function extensions.results_eq(p_have text, p_want text, p_desc text default '')
returns text
language plpgsql
as $$
declare
  v_have text[];
  v_want text[];
begin
  execute 'select coalesce(array_agg(t::text), array[]::text[]) from (' || p_have || ') t' into v_have;
  execute 'select coalesce(array_agg(t::text), array[]::text[]) from (' || p_want || ') t' into v_want;
  if v_have = v_want then
    return extensions.ok(true, p_desc);
  end if;
  return extensions.ok(false, p_desc)
    || E'\n#   have: ' || v_have::text
    || E'\n#   want: ' || v_want::text;
end;
$$;

create or replace function extensions.has_table(p_schema name, p_table name, p_desc text default '')
returns text
language plpgsql
as $$
begin
  return extensions.ok(
    exists (
      select 1
      from pg_catalog.pg_tables t
      where t.schemaname = p_schema
        and t.tablename = p_table
    ),
    p_desc
  );
end;
$$;

create or replace function extensions.finish()
returns setof text
language plpgsql
as $$
declare
  v_n int := coalesce(nullif(current_setting('tap.n', true), ''), '0')::int;
  v_plan int := coalesce(nullif(current_setting('tap.plan', true), ''), '0')::int;
  v_failed int := coalesce(nullif(current_setting('tap.failed', true), ''), '0')::int;
begin
  if v_n <> v_plan then
    return next 'not ok - # Looks like you planned ' || v_plan || ' tests but ran ' || v_n;
  end if;
  if v_failed > 0 then
    return next '# Looks like you failed ' || v_failed || ' test(s) of ' || v_n;
  end if;
  return;
end;
$$;

grant usage on schema extensions to public;
grant execute on all functions in schema extensions to public;
