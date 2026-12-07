-- Migration: Social push triggers (v1)
--
-- Purpose:
-- - Call the `social_push` Edge Function (pg_net) after a friend request,
--   a quit alert or a reaction is saved.
--
-- Notes:
-- - The function reads the Vault secrets SUPABASE_URL and
--   SUPABASE_SERVICE_ROLE_KEY. Create them in the Supabase project.
-- - A push failure must never fail the insert. The function catches all errors.
-- - The reaction id has the format "<alert_id>:<reactor_id>".

create extension if not exists pg_net;
create extension if not exists supabase_vault;

create or replace function public.notify_social_push(p_type text, p_id text)
returns void
language plpgsql
security definer
set search_path = public, extensions, vault, net, pg_temp
as $$
declare
  v_url text;
  v_key text;
begin
  select secret into v_url
  from vault.decrypted_secrets
  where name = 'SUPABASE_URL'
  limit 1;

  select secret into v_key
  from vault.decrypted_secrets
  where name = 'SUPABASE_SERVICE_ROLE_KEY'
  limit 1;

  if v_url is null or v_key is null then
    -- Do not block the insert if Vault is not configured.
    return;
  end if;

  -- The request is async. It runs after the transaction commits.
  perform net.http_post(
    url := v_url || '/functions/v1/social_push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_key
    ),
    body := jsonb_build_object('type', p_type, 'id', p_id)
  );
exception when others then
  -- Never block app behavior on webhook issues.
  return;
end;
$$;

revoke all on function public.notify_social_push(text, text) from public, anon, authenticated;

-- One trigger function for each table. Each one calls notify_social_push.
create or replace function public.social_push_friend_request_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('friend_request', new.id::text);
  return new;
exception when others then
  return new;
end;
$$;

create or replace function public.social_push_quit_alert_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('quit_alert', new.id::text);
  return new;
exception when others then
  return new;
end;
$$;

create or replace function public.social_push_reaction_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.notify_social_push('reaction', new.alert_id::text || ':' || new.reactor_id::text);
  return new;
exception when others then
  return new;
end;
$$;

revoke all on function public.social_push_friend_request_trigger() from public, anon, authenticated;
revoke all on function public.social_push_quit_alert_trigger() from public, anon, authenticated;
revoke all on function public.social_push_reaction_trigger() from public, anon, authenticated;

drop trigger if exists friend_request_events_push_after_insert on public.friend_request_events;
create trigger friend_request_events_push_after_insert
after insert on public.friend_request_events
for each row execute function public.social_push_friend_request_trigger();

drop trigger if exists quit_alerts_push_after_insert on public.quit_alerts;
create trigger quit_alerts_push_after_insert
after insert on public.quit_alerts
for each row execute function public.social_push_quit_alert_trigger();

-- A new reaction fires the trigger. A changed key fires it again.
-- The same key again makes no update, so no second push is sent.
drop trigger if exists reactions_push_after_insert on public.reactions;
create trigger reactions_push_after_insert
after insert on public.reactions
for each row execute function public.social_push_reaction_trigger();

drop trigger if exists reactions_push_after_update on public.reactions;
create trigger reactions_push_after_update
after update of reaction_key on public.reactions
for each row
when (old.reaction_key is distinct from new.reaction_key)
execute function public.social_push_reaction_trigger();
