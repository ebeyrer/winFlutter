/// APNs network code shared by social_push and remote_focus_push.
/// The pure environment rules are in apns.ts.

import { importPKCS8, SignJWT } from "npm:jose@6.1.3";
import { type ApnsAttempt, type ApnsEnvironment, apnsHost, apnsReason } from "./apns.ts";

export async function makeApnsJwt(args: {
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

/// One POST to one APNs host. Returns the status and the error reason.
export async function postApns(args: {
  environment: ApnsEnvironment;
  token: string;
  jwt: string;
  topic: string;
  pushType: "alert" | "background";
  priority: "5" | "10";
  payload: unknown;
  /// apns-expiration (UNIX seconds). Absent: APNs picks its default.
  expiration?: number;
  /// apns-collapse-id (at most 64 bytes).
  collapseId?: string;
}): Promise<ApnsAttempt> {
  const headers: Record<string, string> = {
    "authorization": `bearer ${args.jwt}`,
    "apns-topic": args.topic,
    "apns-push-type": args.pushType,
    "apns-priority": args.priority,
    "content-type": "application/json",
  };
  if (typeof args.expiration === "number" && Number.isFinite(args.expiration)) {
    headers["apns-expiration"] = String(Math.max(0, Math.floor(args.expiration)));
  }
  if (args.collapseId) headers["apns-collapse-id"] = args.collapseId;
  const res = await fetch(
    `${apnsHost(args.environment)}/3/device/${encodeURIComponent(args.token)}`,
    {
      method: "POST",
      headers,
      body: JSON.stringify(args.payload),
    },
  );
  const text = await res.text().catch(() => "");
  return { status: res.status, reason: res.ok ? null : apnsReason(text) };
}
