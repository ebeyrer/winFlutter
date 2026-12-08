/// Calls to the Sign in with Apple REST API.
///
/// - POST https://appleid.apple.com/auth/token changes the authorization code
///   for a refresh token.
/// - POST https://appleid.apple.com/auth/revoke revokes the refresh token.
///   Apple then removes the link between the Apple ID and the app.

import { decodeJwtPayload } from "./client_secret.ts";

export const APPLE_TOKEN_URL = "https://appleid.apple.com/auth/token";
export const APPLE_REVOKE_URL = "https://appleid.apple.com/auth/revoke";

export type FetchFn = (input: string, init?: RequestInit) => Promise<Response>;

/// A call to Apple that did not succeed. [status] is 0 for a network error.
export class AppleApiError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
  ) {
    super(`apple_api_error status=${status} code=${code}`);
  }

  /// True for a network error or a server error at Apple.
  get retryable(): boolean {
    return this.status === 0 || this.status >= 500;
  }
}

async function postForm(
  fetchFn: FetchFn,
  url: string,
  form: Record<string, string>,
): Promise<Response> {
  try {
    return await fetchFn(url, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams(form).toString(),
    });
  } catch (_) {
    throw new AppleApiError(0, "network");
  }
}

async function errorCode(res: Response): Promise<string> {
  try {
    const body = await res.json();
    if (body && typeof body.error === "string") return body.error;
  } catch (_) {
    // Apple sent no JSON.
  }
  return "unknown";
}

export interface CodeExchangeResult {
  refreshToken: string;
  /// The "sub" claim of the identity token in the response, or null.
  appleSub: string | null;
}

export async function exchangeAuthorizationCode(args: {
  clientId: string;
  clientSecret: string;
  code: string;
  fetchFn: FetchFn;
}): Promise<CodeExchangeResult> {
  const res = await postForm(args.fetchFn, APPLE_TOKEN_URL, {
    client_id: args.clientId,
    client_secret: args.clientSecret,
    code: args.code,
    grant_type: "authorization_code",
  });
  if (!res.ok) throw new AppleApiError(res.status, await errorCode(res));

  const body = await res.json().catch(() => null);
  const refreshToken = body && typeof body.refresh_token === "string" ? body.refresh_token : "";
  if (!refreshToken) throw new AppleApiError(res.status, "no_refresh_token");

  const idToken = body && typeof body.id_token === "string" ? body.id_token : "";
  const sub = idToken ? decodeJwtPayload(idToken)?.sub : null;
  return { refreshToken, appleSub: typeof sub === "string" ? sub : null };
}

export async function revokeRefreshToken(args: {
  clientId: string;
  clientSecret: string;
  refreshToken: string;
  fetchFn: FetchFn;
}): Promise<void> {
  const res = await postForm(args.fetchFn, APPLE_REVOKE_URL, {
    client_id: args.clientId,
    client_secret: args.clientSecret,
    token: args.refreshToken,
    token_type_hint: "refresh_token",
  });
  // Apple returns 200 with an empty body on success.
  if (!res.ok) throw new AppleApiError(res.status, await errorCode(res));
  await res.body?.cancel();
}
