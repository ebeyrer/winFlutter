/// The request handler of the apple_siwa Edge Function.
///
/// POST with the JWT of the user in the Authorization header.
///
/// Body { action: "store_code", code }:
///   The app sends the authorization code right after Sign in with Apple.
///   The function gets a refresh token from Apple and keeps it in
///   public.apple_siwa_tokens (service role only).
///
/// Body { action: "revoke" }:
///   The app sends this before delete_my_account. The function revokes the
///   refresh token at Apple and deletes the row. The function returns 200
///   also when the revoke fails, because the account deletion must continue.
///   It logs the failure.
///
/// The function never returns or logs a token or a code.

import {
  AppleApiError,
  exchangeAuthorizationCode,
  type FetchFn,
  revokeRefreshToken,
} from "./apple_api.ts";
import { type AppleConfig, buildClientSecret } from "./client_secret.ts";

export const MAX_CODE_LENGTH = 2048;

export interface SiwaUser {
  id: string;
  /// The "sub" of the Apple identity of the user. Null if the user has no
  /// Apple identity.
  appleSub: string | null;
}

export interface TokenStore {
  save(userId: string, appleSub: string, refreshToken: string): Promise<void>;
  get(userId: string): Promise<string | null>;
  remove(userId: string): Promise<void>;
}

export type LogFn = (event: string, details: Record<string, unknown>) => void;

export interface HandlerDeps {
  getUser(jwt: string): Promise<SiwaUser | null>;
  store: TokenStore;
  /// Null if a secret is missing.
  config: AppleConfig | null;
  fetchFn: FetchFn;
  log: LogFn;
  nowSeconds?: () => number;
}

function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}

function bearer(req: Request): string | null {
  const raw = req.headers.get("Authorization") ?? "";
  const match = /^Bearer\s+(.+)$/i.exec(raw.trim());
  return match ? match[1].trim() : null;
}

function errorDetails(e: unknown): Record<string, unknown> {
  if (e instanceof AppleApiError) return { status: e.status, code: e.code };
  return { error: e instanceof Error ? e.name : "unknown" };
}

export async function handleRequest(req: Request, deps: HandlerDeps): Promise<Response> {
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  const jwt = bearer(req);
  if (!jwt) return json(401, { error: "unauthorized" });

  let user: SiwaUser | null = null;
  try {
    user = await deps.getUser(jwt);
  } catch (_) {
    user = null;
  }
  if (!user) return json(401, { error: "unauthorized" });

  let body: unknown;
  try {
    body = await req.json();
  } catch (_) {
    return json(400, { error: "invalid_json" });
  }
  const action = body && typeof body === "object" ? (body as Record<string, unknown>).action : null;

  if (action === "store_code") {
    const code = (body as Record<string, unknown>).code;
    if (typeof code !== "string" || code.length === 0 || code.length > MAX_CODE_LENGTH) {
      return json(400, { error: "invalid_code" });
    }
    return await storeCode(user, code, deps);
  }
  if (action === "revoke") {
    return await revoke(user, deps);
  }
  return json(400, { error: "unknown_action" });
}

async function storeCode(user: SiwaUser, code: string, deps: HandlerDeps): Promise<Response> {
  if (!user.appleSub) return json(400, { error: "not_apple_user" });
  if (!deps.config) {
    deps.log("apple_siwa_not_configured", { action: "store_code", user_id: user.id });
    return json(503, { error: "not_configured" });
  }

  try {
    const clientSecret = await buildClientSecret(deps.config, deps.nowSeconds?.());
    const result = await exchangeAuthorizationCode({
      clientId: deps.config.clientId,
      clientSecret,
      code,
      fetchFn: deps.fetchFn,
    });
    // The code must belong to the Apple identity of the caller.
    if (result.appleSub !== null && result.appleSub !== user.appleSub) {
      deps.log("apple_code_sub_mismatch", { user_id: user.id });
      return json(400, { error: "sub_mismatch" });
    }
    await deps.store.save(user.id, user.appleSub, result.refreshToken);
    return json(200, { stored: true });
  } catch (e) {
    deps.log("apple_code_exchange_failed", { user_id: user.id, ...errorDetails(e) });
    return json(502, { error: "exchange_failed" });
  }
}

async function revoke(user: SiwaUser, deps: HandlerDeps): Promise<Response> {
  let refreshToken: string | null;
  try {
    refreshToken = await deps.store.get(user.id);
  } catch (e) {
    deps.log("apple_revoke_failed", { user_id: user.id, stage: "read", ...errorDetails(e) });
    return json(200, { revoked: false, reason: "store_error" });
  }
  if (!refreshToken) {
    // No code exchange happened for this user. Nothing to revoke.
    deps.log("apple_revoke_skipped", { user_id: user.id, reason: "no_token" });
    return json(200, { revoked: false, reason: "no_token" });
  }
  if (!deps.config) {
    deps.log("apple_siwa_not_configured", { action: "revoke", user_id: user.id });
    return json(200, { revoked: false, reason: "not_configured" });
  }

  // One retry for a network error or a server error at Apple.
  let lastError: unknown = null;
  for (let attempt = 1; attempt <= 2; attempt++) {
    try {
      const clientSecret = await buildClientSecret(deps.config, deps.nowSeconds?.());
      await revokeRefreshToken({
        clientId: deps.config.clientId,
        clientSecret,
        refreshToken,
        fetchFn: deps.fetchFn,
      });
      lastError = null;
      break;
    } catch (e) {
      lastError = e;
      if (!(e instanceof AppleApiError && e.retryable)) break;
    }
  }
  if (lastError !== null) {
    deps.log("apple_revoke_failed", { user_id: user.id, stage: "apple", ...errorDetails(lastError) });
    return json(200, { revoked: false, reason: "apple_error" });
  }

  try {
    await deps.store.remove(user.id);
  } catch (e) {
    // delete_my_account deletes the row next. Only log.
    deps.log("apple_token_remove_failed", { user_id: user.id, ...errorDetails(e) });
  }
  return json(200, { revoked: true });
}
