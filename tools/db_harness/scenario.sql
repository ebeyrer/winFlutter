-- Harness-only checks that the pgTAP files cannot express.
--
-- 1. With no Vault secrets, notify_social_push raises a WARNING (see the
--    psql output) and does not fail. No request is queued.
-- 2. With the secrets, it queues one request with the right URL and body.

begin;

select plan(4);

select lives_ok(
  $$select public.notify_social_push('quit_alert', '00000000-0000-0000-0000-000000000001')$$,
  'notify_social_push with no Vault secrets does not fail (it raises a WARNING)'
);
select is((select count(*)::int from net.http_request_queue), 0, 'no request is queued');

select vault.create_secret('http://localhost:54321/', 'SUPABASE_URL');
select vault.create_secret('key', 'SUPABASE_SERVICE_ROLE_KEY');
select public.notify_social_push('outbox', 'abc');

select results_eq(
  $$select url, convert_from(body, 'UTF8')::jsonb, headers ->> 'Authorization' from net.http_request_queue$$,
  $$values ('http://localhost:54321/functions/v1/social_push'::text,
            '{"type": "outbox", "id": "abc"}'::jsonb, 'Bearer key'::text)$$,
  'with the secrets, one request goes to social_push (no double slash)'
);
select is(
  (public.social_push_config_status() ->> 'vault_supabase_url'),
  'true',
  'postgres (no JWT) can read the config status'
);

select * from finish();
rollback;
