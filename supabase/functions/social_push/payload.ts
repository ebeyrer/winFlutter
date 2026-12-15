/// Pure APNs payload logic for the social pushes.
/// This file has no network or database code. Deno tests cover it.
///
/// Contract with the iOS Notification Service Extension:
/// - aps["mutable-content"] is 1. Thus iOS starts the extension.
/// - The top-level key "image_url" is a string URL of the clown photo.
///   The key is absent when the alert has no photo.
/// - aps.category (when set) picks the lock screen actions (R10):
///   FRIEND_REQUEST, QUIT_ALERT, EXIT_REQUEST.
/// - aps["interruption-level"] is "time-sensitive" for exit_request, else
///   "active".
/// - The top-level keys alert_id, request_id and friendship_id are set when
///   they apply. The native action handler reads them.

export const APP_TITLE = "Win the Year";

/// The private bucket of the clown photos.
export const PHOTO_BUCKET = "clown-photos";

/// The signed URL expires after this number of seconds.
export const PHOTO_URL_EXPIRY_SECONDS = 3600;

export type InterruptionLevel = "active" | "time-sensitive";

export type ApnsPayload = {
  aps: {
    alert: { title: string; body: string };
    sound: string;
    "mutable-content": 1;
    "thread-id": string;
    category?: string;
    "interruption-level": InterruptionLevel;
  };
  route: string;
  image_url?: string;
  alert_id?: string;
  request_id?: string;
  friendship_id?: string;
};

/// The ids that the app and the notification actions need.
export type PayloadIds = {
  alertId?: string | null;
  requestId?: string | null;
  friendshipId?: string | null;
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
  imageUrl?: string | null;
  category?: string | null;
  interruptionLevel?: InterruptionLevel;
  ids?: PayloadIds;
}): ApnsPayload {
  const payload: ApnsPayload = {
    aps: {
      alert: { title: APP_TITLE, body: args.message },
      sound: "default",
      "mutable-content": 1,
      "thread-id": args.threadId,
      "interruption-level": args.interruptionLevel ?? "active",
    },
    route: args.route,
  };
  if (nonEmpty(args.category)) payload.aps.category = args.category;
  if (nonEmpty(args.imageUrl)) payload.image_url = args.imageUrl;
  if (nonEmpty(args.ids?.alertId)) payload.alert_id = args.ids.alertId;
  if (nonEmpty(args.ids?.requestId)) payload.request_id = args.ids.requestId;
  if (nonEmpty(args.ids?.friendshipId)) payload.friendship_id = args.ids.friendshipId;
  return payload;
}

/// The shape of the createSignedUrl result of supabase-js storage.
export type SignedUrlResult = {
  data: { signedUrl: string } | null;
  error: { message: string } | null;
};

export type SignUrl = (path: string, expiresIn: number) => Promise<SignedUrlResult>;

/// Returns a signed URL for the photo, or undefined.
/// A failure does not throw. The function logs it, and the push goes
/// without the image.
export async function photoUrlFor(
  photoPath: string | null | undefined,
  signUrl: SignUrl,
  log: (message: string) => void = console.warn,
): Promise<string | undefined> {
  if (typeof photoPath !== "string" || photoPath.length === 0) return undefined;
  try {
    const { data, error } = await signUrl(photoPath, PHOTO_URL_EXPIRY_SECONDS);
    if (error || !data || typeof data.signedUrl !== "string" || data.signedUrl.length === 0) {
      log(`social_push: signed URL failed for ${photoPath}: ${error?.message ?? "no URL"}`);
      return undefined;
    }
    return data.signedUrl;
  } catch (e) {
    log(`social_push: signed URL failed for ${photoPath}: ${String(e)}`);
    return undefined;
  }
}
