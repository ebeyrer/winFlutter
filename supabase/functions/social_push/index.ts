/// Supabase Edge Function: social_push
///
/// Purpose:
/// - Send visible APNs pushes for the social features (docs/CREW_V2_SPEC.md,
///   section "Push"). The database triggers call this function through pg_net.
///
/// Expected request body:
///   { "type": <type>, "id": "<ref>" }
/// - friend_request: friend_request_events.id
/// - friend_accepted: friend_accept_events.id
/// - crew_started: crew_sessions.session_id
/// - quit_alert, photo_added: quit_alerts.id
/// - reaction: "<alert_id>:<reactor_id>"
/// - exit_request: exit_requests.id
/// - exit_response: "<request_id>:<member_id>"
/// - exit_closed: exit_requests.id (the request is no longer pending)
/// - stake_owed: stake_pledges.id
/// - outbox: push_outbox.id (a held push, sent by the job flush_push_outbox)
///
/// Rules:
/// - R12: a recipient in an active focus session gets a push_outbox row
///   instead (release at the planned end + 60 s). crew_started and
///   exit_request are dropped for that recipient. exit_response is never held.
/// - Quiet hours: 22:00 to 08:00 in the recipient's time zone
///   (day_settings.timezone). Friend-facing pushes that can wait get a
///   push_outbox row released at 08:00; crew_started is dropped. Exit pushes
///   are never held. See policy.ts deliveryDecision.
/// - Exit requests: apns-expiration = expires_at and apns-collapse-id =
///   "exit.<id>". When the request closes, exit_closed (same collapse id,
///   passive, no actions) replaces it on the lock screen.
/// - Pushes are text only. No clown photo goes into a push (R18: the photo
///   expires after 24 hours; the app shows it while it is valid).
/// - R14: at most 6 pushes for each actor and recipient in each hour
///   (public.rate_limit_check). Over the cap a push is held in push_outbox
///   until the window resets; only time-critical types (crew_started,
///   exit_request, exit_response) are dropped.
/// - Reactions collapse per alert: one push with apns-collapse-id
///   "reactions.<alert_id>" that names every reactor ("Sam and Marcus
///   reacted..."). The first in each 10 minutes makes a sound, later ones
///   update it silently.
/// - R1: the device row environment wins. Else APNS_USE_SANDBOX (default
///   false = production). On BadDeviceToken the push tries the other host
///   once and stores the environment that works.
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

import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { parseUseSandbox, sendWithFallback } from "../_shared/apns.ts";
import { makeApnsJwt, postApns } from "../_shared/apns_client.ts";
import { type AlertKind, buildMessage, REACTION_LABELS, type ReactionKey } from "./messages.ts";

/// The rate decision of one push to one recipient (R14).
type RateOutcome =
  | { kind: "send"; passive: boolean }
  | { kind: "hold"; releaseAt: Date }
  | { kind: "drop" };
import { buildApnsPayload, type PayloadIds, threadIdFor } from "./payload.ts";
import {
  activeFocusEnds,
  apnsHeaderOptions,
  categoryFor,
  deliveryDecision,
  type FocusRow,
  interruptionLevelFor,
  isRequestType,
  minutesBetween,
  minutesLeft,
  type PushType,
  rateReleaseAt,
  rateRules,
} from "./policy.ts";
import {
  acceptedFriendIds,
  type BlockRow,
  currentDevices,
  type DeviceRow,
  escalationRecipients,
  type FriendshipRow,
  withoutBlocked,
} from "./recipients.ts";

type Plan = {
  type: PushType;
  /// The request id. A held push stores it in push_outbox.ref_id.
  refId: string;
  /// The person that caused the push (for the rate cap and the thread id).
  actorId: string;
  recipientIds: string[];
  message: string;
  route: string;
  /// iOS groups the pushes with the same thread id.
  threadId: string;
  ids: PayloadIds;
  /// exit_request: the kind (only an emergency is time-sensitive).
  exitKind?: string | null;
  /// exit_request: expires_at (apns-expiration).
  expiresAt?: string | null;
  /// Per recipient: another text and lock screen category (R22: the referee
  /// of a pending stake gets REFEREE_INVITE and the stake in the text).
  overrides?: Record<string, { message: string; category: string | null }>;
  /// Set by sendToDevices for an overridden recipient.
  categoryOverride?: string | null;
};

type OutboxRow = {
  id: string;
  recipient_id: string;
  push_type: string;
  ref_id: string;
  sent_at: string | null;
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

/// Returns the crew members of a session who are still accepted friends of
/// the owner. remove_friend deletes the crew rows of open sessions; this
/// also covers a friendship that ended in another way.
async function crewOf(db: Db, sessionId: string): Promise<string[]> {
  const { data, error } = await db
    .from("crew_members")
    .select("member_id")
    .eq("session_id", sessionId);
  if (error) throw new Error(`crew_query_failed: ${error.message}`);
  const members = (data ?? []).map((m: { member_id: string }) => m.member_id);
  if (members.length === 0) return members;
  const { data: session, error: sessionError } = await db
    .from("crew_sessions")
    .select("owner_id")
    .eq("session_id", sessionId)
    .maybeSingle();
  if (sessionError) throw new Error(`crew_session_query_failed: ${sessionError.message}`);
  if (typeof session?.owner_id !== "string") return [];
  const friends = new Set(await friendsOf(db, session.owner_id));
  return members.filter((id: string) => friends.has(id));
}

type PlanInput =
  & Omit<Plan, "ids" | "refId">
  & Partial<Pick<Plan, "ids">>;

/// quit_alert and photo_added: the recipients of an alert.
/// - lost_day: all accepted friends.
/// - interrupted: nobody (feed only, R15).
/// - early_exit level 3: the crew plus all accepted friends (R14).
/// - else: the crew.
/// A block in either direction with the owner removes a recipient.
/// R21-R25: the one place that picks who gets a social push. The SQL function
/// applies blocks, the RSVP status, mute, "only tell me if they quit" and the
/// level 3 opt-in. Read crew_members or friendships here only for text.
type ConsentRecipient = { recipient_id: string; role: string };
async function consentRecipients(
  db: Db,
  type: PushType,
  ref: string,
): Promise<ConsentRecipient[]> {
  const { data, error } = await db.rpc("social_push_recipients", { p_type: type, p_ref: ref });
  if (error) throw new Error(`recipients_query_failed: ${error.message}`);
  return ((data ?? []) as ConsentRecipient[]).filter(
    (r) => typeof r.recipient_id === "string" && r.recipient_id.length > 0,
  );
}

async function consentRecipientIds(db: Db, type: PushType, ref: string): Promise<string[]> {
  return [...new Set((await consentRecipients(db, type, ref)).map((r) => r.recipient_id))];
}

async function alertRecipients(
  db: Db,
  // deno-lint-ignore no-explicit-any
  alert: any,
  blocks: BlockRow[],
): Promise<string[]> {
  if (alert.kind === "interrupted") return [];
  if (alert.kind === "lost_day") {
    return withoutBlocked(await friendsOf(db, alert.owner_id), alert.owner_id, blocks);
  }
  const crew = await crewOf(db, alert.session_id);
  const level = typeof alert.escalation_level === "number" ? alert.escalation_level : 1;
  const friends = alert.kind === "early_exit" && level >= 3
    ? await friendsOf(db, alert.owner_id)
    : [];
  return withoutBlocked(
    escalationRecipients(alert.kind === "early_exit" ? level : 1, alert.owner_id, crew, friends),
    alert.owner_id,
    blocks,
  );
}

/// R14 copy: the real number of early exits of the owner in the 7 days up to
/// the alert, this one included. escalation_level stops at 3 (it picks the
/// recipients); the copy says "4th", "5th"... The count follows the rule of
/// end_crew_session (crew_sessions ended as early_exit in the last 7 days).
/// On a failed query, the level is used.
// deno-lint-ignore no-explicit-any
async function quitCountOf(db: Db, alert: any): Promise<number | undefined> {
  const level = typeof alert.escalation_level === "number" ? alert.escalation_level : 1;
  if (level < 3) return level;
  const at = Date.parse(alert.created_at);
  if (Number.isNaN(at)) return undefined;
  const { count, error } = await db
    .from("crew_sessions")
    .select("session_id", { count: "exact", head: true })
    .eq("owner_id", alert.owner_id)
    .eq("end_reason", "early_exit")
    .neq("session_id", alert.session_id)
    .gt("ended_at", new Date(at - 7 * 24 * 3600 * 1000).toISOString())
    .lte("ended_at", new Date(at + 60 * 1000).toISOString());
  if (error || typeof count !== "number") return undefined;
  return Math.max(level, count + 1);
}

/// Returns a plan, or null when the source row does not exist (or no longer
/// needs a push).
async function planFor(db: Db, type: PushType, id: string, now: Date): Promise<Plan | null> {
  const plan = (p: PlanInput): Plan => ({ ids: {}, ...p, refId: id });
  switch (type) {
    case "friend_request": {
      const { data } = await db
        .from("friend_request_events")
        .select("friendship_id, requester_id, addressee_id")
        .eq("id", id)
        .maybeSingle();
      if (!data) return null;
      return plan({
        type,
        actorId: data.requester_id,
        recipientIds: [data.addressee_id],
        message: buildMessage({ type, actorName: await actorName(db, data.requester_id) }),
        route: "/social/friends",
        threadId: threadIdFor(data.requester_id),
        ids: { friendshipId: data.friendship_id },
      });
    }

    case "friend_accepted": {
      const { data } = await db
        .from("friend_accept_events")
        .select("friendship_id, requester_id, addressee_id")
        .eq("id", id)
        .maybeSingle();
      if (!data) return null;
      return plan({
        type,
        actorId: data.addressee_id,
        recipientIds: withoutBlocked(
          [data.requester_id],
          data.addressee_id,
          await blocksOf(db, data.addressee_id),
        ),
        message: buildMessage({ type, actorName: await actorName(db, data.addressee_id) }),
        route: "/social/friends",
        threadId: threadIdFor(data.addressee_id),
        ids: { friendshipId: data.friendship_id },
      });
    }

    case "crew_started": {
      const { data: session } = await db
        .from("crew_sessions")
        .select(
          "session_id, owner_id, started_at, planned_end_at, ended_at, stake_cents, stake_charity",
        )
        .eq("session_id", id)
        .maybeSingle();
      if (!session || session.ended_at) return null;
      const invitees = await consentRecipients(db, type, session.session_id);
      const name = await actorName(db, session.owner_id);
      const minutes = minutesBetween(session.started_at, session.planned_end_at);
      const overrides: NonNullable<Plan["overrides"]> = {};
      for (const r of invitees) {
        if (r.role !== "referee" || !session.stake_cents || !session.stake_charity) continue;
        overrides[r.recipient_id] = {
          message: buildMessage({
            type,
            actorName: name,
            minutes,
            stake: { amountCents: session.stake_cents, charity: session.stake_charity },
          }),
          category: "REFEREE_INVITE",
        };
      }
      return plan({
        type,
        actorId: session.owner_id,
        recipientIds: [...new Set(invitees.map((r) => r.recipient_id))],
        message: buildMessage({ type, actorName: name, minutes }),
        route: "/crew",
        threadId: threadIdFor(session.owner_id),
        ids: { sessionId: session.session_id },
        overrides,
      });
    }

    case "quit_alert":
    case "photo_added": {
      const { data: alert } = await db
        .from("quit_alerts")
        .select(
          "id, session_id, owner_id, kind, minutes_left, minutes_in, task_title, " +
            "must_wins_total, must_wins_done, photo_path, escalation_level, created_at",
        )
        .eq("id", id)
        .maybeSingle();
      if (!alert) return null;
      const photoPath = typeof alert.photo_path === "string" && alert.photo_path.length > 0
        ? alert.photo_path
        : null;
      // photo_added: the photo can be gone (expired) before the push runs.
      if (type === "photo_added" && (photoPath === null || alert.kind !== "early_exit")) {
        return null;
      }
      const blocks = await blocksOf(db, alert.owner_id);
      const name = await actorName(db, alert.owner_id);
      const quitCount = alert.kind === "early_exit"
        ? await quitCountOf(db, alert)
        : undefined;
      const recipientIds = await consentRecipientIds(db, type, alert.id);
      if (recipientIds.length === 0) {
        return plan({
          type,
          actorId: alert.owner_id,
          recipientIds: [],
          message: "",
          route: "",
          threadId: "",
        });
      }
      const message = type === "photo_added"
        ? buildMessage({ type, actorName: name })
        : buildMessage({
          type,
          actorName: name,
          kind: alert.kind as AlertKind,
          minutes: (alert.kind === "early_exit" ? alert.minutes_left : alert.minutes_in) ?? 0,
          taskTitle: alert.task_title,
          hasPhoto: photoPath !== null,
          escalationLevel: alert.escalation_level,
          quitCount,
          mustWinsDone: alert.must_wins_done ?? 0,
          mustWinsTotal: alert.must_wins_total ?? 0,
        });
      return plan({
        type,
        actorId: alert.owner_id,
        recipientIds,
        message,
        route: `/social/alerts/${alert.id}`,
        threadId: threadIdFor(alert.owner_id),
        ids: { alertId: alert.id },
      });
    }

    case "reaction": {
      const [alertId, reactorId] = id.split(":");
      if (!alertId || !reactorId) return null;
      const { data: alert } = await db
        .from("quit_alerts")
        .select("id, owner_id, kind")
        .eq("id", alertId)
        .maybeSingle();
      if (!alert) return null;
      // A block in either direction between the reactor and the owner stops the push.
      const ownerBlocks = await blocksOf(db, alert.owner_id);
      const recipientIds = await consentRecipientIds(db, type, id);
      // All reactions to the alert, oldest first: the push collapses them into
      // one ("Sam and Marcus reacted..."). Reactors blocked with the owner are
      // left out.
      const { data: rows } = await db
        .from("reactions")
        .select("reactor_id, reaction_key, created_at")
        .eq("alert_id", alertId)
        .order("created_at", { ascending: true });
      const reactions = ((rows ?? []) as Array<{ reactor_id: string; reaction_key: string }>)
        .filter((r) => r.reaction_key in REACTION_LABELS)
        .filter((r) => withoutBlocked([r.reactor_id], alert.owner_id, ownerBlocks).length === 1);
      const trigger = reactions.find((r) => r.reactor_id === reactorId);
      if (!trigger) return null;
      const reactors = await Promise.all(
        reactions.map(async (r) => ({
          name: await actorName(db, r.reactor_id),
          reactionKey: r.reaction_key as ReactionKey,
        })),
      );
      return plan({
        type,
        actorId: reactorId,
        recipientIds,
        message: buildMessage({
          type,
          actorName: await actorName(db, reactorId),
          reactionKey: trigger.reaction_key as ReactionKey,
          alertKind: alert.kind,
          reactors,
        }),
        route: `/social/alerts/${alert.id}`,
        threadId: `social.reactions.${alert.id}`,
        ids: { alertId: alert.id },
      });
    }

    case "exit_request": {
      const { data: request } = await db
        .from("exit_requests")
        .select("id, session_id, owner_id, kind, status, expires_at")
        .eq("id", id)
        .maybeSingle();
      if (!request || request.status !== "pending") return null;
      if (Date.parse(request.expires_at) <= now.getTime()) return null;
      const { data: session } = await db
        .from("crew_sessions")
        .select("planned_end_at")
        .eq("session_id", request.session_id)
        .maybeSingle();
      return plan({
        type,
        actorId: request.owner_id,
        recipientIds: await consentRecipientIds(db, type, request.id),
        message: buildMessage({
          type,
          actorName: await actorName(db, request.owner_id),
          kind: request.kind,
          minutesLeft: session ? minutesLeft(now, session.planned_end_at) : 0,
        }),
        route: `/crew/exit/${request.id}`,
        threadId: threadIdFor(request.owner_id),
        ids: { requestId: request.id },
        exitKind: request.kind,
        expiresAt: request.expires_at,
      });
    }

    case "exit_closed": {
      const { data: request } = await db
        .from("exit_requests")
        .select("id, session_id, owner_id, kind, status")
        .eq("id", id)
        .maybeSingle();
      if (!request || request.status === "pending") return null;
      return plan({
        type,
        actorId: request.owner_id,
        recipientIds: await consentRecipientIds(db, type, request.id),
        message: buildMessage({
          type,
          actorName: await actorName(db, request.owner_id),
          status: request.status,
        }),
        route: `/crew/exit/${request.id}`,
        threadId: threadIdFor(request.owner_id),
        ids: { requestId: request.id },
      });
    }

    case "exit_response": {
      const [requestId, memberId] = id.split(":");
      if (!requestId || !memberId) return null;
      const { data: response } = await db
        .from("exit_request_responses")
        .select("response")
        .eq("request_id", requestId)
        .eq("member_id", memberId)
        .maybeSingle();
      if (!response) return null;
      const { data: request } = await db
        .from("exit_requests")
        .select("id, owner_id, kind")
        .eq("id", requestId)
        .maybeSingle();
      if (!request) return null;
      return plan({
        type,
        actorId: memberId,
        recipientIds: await consentRecipientIds(db, type, id),
        message: buildMessage({
          type,
          actorName: await actorName(db, memberId),
          kind: request.kind,
          response: response.response,
        }),
        route: "/focus",
        threadId: threadIdFor(memberId),
        ids: { requestId: request.id },
      });
    }

    case "stake_owed": {
      const { data: pledge } = await db
        .from("stake_pledges")
        .select("id, owner_id, referee_id, amount_cents, charity, status")
        .eq("id", id)
        .maybeSingle();
      if (!pledge || pledge.status !== "owed") return null;
      return plan({
        type,
        actorId: pledge.owner_id,
        recipientIds: await consentRecipientIds(db, type, pledge.id),
        message: buildMessage({
          type,
          actorName: await actorName(db, pledge.owner_id),
          amountCents: pledge.amount_cents,
          charity: pledge.charity,
        }),
        route: "/crew",
        threadId: threadIdFor(pledge.owner_id),
      });
    }

    case "stake_off": {
      const { data: session } = await db
        .from("crew_sessions")
        .select("session_id, owner_id, stake_referee_id, stake_status, ended_at")
        .eq("session_id", id)
        .maybeSingle();
      if (!session || session.ended_at) return null;
      if (session.stake_status !== "declined" && session.stake_status !== "expired") return null;
      const referee = typeof session.stake_referee_id === "string"
        ? await actorName(db, session.stake_referee_id)
        : "Your referee";
      return plan({
        type,
        actorId: session.stake_referee_id ?? session.owner_id,
        recipientIds: await consentRecipientIds(db, type, session.session_id),
        message: buildMessage({ type, actorName: referee, status: session.stake_status }),
        route: "/crew",
        threadId: threadIdFor(session.owner_id),
        ids: { sessionId: session.session_id },
      });
    }
  }
}

/// R12: the latest planned end of an active focus session for each user.
async function focusEndsOf(db: Db, userIds: string[], now: Date): Promise<Map<string, Date>> {
  if (userIds.length === 0) return new Map();
  const nowIso = now.toISOString();
  const [crew, solo] = await Promise.all([
    db
      .from("crew_sessions")
      .select("owner_id, planned_end_at")
      .in("owner_id", userIds)
      .is("ended_at", null)
      .gt("planned_end_at", nowIso),
    db
      .from("focus_active_sessions")
      .select("user_id, planned_end_at")
      .in("user_id", userIds)
      .gt("planned_end_at", nowIso),
  ]);
  if (crew.error) throw new Error(`focus_query_failed: ${crew.error.message}`);
  // focus_active_sessions can be absent on an old database. Then only crew
  // sessions count.
  if (solo.error) console.warn(`social_push: focus_active_sessions: ${solo.error.message}`);
  const rows: FocusRow[] = [
    ...(crew.data ?? []).map((r: { owner_id: string; planned_end_at: string }) => ({
      user_id: r.owner_id,
      planned_end_at: r.planned_end_at,
    })),
    ...((solo.error ? [] : solo.data) ?? []) as FocusRow[],
  ];
  return activeFocusEnds(rows, now);
}

/// R14: checks each rate rule in order. A failed check allows the push
/// (fail open) and logs it.
async function rateOutcome(db: Db, p: Plan, recipientId: string): Promise<RateOutcome> {
  let passive = false;
  for (
    const rule of rateRules({
      type: p.type,
      actorId: p.actorId,
      recipientId,
      alertId: p.ids.alertId,
    })
  ) {
    const { data, error } = await db.rpc("rate_limit_check", {
      p_key: rule.key,
      p_window_seconds: rule.windowSeconds,
      p_max_requests: rule.max,
    });
    if (error) {
      console.warn(`social_push: rate_limit_check failed: ${error.message}`);
      continue;
    }
    const row = Array.isArray(data) ? data[0] : data;
    if (!row || row.ok !== false) continue;
    if (rule.onLimit === "passive") {
      passive = true;
      continue;
    }
    if (rule.onLimit === "drop") return { kind: "drop" };
    return { kind: "hold", releaseAt: rateReleaseAt(new Date(), row.retry_after_seconds) };
  }
  return { kind: "send", passive };
}

/// Sends the push to the devices of the recipients. Returns the number of
/// devices that APNs accepted.
async function sendToDevices(
  db: Db,
  p: Plan,
  recipientIds: string[],
  passive = false,
): Promise<number> {
  if (recipientIds.length === 0) return 0;

  // Recipients with their own text or category get their own send.
  const overridden = recipientIds.filter((r) => p.overrides?.[r]);
  if (overridden.length > 0) {
    let sentOverrides = 0;
    for (const r of overridden) {
      const o = p.overrides![r];
      sentOverrides += await sendToDevices(
        db,
        { ...p, message: o.message, categoryOverride: o.category, overrides: undefined },
        [r],
        passive,
      );
    }
    const rest = recipientIds.filter((r) => !p.overrides?.[r]);
    return sentOverrides + await sendToDevices(db, { ...p, overrides: undefined }, rest, passive);
  }

  const teamId = getEnv("APNS_TEAM_ID");
  const keyId = getEnv("APNS_KEY_ID");
  const privateKeyP8 = getEnv("APNS_PRIVATE_KEY_P8");
  const topic = getEnv("APNS_BUNDLE_ID");
  const useSandbox = parseUseSandbox(getEnv("APNS_USE_SANDBOX"));
  if (!teamId || !keyId || !privateKeyP8 || !topic) {
    throw new Error("APNs env not configured");
  }

  const devicesRes = await db
    .from("user_devices")
    .select(
      "id, user_id, push_token, platform, apns_environment, last_seen_at, updated_at, created_at",
    )
    .in("user_id", recipientIds)
    .eq("push_provider", "apns")
    .eq("platform", "ios");
  if (devicesRes.error) throw new Error(`device_query_failed: ${devicesRes.error.message}`);

  const recipientDevices: DeviceRow[] = (devicesRes.data ?? []).filter(
    (d: { push_token: unknown }) => typeof d.push_token === "string" && d.push_token.length > 0,
  );
  if (recipientDevices.length === 0) return 0;

  // A sign-out does not delete the device row. Thus a token can also have rows
  // of other users. Send only to devices where the recipient is the newest user.
  const tokenRowsRes = await db
    .from("user_devices")
    .select("id, user_id, push_token, last_seen_at, updated_at, created_at")
    .in("push_token", recipientDevices.map((d) => d.push_token))
    .eq("push_provider", "apns");
  if (tokenRowsRes.error) throw new Error(`device_query_failed: ${tokenRowsRes.error.message}`);
  const devices = currentDevices(recipientDevices, tokenRowsRes.data ?? []);
  if (devices.length === 0) return 0;

  const jwt = await makeApnsJwt({ teamId, keyId, privateKeyP8 });

  // Text only: no photo (see the header).
  const payload = buildApnsPayload({
    message: p.message,
    route: p.route,
    threadId: p.threadId,
    category: p.categoryOverride !== undefined ? p.categoryOverride : categoryFor(p.type),
    interruptionLevel: passive ? "passive" : interruptionLevelFor(p.type, p.exitKind),
    ids: p.ids,
  });
  const headers = apnsHeaderOptions({
    type: p.type,
    requestId: p.ids.requestId,
    alertId: p.ids.alertId,
    expiresAt: p.expiresAt,
    now: new Date(),
  });

  let sent = 0;
  for (const device of devices) {
    try {
      const r = await sendWithFallback(
        device.apns_environment,
        useSandbox,
        (environment) =>
          postApns({
            environment,
            token: device.push_token,
            jwt,
            topic,
            pushType: "alert",
            // A passive push needs no immediate wake.
            priority: p.type === "exit_closed" || passive ? "5" : "10",
            payload,
            expiration: headers.expiration,
            collapseId: headers.collapseId,
          }),
      );
      if (r.ok) {
        sent++;
        if (r.storeEnvironment) {
          await db
            .from("user_devices")
            .update({ apns_environment: r.storeEnvironment })
            .eq("id", device.id);
        }
      } else if (r.unregistered) {
        // APNs says the token is not valid any more. Delete the device row.
        await db.from("user_devices").delete().eq("id", device.id);
      } else {
        console.warn(`social_push: APNs ${r.status} ${r.reason ?? ""} (${r.environment})`);
      }
    } catch (e) {
      // One failed device must not stop the other devices.
      console.warn(`social_push: send failed: ${String(e)}`);
    }
  }
  return sent;
}

type DeliverResult = { sent: number; held: number; dropped: number; limited: number };

/// The time zone of each user (day_settings.timezone). A user with no row or
/// no time zone is absent: then no quiet hours apply.
async function timeZonesOf(db: Db, userIds: string[]): Promise<Map<string, string>> {
  const zones = new Map<string, string>();
  if (userIds.length === 0) return zones;
  const { data, error } = await db
    .from("day_settings")
    .select("user_id, timezone")
    .in("user_id", userIds);
  if (error) {
    // Fail open: a failed read sends the push now.
    console.warn(`social_push: day_settings: ${error.message}`);
    return zones;
  }
  for (const r of (data ?? []) as Array<{ user_id: string; timezone: string | null }>) {
    if (typeof r.timezone === "string" && r.timezone.length > 0) zones.set(r.user_id, r.timezone);
  }
  return zones;
}

/// Applies R12, quiet hours and R14 to each recipient, then sends.
/// `outbox`: the held push that this call delivers (one recipient).
async function deliver(
  db: Db,
  p: Plan,
  recipientIds: string[],
  now: Date,
  outbox: OutboxRow | null,
): Promise<DeliverResult> {
  const result: DeliverResult = { sent: 0, held: 0, dropped: 0, limited: 0 };
  const [focusEnds, zones] = await Promise.all([
    focusEndsOf(db, recipientIds, now),
    timeZonesOf(db, recipientIds),
  ]);
  const sendNow: string[] = [];
  const sendPassive: string[] = [];

  /// Writes (or moves) the push_outbox row of a held push.
  const hold = async (recipientId: string, releaseAt: Date) => {
    const release = releaseAt.toISOString();
    if (outbox) {
      await db
        .from("push_outbox")
        .update({ release_after: release, claimed_at: null })
        .eq("id", outbox.id);
    } else {
      const { error } = await db.from("push_outbox").insert({
        recipient_id: recipientId,
        push_type: p.type,
        ref_id: p.refId,
        release_after: release,
      });
      if (error) console.warn(`social_push: outbox insert failed: ${error.message}`);
    }
    result.held++;
  };

  for (const recipientId of recipientIds) {
    const decision = deliveryDecision({
      type: p.type,
      focusEndsAt: focusEnds.get(recipientId) ?? null,
      timeZone: zones.get(recipientId) ?? null,
      now,
    });
    if (decision.kind === "drop") {
      result.dropped++;
      continue;
    }
    if (decision.kind === "hold") {
      // The recipient focuses, or it is quiet hours. Wait.
      await hold(recipientId, decision.releaseAt);
      continue;
    }
    const rate = await rateOutcome(db, p, recipientId);
    if (rate.kind === "drop") {
      result.limited++;
      continue;
    }
    if (rate.kind === "hold") {
      // Over the R14 cap: send when the window resets, never lose it.
      result.limited++;
      await hold(recipientId, rate.releaseAt);
      continue;
    }
    (rate.passive ? sendPassive : sendNow).push(recipientId);
  }

  result.sent = (await sendToDevices(db, p, sendNow)) +
    (await sendToDevices(db, p, sendPassive, true));

  if (outbox && result.held === 0) {
    await db.from("push_outbox").update({ sent_at: new Date().toISOString() }).eq("id", outbox.id);
  }
  return result;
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
  if (!isRequestType(type) || !id) {
    return jsonResponse(400, { error: "Missing or invalid type or id" });
  }

  if (
    !getEnv("APNS_TEAM_ID") || !getEnv("APNS_KEY_ID") || !getEnv("APNS_PRIVATE_KEY_P8") ||
    !getEnv("APNS_BUNDLE_ID")
  ) {
    return jsonResponse(500, { error: "APNs env not configured" });
  }

  // The service role key bypasses RLS. Some tables have no client policies.
  const db = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });
  const now = new Date();

  try {
    if (type === "outbox") {
      const { data: row } = await db
        .from("push_outbox")
        .select("id, recipient_id, push_type, ref_id, sent_at")
        .eq("id", id)
        .maybeSingle();
      if (!row || row.sent_at) return jsonResponse(200, { sent: 0, note: "not_due" });
      const markSent = () =>
        db.from("push_outbox").update({ sent_at: new Date().toISOString() }).eq("id", row.id);
      if (!isRequestType(row.push_type) || row.push_type === "outbox") {
        await markSent();
        return jsonResponse(200, { sent: 0, note: "bad_outbox_type" });
      }
      const p = await planFor(db, row.push_type, row.ref_id, now);
      // The source row is gone, or the recipient is no longer a recipient
      // (for example, a new block).
      if (!p || !p.recipientIds.includes(row.recipient_id)) {
        await markSent();
        return jsonResponse(200, { sent: 0, note: "no_longer_needed" });
      }
      return jsonResponse(200, await deliver(db, p, [row.recipient_id], now, row as OutboxRow));
    }

    const p = await planFor(db, type, id, now);
    if (!p) return jsonResponse(404, { error: "not_found" });
    if (p.recipientIds.length === 0) return jsonResponse(200, { sent: 0 });
    return jsonResponse(200, await deliver(db, p, p.recipientIds, now, null));
  } catch (e) {
    return jsonResponse(500, { error: "push_failed", details: String(e) });
  }
});
