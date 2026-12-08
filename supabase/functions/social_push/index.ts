/// Supabase Edge Function: social_push
///
/// Purpose:
/// - Send visible APNs pushes for friend requests, quit alerts and reactions.
/// - A quit alert of kind "lost_day" goes to all accepted friends of the owner.
///   The other kinds go to the crew members of the session.
/// - The database triggers call this function through pg_net.
///
/// Expected request body:
///   { "type": "friend_request" | "quit_alert" | "reaction", "id": "<uuid>" }
/// - For "reaction", the id is "<alert_id>:<reactor_id>".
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
/// - APNS_USE_SANDBOX      ("true" for development, else production)

import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { importPKCS8, SignJWT } from "npm:jose@6.1.3";
import { buildMessage, REACTION_LABELS, type ReactionKey } from "./messages.ts";
import { buildApnsPayload, PHOTO_BUCKET, photoUrlFor, threadIdFor } from "./payload.ts";
import {
  acceptedFriendIds,
  type BlockRow,
  currentDevices,
  type DeviceRow,
  type FriendshipRow,
  withoutBlocked,
} from "./recipients.ts";

type PushType = "friend_request" | "quit_alert" | "reaction";

type Plan = {
  recipientIds: string[];
  message: string;
  route: string;
  /// iOS groups the pushes with the same thread id.
  threadId: string;
  /// The clown photo in the bucket clown-photos, or null.
  photoPath: string | null;
};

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

async function makeApnsJwt(args: {
  teamId: string;
  keyId: string;
  privateKeyP8: string;
}): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const key = await importPKCS8(args.privateKeyP8, "ES256");
  // Apple recommends short-lived JWTs (<= 60 min). We use 20 minutes.
  const exp = now + 20 * 60;
  return await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: args.keyId })
    .setIssuer(args.teamId)
    .setIssuedAt(now)
    .setExpirationTime(exp)
    .sign(key);
}

async function sendAlertPush(args: {
  token: string;
  jwt: string;
  topic: string;
  useSandbox: boolean;
  message: string;
  route: string;
  threadId: string;
  imageUrl?: string;
}): Promise<{ ok: boolean; status: number }> {
  const base = args.useSandbox
    ? "https://api.sandbox.push.apple.com"
    : "https://api.push.apple.com";

  const res = await fetch(`${base}/3/device/${encodeURIComponent(args.token)}`, {
    method: "POST",
    headers: {
      "authorization": `bearer ${args.jwt}`,
      "apns-topic": args.topic,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    },
    body: JSON.stringify(
      buildApnsPayload({
        message: args.message,
        route: args.route,
        threadId: args.threadId,
        imageUrl: args.imageUrl,
      }),
    ),
  });
  await res.text().catch(() => "");
  return { ok: res.ok, status: res.status };
}

// deno-lint-ignore no-explicit-any
type Db = any;

async function actorName(db: Db, userId: string): Promise<string> {
  const { data } = await db
    .from("profiles")
    .select("username, display_name")
    .eq("user_id", userId)
    .maybeSingle();
  const display = typeof data?.display_name === "string" ? data.display_name.trim() : "";
  if (display) return display;
  const username = typeof data?.username === "string" ? data.username : "";
  return username ? `@${username}` : "A friend";
}

/// Returns all block rows where the user is the blocker or the blocked user.
async function blocksOf(db: Db, userId: string): Promise<BlockRow[]> {
  const { data, error } = await db
    .from("blocks")
    .select("blocker_id, blocked_id")
    .or(`blocker_id.eq.${userId},blocked_id.eq.${userId}`);
  if (error) throw new Error(`block_query_failed: ${error.message}`);
  return (data ?? []) as BlockRow[];
}

/// Returns the accepted friends of the user.
async function friendsOf(db: Db, userId: string): Promise<string[]> {
  const { data, error } = await db
    .from("friendships")
    .select("requester_id, addressee_id, status")
    .eq("status", "accepted")
    .or(`requester_id.eq.${userId},addressee_id.eq.${userId}`);
  if (error) throw new Error(`friendship_query_failed: ${error.message}`);
  return acceptedFriendIds(userId, (data ?? []) as FriendshipRow[]);
}

/// Returns a plan, or null when the source row does not exist.
async function planFor(db: Db, type: PushType, id: string): Promise<Plan | null> {
  if (type === "friend_request") {
    const { data } = await db
      .from("friend_request_events")
      .select("requester_id, addressee_id")
      .eq("id", id)
      .maybeSingle();
    if (!data) return null;
    return {
      recipientIds: [data.addressee_id],
      message: buildMessage({
        type,
        actorName: await actorName(db, data.requester_id),
      }),
      route: "/social/friends",
      threadId: threadIdFor(data.requester_id),
      photoPath: null,
    };
  }

  if (type === "quit_alert") {
    const { data: alert } = await db
      .from("quit_alerts")
      .select(
        "id, session_id, owner_id, kind, minutes_left, minutes_in, task_title, " +
          "must_wins_total, must_wins_done, photo_path",
      )
      .eq("id", id)
      .maybeSingle();
    if (!alert) return null;
    const blocks = await blocksOf(db, alert.owner_id);
    const name = await actorName(db, alert.owner_id);
    const route = `/social/alerts/${alert.id}`;
    const threadId = threadIdFor(alert.owner_id);
    const photoPath = typeof alert.photo_path === "string" && alert.photo_path.length > 0
      ? alert.photo_path
      : null;

    if (alert.kind === "lost_day") {
      // All accepted friends of the owner, minus a block in either direction.
      return {
        recipientIds: withoutBlocked(await friendsOf(db, alert.owner_id), alert.owner_id, blocks),
        message: buildMessage({
          type,
          actorName: name,
          kind: "lost_day",
          mustWinsDone: alert.must_wins_done ?? 0,
          mustWinsTotal: alert.must_wins_total ?? 0,
        }),
        route,
        threadId,
        photoPath,
      };
    }

    const { data: members } = await db
      .from("crew_members")
      .select("member_id")
      .eq("session_id", alert.session_id);
    const minutes = alert.kind === "early_exit" ? alert.minutes_left : alert.minutes_in;
    // A block in either direction between a member and the owner stops the push.
    // A member that is no longer a friend (with no block) still gets the push.
    const memberIds = (members ?? []).map((m: { member_id: string }) => m.member_id);
    return {
      recipientIds: withoutBlocked(memberIds, alert.owner_id, blocks),
      message: buildMessage({
        type,
        actorName: name,
        kind: alert.kind,
        minutes: minutes ?? 0,
        taskTitle: alert.task_title,
        hasPhoto: photoPath !== null,
      }),
      route,
      threadId,
      photoPath,
    };
  }

  // reaction: id is "<alert_id>:<reactor_id>".
  const [alertId, reactorId] = id.split(":");
  if (!alertId || !reactorId) return null;
  const { data: reaction } = await db
    .from("reactions")
    .select("reaction_key")
    .eq("alert_id", alertId)
    .eq("reactor_id", reactorId)
    .maybeSingle();
  if (!reaction || !(reaction.reaction_key in REACTION_LABELS)) return null;
  const { data: alert } = await db
    .from("quit_alerts")
    .select("id, owner_id, kind")
    .eq("id", alertId)
    .maybeSingle();
  if (!alert) return null;
  // A block in either direction between the reactor and the owner stops the push.
  return {
    recipientIds: withoutBlocked([alert.owner_id], reactorId, await blocksOf(db, reactorId)),
    message: buildMessage({
      type,
      actorName: await actorName(db, reactorId),
      reactionKey: reaction.reaction_key as ReactionKey,
      alertKind: alert.kind,
    }),
    route: `/social/alerts/${alert.id}`,
    threadId: threadIdFor(reactorId),
    photoPath: null,
  };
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

  // deno-lint-ignore no-explicit-any
  let body: any = null;
  try {
    body = await req.json();
  } catch (_) {
    return jsonResponse(400, { error: "Invalid JSON" });
  }

  const type = body?.type;
  const id = typeof body?.id === "string" ? body.id : "";
  if (
    (type !== "friend_request" && type !== "quit_alert" && type !== "reaction") || !id
  ) {
    return jsonResponse(400, { error: "Missing or invalid type or id" });
  }

  const teamId = getEnv("APNS_TEAM_ID");
  const keyId = getEnv("APNS_KEY_ID");
  const privateKeyP8 = getEnv("APNS_PRIVATE_KEY_P8");
  const topic = getEnv("APNS_BUNDLE_ID");
  const useSandbox = getEnv("APNS_USE_SANDBOX", "true").toLowerCase().trim() === "true";
  if (!teamId || !keyId || !privateKeyP8 || !topic) {
    return jsonResponse(500, { error: "APNs env not configured" });
  }

  // The service role key bypasses RLS. Some tables have no client policies.
  const db = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });

  let plan: Plan | null;
  try {
    plan = await planFor(db, type, id);
  } catch (e) {
    return jsonResponse(500, { error: "lookup_failed", details: String(e) });
  }
  if (!plan) return jsonResponse(404, { error: "not_found" });
  if (plan.recipientIds.length === 0) return jsonResponse(200, { sent: 0 });

  const devicesRes = await db
    .from("user_devices")
    .select("id, user_id, push_token, platform, last_seen_at, updated_at, created_at")
    .in("user_id", plan.recipientIds)
    .eq("push_provider", "apns")
    .eq("platform", "ios");
  if (devicesRes.error) {
    return jsonResponse(500, { error: "device_query_failed", details: devicesRes.error.message });
  }

  const recipientDevices: DeviceRow[] = (devicesRes.data ?? []).filter(
    (d: { push_token: unknown }) => typeof d.push_token === "string" && d.push_token.length > 0,
  );
  if (recipientDevices.length === 0) return jsonResponse(200, { sent: 0 });

  // A sign-out does not delete the device row. Thus a token can also have rows
  // of other users. Send only to devices where the recipient is the newest user.
  const tokenRowsRes = await db
    .from("user_devices")
    .select("id, user_id, push_token, last_seen_at, updated_at, created_at")
    .in("push_token", recipientDevices.map((d) => d.push_token))
    .eq("push_provider", "apns");
  if (tokenRowsRes.error) {
    return jsonResponse(500, { error: "device_query_failed", details: tokenRowsRes.error.message });
  }
  const devices = currentDevices(recipientDevices, tokenRowsRes.data ?? []);
  if (devices.length === 0) return jsonResponse(200, { sent: 0 });

  const jwt = await makeApnsJwt({ teamId, keyId, privateKeyP8 });

  // One signed URL for all devices. A failure does not stop the push.
  // Then the push goes without the image.
  const imageUrl = await photoUrlFor(
    plan.photoPath,
    (path, expiresIn) => db.storage.from(PHOTO_BUCKET).createSignedUrl(path, expiresIn),
  );

  let sent = 0;
  for (const device of devices) {
    try {
      const r = await sendAlertPush({
        token: device.push_token,
        jwt,
        topic,
        useSandbox,
        message: plan.message,
        route: plan.route,
        threadId: plan.threadId,
        imageUrl,
      });
      if (r.ok) {
        sent++;
      } else if (r.status === 410) {
        // APNs says the token is not valid any more. Delete the device row.
        await db.from("user_devices").delete().eq("id", device.id);
      }
    } catch (_) {
      // One failed device must not stop the other devices.
    }
  }

  return jsonResponse(200, { sent });
});
