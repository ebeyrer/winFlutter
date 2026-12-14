/// Pure APNs payload logic for the social pushes.
/// This file has no network or database code. Deno tests cover it.
///
/// Contract with iOS:
/// - Social pushes are text only. They never carry a clown photo or a photo
///   URL: a photo expires after 24 hours (R18), and an image attachment would
///   outlive it in Notification Center. The photo is shown only in the app,
///   while it has not expired.
/// - aps["mutable-content"] is absent. Thus the Notification Service
///   Extension does not run for these pushes.
/// - aps.category (when set) picks the lock screen actions (R10):
///   FRIEND_REQUEST, QUIT_ALERT, EXIT_REQUEST.
/// - aps["interruption-level"]: "time-sensitive" only for an emergency
///   exit_request, "passive" for exit_closed, else "active".
/// - The top-level keys alert_id, request_id and friendship_id are set when
///   they apply. The native action handler reads them.

export const APP_TITLE = "Win the Year";

export type InterruptionLevel = "passive" | "active" | "time-sensitive";

export type ApnsPayload = {
  aps: {
    alert: { title: string; body: string };
    sound?: string;
    "thread-id": string;
    category?: string;
    "interruption-level": InterruptionLevel;
  };
  route: string;
  alert_id?: string;
  request_id?: string;
  friendship_id?: string;
  session_id?: string;
};

/// The ids that the app and the notification actions need.
export type PayloadIds = {
  alertId?: string | null;
  requestId?: string | null;
  friendshipId?: string | null;
  /// crew_started: the lock screen invite actions need the session id.
  sessionId?: string | null;
};

/// Returns the thread id of a push. iOS groups pushes with the same thread id.
/// The actor is the person that caused the push. Thus the pushes of one
/// person go into one group.
export function threadIdFor(actorId: string): string {
  return `social.${actorId}`;
}

function nonEmpty(v: string | null | undefined): v is string {
  return typeof v === "string" && v.length > 0;
}

export function buildApnsPayload(args: {
  message: string;
  route: string;
  threadId: string;
  category?: string | null;
  interruptionLevel?: InterruptionLevel;
  ids?: PayloadIds;
}): ApnsPayload {
  const level = args.interruptionLevel ?? "active";
  const payload: ApnsPayload = {
    aps: {
      alert: { title: APP_TITLE, body: args.message },
      "thread-id": args.threadId,
      "interruption-level": level,
    },
    route: args.route,
  };
  // A passive push is silent.
  if (level !== "passive") payload.aps.sound = "default";
  if (nonEmpty(args.category)) payload.aps.category = args.category;
  if (nonEmpty(args.ids?.alertId)) payload.alert_id = args.ids.alertId;
  if (nonEmpty(args.ids?.requestId)) payload.request_id = args.ids.requestId;
  if (nonEmpty(args.ids?.friendshipId)) payload.friendship_id = args.ids.friendshipId;
  if (nonEmpty(args.ids?.sessionId)) payload.session_id = args.ids.sessionId;
  return payload;
}
