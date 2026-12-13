/// Supabase Edge Function: remote_focus_push
///
/// Purpose:
/// - Send a silent APNs push to iOS devices for a user when a new
///   `remote_focus_commands` row is created, so the iPhone app wakes up and
///   processes the command.
///
/// Expected request body:
///   { "user_id": "<uuid>", "command_id": "<uuid>" }
///
/// Auth:
/// - Requires `Authorization: Bearer <SUPABASE_SERVICE_ROLE_KEY>`.
///
/// Env vars required:
/// - SUPABASE_URL
/// - SUPABASE_SERVICE_ROLE_KEY
/// - APNS_TEAM_ID
/// - APNS_KEY_ID
/// - APNS_PRIVATE_KEY_P8   (the .p8 content)
/// - APNS_BUNDLE_ID        (topic)
/// - APNS_USE_SANDBOX      (optional: "true" sends to sandbox first. Default: production)
///
/// APNs environment (R1 in docs/CREW_V2_SPEC.md):
/// - user_devices.apns_environment wins when it is set.
/// - On HTTP 400 BadDeviceToken the push tries the other host once and stores
///   the environment that works on the device row.

import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { parseUseSandbox, sendWithFallback } from "../_shared/apns.ts";
import { makeApnsJwt, postApns } from "../_shared/apns_client.ts";

function jsonResponse(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}

function getEnv(name: string, fallback = ""): string {
  try {
    return Deno.env.get(name) ?? fallback;
  } catch (_) {
    return fallback;
  }
}

function requireServiceRoleAuth(req: Request, serviceRoleKey: string): boolean {
  const auth = (req.headers.get("Authorization") ?? "").trim();
  if (!auth.toLowerCase().startsWith("bearer ")) return false;
  const token = auth.slice("bearer ".length).trim();
  return token.length > 0 && token === serviceRoleKey;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return jsonResponse(405, { error: "Method not allowed" });

  const supabaseUrl = getEnv("SUPABASE_URL");
  const serviceRoleKey = getEnv("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse(500, { error: "Supabase env not configured" });
  }

  if (!requireServiceRoleAuth(req, serviceRoleKey)) {
    return jsonResponse(401, { error: "Unauthorized" });
  }

  let body: any = null;
  try {
    body = await req.json();
  } catch (_) {
    return jsonResponse(400, { error: "Invalid JSON" });
  }

  const userId = typeof body?.user_id === "string" ? body.user_id : "";
  const commandId = typeof body?.command_id === "string" ? body.command_id : "";
  if (!userId || !commandId) {
    return jsonResponse(400, { error: "Missing user_id or command_id" });
  }

  const teamId = getEnv("APNS_TEAM_ID");
  const keyId = getEnv("APNS_KEY_ID");
  const privateKeyP8 = getEnv("APNS_PRIVATE_KEY_P8");
  const topic = getEnv("APNS_BUNDLE_ID");
  const useSandbox = parseUseSandbox(getEnv("APNS_USE_SANDBOX"));

  if (!teamId || !keyId || !privateKeyP8 || !topic) {
    return jsonResponse(500, { error: "APNs env not configured" });
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });

  // Fetch iOS device tokens for this user.
  const devicesRes = await supabase
    .from("user_devices")
    .select("id, push_token, platform, push_provider, apns_environment")
    .eq("user_id", userId)
    .eq("push_provider", "apns")
    .eq("platform", "ios");

  if (devicesRes.error) {
    return jsonResponse(500, { error: "device_query_failed", details: devicesRes.error.message });
  }

  type Device = { id: string; push_token: string; apns_environment: string | null };
  const devices: Device[] = (devicesRes.data ?? []).filter(
    (d: Partial<Device>) => typeof d?.push_token === "string" && d.push_token.length > 0,
  );

  if (devices.length === 0) {
    return jsonResponse(200, { ok: true, pushed: 0, note: "no_ios_devices" });
  }

  const jwt = await makeApnsJwt({ teamId, keyId, privateKeyP8 });

  const results: Array<{
    tokenSuffix: string;
    ok: boolean;
    status: number;
    reason: string | null;
    environment: string;
  }> = [];
  for (const device of devices) {
    const r = await sendWithFallback(
      device.apns_environment,
      useSandbox,
      (environment) =>
        postApns({
          environment,
          token: device.push_token,
          jwt,
          topic,
          pushType: "background",
          priority: "5",
          payload: {
            aps: { "content-available": 1 },
            remote_focus_command_id: commandId,
          },
        }),
    );
    if (r.ok && r.storeEnvironment) {
      await supabase
        .from("user_devices")
        .update({ apns_environment: r.storeEnvironment })
        .eq("id", device.id);
    }
    results.push({
      tokenSuffix: device.push_token.slice(-8),
      ok: r.ok,
      status: r.status,
      reason: r.reason,
      environment: r.environment,
    });
  }

  return jsonResponse(200, { ok: true, pushed: devices.length, results });
});
