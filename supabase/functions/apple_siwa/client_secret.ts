/// The client secret for the Sign in with Apple REST API.
///
/// Apple wants a JWT signed with ES256 and the Sign in with Apple key (.p8):
/// - header: { alg: "ES256", kid: <key id> }
/// - payload: { iss: <team id>, iat, exp, aud: "https://appleid.apple.com",
///   sub: <client id> }
/// The function makes a new secret for each request. The secret lives for
/// 5 minutes. Apple allows at most 6 months.

export interface AppleConfig {
  teamId: string;
  keyId: string;
  /// The bundle id of the app, because the app gets the authorization code.
  clientId: string;
  /// The contents of the .p8 file (PKCS #8 PEM).
  privateKeyP8: string;
}

export const APPLE_AUDIENCE = "https://appleid.apple.com";
export const CLIENT_SECRET_TTL_SECONDS = 300;

/// Reads the config from the environment. Returns null if a value is missing.
export function appleConfigFromEnv(get: (name: string) => string | undefined): AppleConfig | null {
  const teamId = (get("APPLE_TEAM_ID") ?? "").trim();
  const keyId = (get("APPLE_SIWA_KEY_ID") ?? "").trim();
  const clientId = (get("APPLE_CLIENT_ID") ?? "com.wintheyear.app").trim();
  const privateKeyP8 = (get("APPLE_SIWA_PRIVATE_KEY_P8") ?? "").trim();
  if (!teamId || !keyId || !clientId || !privateKeyP8) return null;
  return { teamId, keyId, clientId, privateKeyP8 };
}

export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function base64UrlDecode(text: string): Uint8Array<ArrayBuffer> {
  const padded = text.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((text.length + 3) % 4);
  const binary = atob(padded);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

function base64UrlJson(value: unknown): string {
  return base64UrlEncode(new TextEncoder().encode(JSON.stringify(value)));
}

/// Changes a PEM key to DER bytes.
///
/// A secret store can keep the line breaks as the two characters "\n".
/// The function accepts both forms.
export function pemToDer(pem: string): Uint8Array<ArrayBuffer> {
  const body = pem
    .replace(/\\n/g, "\n")
    .replace(/-----BEGIN [A-Z ]+-----/g, "")
    .replace(/-----END [A-Z ]+-----/g, "")
    .replace(/\s+/g, "");
  if (!body) throw new Error("empty_private_key");
  const binary = atob(body);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

export async function importP8Key(pem: string): Promise<CryptoKey> {
  return await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(pem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
}

/// Makes the client secret JWT.
///
/// WebCrypto gives the ECDSA signature as r || s (64 bytes). That is the
/// form that JWS ES256 uses, so no DER change is necessary.
export async function buildClientSecret(
  config: AppleConfig,
  nowSeconds: number = Math.floor(Date.now() / 1000),
): Promise<string> {
  const header = { alg: "ES256", kid: config.keyId, typ: "JWT" };
  const payload = {
    iss: config.teamId,
    iat: nowSeconds,
    exp: nowSeconds + CLIENT_SECRET_TTL_SECONDS,
    aud: APPLE_AUDIENCE,
    sub: config.clientId,
  };
  const signingInput = `${base64UrlJson(header)}.${base64UrlJson(payload)}`;
  const key = await importP8Key(config.privateKeyP8);
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(signingInput),
  );
  return `${signingInput}.${base64UrlEncode(new Uint8Array(signature))}`;
}

/// Reads the payload of a JWT. It does not verify the signature.
///
/// Use it only for a token that came from Apple over TLS in this request.
export function decodeJwtPayload(token: string): Record<string, unknown> | null {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  try {
    const json = new TextDecoder().decode(base64UrlDecode(parts[1]));
    const value = JSON.parse(json);
    return value && typeof value === "object" ? value as Record<string, unknown> : null;
  } catch (_) {
    return null;
  }
}
