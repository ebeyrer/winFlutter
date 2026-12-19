/// Supabase Edge Function: apple_siwa
///
/// Keeps the Apple refresh token of a Sign in with Apple user and revokes it
/// at account deletion (Apple guideline 5.1.1(v)). See handler.ts for the contract.
///
/// Secrets (supabase secrets set ...):
/// - APPLE_TEAM_ID
/// - APPLE_SIWA_KEY_ID
/// - APPLE_SIWA_PRIVATE_KEY_P8 (the contents of the .p8 file)
/// - APPLE_CLIENT_ID (default com.wintheyear.app)
/// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY come from the platform.

import { createClient } from "npm:@supabase/supabase-js@2.45.4";

import { requireServiceRoleAuth } from "../_shared/service_auth.ts";
import { revokeRefreshToken } from "./apple_api.ts";
import { buildClientSecret } from "./client_secret.ts";
import { appleConfigFromEnv } from "./client_secret.ts";
import { handleRequest, type SiwaUser, type TokenStore } from "./handler.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

async function getUser(jwt: string): Promise<SiwaUser | null> {
  const { data, error } = await admin.auth.getUser(jwt);
  if (error || !data.user) return null;
  const apple = (data.user.identities ?? []).find((i) => i.provider === "apple");
  const sub = apple?.identity_data?.sub ?? apple?.id ?? null;
  return { id: data.user.id, appleSub: typeof sub === "string" && sub ? sub : null };
}

const store: TokenStore = {
  async save(userId, appleSub, refreshToken) {
    const { error } = await admin.from("apple_siwa_tokens").upsert(
      {
        user_id: userId,
        apple_sub: appleSub,
        refresh_token: refreshToken,
        updated_at: new Date().toISOString(),
      },
      { onConflict: "user_id" },
    );
    if (error) throw new Error(`store_save_failed ${error.code ?? ""}`);
  },
  async get(userId) {
    const { data, error } = await admin
      .from("apple_siwa_tokens")
      .select("refresh_token")
      .eq("user_id", userId)
      .maybeSingle();
    if (error) throw new Error(`store_get_failed ${error.code ?? ""}`);
    return data?.refresh_token ?? null;
  },
  async remove(userId) {
    const { error } = await admin.from("apple_siwa_tokens").delete().eq("user_id", userId);
    if (error) throw new Error(`store_remove_failed ${error.code ?? ""}`);
  },
};

function log(event: string, details: Record<string, unknown>): void {
  console.warn(JSON.stringify({ fn: "apple_siwa", event, ...details }));
}

async function drainQueue(): Promise<Response> {
  const config = appleConfigFromEnv((name) => Deno.env.get(name));
  if (!config) return new Response(null, { status: 503 });
  const { data, error } = await admin.from("apple_revoke_queue")
    .select("id, refresh_token").order("attempted_at", { nullsFirst: true }).limit(20);
  if (error) return new Response(null, { status: 503 });
  const clientSecret = await buildClientSecret(config);
  let failures = 0;
  for (const row of data) {
    try {
      await revokeRefreshToken({ clientId: config.clientId, clientSecret,
        refreshToken: row.refresh_token, fetchFn: fetch });
      await admin.from("apple_revoke_queue").delete().eq("id", row.id).throwOnError();
    } catch {
      failures++;
      await admin.from("apple_revoke_queue").update({ attempted_at: new Date().toISOString() })
        .eq("id", row.id);
    }
  }
  return new Response(null, { status: failures ? 503 : 204 });
}

Deno.serve((req) => {
  if (req.method === "POST" && requireServiceRoleAuth(req, serviceRoleKey)) {
    return drainQueue();
  }
  return handleRequest(req, {
    getUser,
    store,
    config: appleConfigFromEnv((name) => Deno.env.get(name)),
    fetchFn: fetch,
    log,
  });
});
