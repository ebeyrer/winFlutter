/// Pure APNs environment logic (R1 in docs/CREW_V2_SPEC.md).
/// This file has no network code and no npm imports. Deno tests cover it
/// (supabase/functions/social_push/apns_test.ts).
///
/// Rules:
/// - A device row can store its environment (user_devices.apns_environment).
///   When it is set, the push uses that host first.
/// - With no value, the push uses APNS_USE_SANDBOX. Its default is now false
///   (production): TestFlight and App Store builds use production.
/// - On HTTP 400 with reason BadDeviceToken, the push tries the other host
///   one time. The environment that works is stored on the device row.

export type ApnsEnvironment = "development" | "production";

export const APNS_HOSTS: Record<ApnsEnvironment, string> = {
  development: "https://api.sandbox.push.apple.com",
  production: "https://api.push.apple.com",
};

export function apnsHost(env: ApnsEnvironment): string {
  return APNS_HOSTS[env];
}

export function otherEnvironment(env: ApnsEnvironment): ApnsEnvironment {
  return env === "production" ? "development" : "production";
}

/// APNS_USE_SANDBOX: only "true" (any case, trimmed) means sandbox.
/// A missing or other value means production.
export function parseUseSandbox(raw: string | null | undefined): boolean {
  return (raw ?? "").trim().toLowerCase() === "true";
}

export function isApnsEnvironment(v: unknown): v is ApnsEnvironment {
  return v === "development" || v === "production";
}

/// The environment of the first try.
export function firstEnvironment(
  deviceEnvironment: string | null | undefined,
  useSandbox: boolean,
): ApnsEnvironment {
  if (isApnsEnvironment(deviceEnvironment)) return deviceEnvironment;
  return useSandbox ? "development" : "production";
}

/// The "reason" of an APNs error body ({"reason":"BadDeviceToken"}), or null.
export function apnsReason(body: string | null | undefined): string | null {
  if (!body) return null;
  try {
    const parsed = JSON.parse(body);
    return typeof parsed?.reason === "string" ? parsed.reason : null;
  } catch (_) {
    return null;
  }
}

/// True when the token belongs to the other APNs environment.
export function isBadDeviceToken(status: number, reason: string | null): boolean {
  return status === 400 && reason === "BadDeviceToken";
}

export type ApnsAttempt = { status: number; reason: string | null };

export type ApnsResult = {
  ok: boolean;
  status: number;
  reason: string | null;
  /// The environment of the last try.
  environment: ApnsEnvironment;
  /// True when the push tried the other host.
  retried: boolean;
  /// The environment to store on the device row, or null (no change).
  storeEnvironment: ApnsEnvironment | null;
  /// True when APNs says the token is not valid any more (HTTP 410).
  unregistered: boolean;
};

/// Sends with `send(env)`, then tries the other host once on BadDeviceToken.
/// `send` does the HTTP call. Tests pass a fake.
export async function sendWithFallback(
  deviceEnvironment: string | null | undefined,
  useSandbox: boolean,
  send: (env: ApnsEnvironment) => Promise<ApnsAttempt>,
): Promise<ApnsResult> {
  const first = firstEnvironment(deviceEnvironment, useSandbox);
  let env = first;
  let attempt = await send(env);
  let retried = false;
  if (isBadDeviceToken(attempt.status, attempt.reason)) {
    env = otherEnvironment(first);
    attempt = await send(env);
    retried = true;
  }
  const ok = attempt.status >= 200 && attempt.status < 300;
  const stored = isApnsEnvironment(deviceEnvironment) ? deviceEnvironment : null;
  return {
    ok,
    status: attempt.status,
    reason: attempt.reason,
    environment: env,
    retried,
    storeEnvironment: ok && stored !== env ? env : null,
    unregistered: attempt.status === 410,
  };
}
