/// Pure push rules of social_push: types, categories, the R12 hold and the
/// R14 rate caps. This file has no network or database code. Deno tests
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
  "stake_owed",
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
    default:
      return null;
  }
}

/// aps["interruption-level"]: exit_request breaks through a Focus mode.
export function interruptionLevelFor(type: PushType): "active" | "time-sensitive" {
  return type === "exit_request" ? "time-sensitive" : "active";
}

// ---------------------------------------------------------------------------
// R12: hold while the recipient focuses
// ---------------------------------------------------------------------------

/// A held push goes out this long after the planned end of the session.
export const HOLD_GRACE_SECONDS = 60;

/// Time-critical pushes: they are useless after the session, so they are
/// dropped instead of held.
const DROP_WHEN_FOCUSING: ReadonlySet<PushType> = new Set(["crew_started", "exit_request"]);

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
// R14: rate caps (public.rate_limit_check)
// ---------------------------------------------------------------------------

export type RateRule = { key: string; windowSeconds: number; max: number };

/// At most 6 social pushes for each actor and recipient in each hour.
export const PAIR_WINDOW_SECONDS = 3600;
export const PAIR_MAX = 6;

/// Reactions to one alert collapse into one push for each 10 minutes.
export const REACTION_WINDOW_SECONDS = 600;
export const REACTION_MAX = 1;

/// The rate rules of one push to one recipient. The reaction rule comes
/// first: a collapsed reaction does not use the pair budget.
/// Note: rate_limit_check uses fixed windows (epoch / window), not sliding
/// windows.
export function rateRules(args: {
  type: PushType;
  actorId: string;
  recipientId: string;
  alertId?: string | null;
}): RateRule[] {
  const rules: RateRule[] = [];
  if (args.type === "reaction" && args.alertId) {
    rules.push({
      key: `social_push:reaction:${args.alertId}`,
      windowSeconds: REACTION_WINDOW_SECONDS,
      max: REACTION_MAX,
    });
  }
  rules.push({
    key: `social_push:pair:${args.actorId}:${args.recipientId}`,
    windowSeconds: PAIR_WINDOW_SECONDS,
    max: PAIR_MAX,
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

/// Minutes left until `to`, rounded up, min 0 (the same rule as minutes_left).
export function minutesLeft(now: Date, to: string): number {
  const b = Date.parse(to);
  if (Number.isNaN(b)) return 0;
  return Math.max(0, Math.ceil((b - now.getTime()) / 60000));
}
