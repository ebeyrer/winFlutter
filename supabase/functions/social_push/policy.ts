/// Pure push rules of social_push: types, categories, APNs headers, the R12
/// hold, quiet hours and the R14 rate caps. This file has no network or database code. Deno tests
/// cover it (policy_test.ts).

export const PUSH_TYPES = [
  "friend_request",
  "friend_accepted",
  "crew_started",
  "quit_alert",
  "photo_added",
  "reaction",
  "exit_request",
  "exit_response",
  "exit_closed",
  "stake_owed",
  "stake_off",
] as const;

export type PushType = typeof PUSH_TYPES[number];

/// The request types: each push type, plus "outbox" (a held push, R12).
export type RequestType = PushType | "outbox";

export function isPushType(v: unknown): v is PushType {
  return typeof v === "string" && (PUSH_TYPES as readonly string[]).includes(v);
}

export function isRequestType(v: unknown): v is RequestType {
  return v === "outbox" || isPushType(v);
}

/// aps.category for the lock screen actions (R10), or null.
export function categoryFor(type: PushType): string | null {
  switch (type) {
    case "friend_request":
      return "FRIEND_REQUEST";
    case "quit_alert":
    case "photo_added":
      return "QUIT_ALERT";
    case "exit_request":
      return "EXIT_REQUEST";
    // R21: a crew invite with "I'm in" / "Not tonight". The referee of a
    // pending stake gets REFEREE_INVITE instead (set per recipient).
    case "crew_started":
      return "CREW_INVITE";
    default:
      return null;
  }
}

export type ExitKind = "talk_down" | "emergency";

/// aps["interruption-level"].
/// - Only an emergency exit_request breaks through a Focus mode
///   (time-sensitive). A talk_down request is "active".
/// - exit_closed replaces the request on the lock screen without a sound
///   ("passive").
export function interruptionLevelFor(
  type: PushType,
  exitKind?: ExitKind | string | null,
): "passive" | "active" | "time-sensitive" {
  if (type === "exit_request" && exitKind === "emergency") return "time-sensitive";
  if (type === "exit_closed") return "passive";
  return "active";
}

// ---------------------------------------------------------------------------
// APNs headers: apns-expiration and apns-collapse-id
// ---------------------------------------------------------------------------

/// exit_closed stays in the APNs store this long when the phone is offline.
export const EXIT_CLOSED_TTL_SECONDS = 24 * 3600;

export type ApnsHeaderOptions = {
  /// apns-expiration (UNIX seconds). APNs drops the push after this time.
  expiration?: number;
  /// apns-collapse-id. A later push with the same id replaces the shown one.
  collapseId?: string;
};

/// The collapse id of an exit request and of its exit_closed follow-up.
/// Thus the follow-up replaces the request on the lock screen.
export function exitCollapseId(requestId: string): string {
  return `exit.${requestId}`;
}

/// The collapse id of the reaction push of one alert.
export function reactionCollapseId(alertId: string): string {
  return `reactions.${alertId}`;
}

export function apnsHeaderOptions(args: {
  type: PushType;
  requestId?: string | null;
  alertId?: string | null;
  /// exit_request: the expires_at of the request.
  expiresAt?: string | null;
  now: Date;
}): ApnsHeaderOptions {
  const out: ApnsHeaderOptions = {};
  if ((args.type === "exit_request" || args.type === "exit_closed") && args.requestId) {
    out.collapseId = exitCollapseId(args.requestId);
  }
  if (args.type === "reaction" && args.alertId) {
    out.collapseId = reactionCollapseId(args.alertId);
  }
  if (args.type === "exit_request" && args.expiresAt) {
    const t = Date.parse(args.expiresAt);
    if (!Number.isNaN(t)) out.expiration = Math.floor(t / 1000);
  }
  if (args.type === "exit_closed") {
    out.expiration = Math.floor(args.now.getTime() / 1000) + EXIT_CLOSED_TTL_SECONDS;
  }
  return out;
}

// ---------------------------------------------------------------------------
// R12: hold while the recipient focuses
// ---------------------------------------------------------------------------

/// A held push goes out this long after the planned end of the session.
export const HOLD_GRACE_SECONDS = 60;

/// Time-critical pushes: they are useless after the session, so they are
/// dropped instead of held.
/// exit_closed follows an exit_request, which was dropped too.
const DROP_WHEN_FOCUSING: ReadonlySet<PushType> = new Set([
  "crew_started",
  "exit_request",
  "exit_closed",
]);

/// exit_response goes to the owner of the session that asked the crew. That
/// owner waits for the answer inside the session. Thus it is never held.
const NEVER_HELD: ReadonlySet<PushType> = new Set(["exit_response"]);

export type HoldDecision = "send" | "hold" | "drop";

export function holdDecision(type: PushType, focusEndsAt: Date | null): HoldDecision {
  if (focusEndsAt === null || NEVER_HELD.has(type)) return "send";
  return DROP_WHEN_FOCUSING.has(type) ? "drop" : "hold";
}

export function releaseAfter(focusEndsAt: Date): Date {
  return new Date(focusEndsAt.getTime() + HOLD_GRACE_SECONDS * 1000);
}

export type FocusRow = { user_id: string; planned_end_at: string | null };

/// The latest planned end in the future of each user, from the open crew
/// sessions they own and the focus_active_sessions rows.
/// Users with no active focus are absent from the map.
export function activeFocusEnds(rows: FocusRow[], now: Date): Map<string, Date> {
  const ends = new Map<string, Date>();
  for (const r of rows) {
    if (!r.planned_end_at) continue;
    const t = Date.parse(r.planned_end_at);
    if (Number.isNaN(t) || t <= now.getTime()) continue;
    const prev = ends.get(r.user_id);
    if (!prev || prev.getTime() < t) ends.set(r.user_id, new Date(t));
  }
  return ends;
}

// ---------------------------------------------------------------------------
// Quiet hours: 22:00 to 08:00 in the time zone of the recipient
// ---------------------------------------------------------------------------

export const QUIET_START_HOUR = 22;
export const QUIET_END_HOUR = 8;

/// Friend-facing pushes that can wait: in quiet hours they go out at 08:00.
const DEFER_IN_QUIET_HOURS: ReadonlySet<PushType> = new Set([
  "friend_request",
  "friend_accepted",
  "quit_alert",
  "photo_added",
  "reaction",
  "stake_owed",
  "stake_off",
]);

/// Time-critical and useless in the morning: dropped in quiet hours.
const DROP_IN_QUIET_HOURS: ReadonlySet<PushType> = new Set(["crew_started"]);

// exit_request (the crew answers during the session; an emergency must be
// immediate), exit_response (the owner waits for it) and exit_closed (it only
// replaces the request) ignore quiet hours.

/// The local hour and minute at `at` in `timeZone`, or null when the time
/// zone is unknown or not valid.
export function localTime(at: Date, timeZone: string | null | undefined):
  | { hour: number; minute: number }
  | null {
  if (typeof timeZone !== "string" || timeZone.trim().length === 0) return null;
  try {
    const parts = new Intl.DateTimeFormat("en-US", {
      timeZone: timeZone.trim(),
      hour: "2-digit",
      minute: "2-digit",
      hourCycle: "h23",
    }).formatToParts(at);
    const hour = Number(parts.find((p) => p.type === "hour")?.value);
    const minute = Number(parts.find((p) => p.type === "minute")?.value);
    if (Number.isNaN(hour) || Number.isNaN(minute)) return null;
    return { hour: hour % 24, minute };
  } catch (_) {
    return null;
  }
}

/// True when `at` is in quiet hours for `timeZone`. An unknown time zone
/// has no quiet hours (we cannot know the night of the recipient).
export function inQuietHours(at: Date, timeZone: string | null | undefined): boolean {
  const t = localTime(at, timeZone);
  if (!t) return false;
  return t.hour >= QUIET_START_HOUR || t.hour < QUIET_END_HOUR;
}

/// The next 08:00 local time after `at`.
export function quietHoursEnd(at: Date, timeZone: string): Date {
  const t = localTime(at, timeZone);
  if (!t) return at;
  const nowMinutes = t.hour * 60 + t.minute;
  const minutes = (QUIET_END_HOUR * 60 - nowMinutes + 1440) % 1440;
  const startOfMinute = at.getTime() - (at.getTime() % 60000);
  let end = new Date(startOfMinute + minutes * 60000);
  // A DST change in the night moves the result by one hour. Fix it.
  const check = localTime(end, timeZone);
  if (check?.hour === QUIET_END_HOUR - 1) end = new Date(end.getTime() + 3600000);
  if (check?.hour === QUIET_END_HOUR + 1) end = new Date(end.getTime() - 3600000);
  return end;
}

export type DeliveryDecision =
  | { kind: "send" }
  | { kind: "drop" }
  | { kind: "hold"; releaseAt: Date };

/// R12 and quiet hours for one recipient.
/// - R12 first: a recipient in focus gets the push at the planned end + 60 s
///   (or never, for a time-critical type).
/// - Then quiet hours, at the time when the push would go out.
export function deliveryDecision(args: {
  type: PushType;
  focusEndsAt: Date | null;
  timeZone: string | null | undefined;
  now: Date;
}): DeliveryDecision {
  const focus = holdDecision(args.type, args.focusEndsAt);
  if (focus === "drop") return { kind: "drop" };
  const at = focus === "hold" ? releaseAfter(args.focusEndsAt!) : args.now;
  if (inQuietHours(at, args.timeZone)) {
    if (DROP_IN_QUIET_HOURS.has(args.type)) return { kind: "drop" };
    if (DEFER_IN_QUIET_HOURS.has(args.type)) {
      return { kind: "hold", releaseAt: quietHoursEnd(at, args.timeZone!) };
    }
  }
  return focus === "hold" ? { kind: "hold", releaseAt: at } : { kind: "send" };
}

// ---------------------------------------------------------------------------
// R14: rate caps (public.rate_limit_check)
// ---------------------------------------------------------------------------

/// What happens to a push when a rule is over its limit:
/// - "hold": a push_outbox row, released when the window resets. The push
///   is never lost (lost_day, escalations, reactions...).
/// - "passive": the push still goes, silently (interruption level passive).
///   Used for the reaction collapse: later reactions update the same push.
/// - "drop": the push is useless later (time-critical).
export type OnLimit = "hold" | "passive" | "drop";

export type RateRule = { key: string; windowSeconds: number; max: number; onLimit: OnLimit };

/// Time-critical types: held for an hour they would be stale. crew_started
/// is over by then; an exit request expires within its window (planFor would
/// skip it anyway) and the owner waits for the exit answer in the session.
const DROP_WHEN_RATE_LIMITED: ReadonlySet<PushType> = new Set([
  "crew_started",
  "exit_request",
  "exit_response",
]);

export function onPairLimit(type: PushType): OnLimit {
  return DROP_WHEN_RATE_LIMITED.has(type) ? "drop" : "hold";
}

/// The release time of a push that a rule held: when the window resets
/// (rate_limit_check's retry_after_seconds), plus a small margin.
export function rateReleaseAt(now: Date, retryAfterSeconds: number | null | undefined): Date {
  const wait = typeof retryAfterSeconds === "number" && retryAfterSeconds > 0
    ? retryAfterSeconds
    : PAIR_WINDOW_SECONDS;
  return new Date(now.getTime() + (wait + 5) * 1000);
}

/// At most 6 social pushes for each actor and recipient in each hour.
export const PAIR_WINDOW_SECONDS = 3600;
export const PAIR_MAX = 6;

/// Reactions to one alert collapse into one push (apns-collapse-id
/// "reactions.<alert_id>"). The first reaction in each 10 minutes makes a
/// sound; later ones update the same push silently. No reaction is dropped.
export const REACTION_WINDOW_SECONDS = 600;
export const REACTION_MAX = 1;

/// The rate rules of one push to one recipient, in order. The reaction rule
/// comes first. Its limit only makes the update silent.
/// Note: rate_limit_check uses fixed windows (epoch / window), not sliding
/// windows.
export function rateRules(args: {
  type: PushType;
  actorId: string;
  recipientId: string;
  alertId?: string | null;
}): RateRule[] {
  const rules: RateRule[] = [];
  // exit_closed only replaces a request that the recipient already got.
  if (args.type === "exit_closed") return rules;
  if (args.type === "reaction" && args.alertId) {
    rules.push({
      key: `social_push:reaction:${args.alertId}`,
      windowSeconds: REACTION_WINDOW_SECONDS,
      max: REACTION_MAX,
      onLimit: "passive",
    });
  }
  rules.push({
    key: `social_push:pair:${args.actorId}:${args.recipientId}`,
    windowSeconds: PAIR_WINDOW_SECONDS,
    max: PAIR_MAX,
    onLimit: onPairLimit(args.type),
  });
  return rules;
}

/// Minutes from `from` to `to`, rounded, min 0.
export function minutesBetween(from: string | Date, to: string | Date): number {
  const a = typeof from === "string" ? Date.parse(from) : from.getTime();
  const b = typeof to === "string" ? Date.parse(to) : to.getTime();
  if (Number.isNaN(a) || Number.isNaN(b)) return 0;
  return Math.max(0, Math.round((b - a) / 60000));
}

/// Minutes left until `to` for push text. Rounded down, min 1 while time is
/// left, 0 after.
/// Why down: the app (minutesLeftUntil) rounds up, but it counts from the
/// time the screen opens, after the push. A push that rounds up shows one
/// minute more than the screen that the tap opens (24 vs 23). Rounded down,
/// the push matches the screen for the first minute after it arrives.
export function minutesLeft(now: Date, to: string): number {
  const b = Date.parse(to);
  if (Number.isNaN(b)) return 0;
  const ms = b - now.getTime();
  if (ms <= 0) return 0;
  return Math.max(1, Math.floor(ms / 60000));
}
