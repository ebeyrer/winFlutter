/// Origin policy and CORS headers for Edge Functions that a browser may call.
///
/// Native iOS, macOS and Android clients send no `Origin` header, so the
/// policy only applies to browsers.
///
/// - No `Origin` header: allowed (native app, server, curl). No CORS headers.
/// - Allowlist set (comma-separated, exact match): only those origins.
/// - Allowlist empty: only loopback origins (http://localhost:*,
///   http://127.0.0.1:*, http://[::1]:*) so `flutter run -d chrome` still
///   works in development. Any other site is refused.
///
/// Before, an empty allowlist reflected every origin into
/// `Access-Control-Allow-Origin`, so any web page could make a signed-in
/// user's browser call the endpoint (cost abuse, unwanted actions).

export function parseAllowedOrigins(raw: string): Set<string> {
  const set = new Set<string>();
  for (const part of raw.split(",")) {
    const o = part.trim().replace(/\/+$/, "");
    if (o) set.add(o);
  }
  return set;
}

const LOOPBACK_HOSTS = new Set(["localhost", "127.0.0.1", "[::1]"]);

export function isLoopbackOrigin(origin: string): boolean {
  let url: URL;
  try {
    url = new URL(origin);
  } catch (_) {
    return false;
  }
  if (url.protocol !== "http:" && url.protocol !== "https:") return false;
  // An origin has no path, query, fragment or credentials.
  if (url.username || url.password) return false;
  if (`${url.protocol}//${url.host}` !== origin) return false;
  return LOOPBACK_HOSTS.has(url.hostname);
}

/// Whether a request with this `Origin` header may proceed.
export function isOriginAllowed(origin: string | null, allowedOrigins: Set<string>): boolean {
  if (origin === null) return true;
  if (allowedOrigins.size > 0) return allowedOrigins.has(origin);
  return isLoopbackOrigin(origin);
}

/// CORS headers for an allowed browser origin; empty otherwise.
export function buildCorsHeaders(
  origin: string | null,
  allowedOrigins: Set<string>,
  opts: { methods?: string; headers?: string } = {},
): Record<string, string> {
  if (origin === null || !isOriginAllowed(origin, allowedOrigins)) return {};
  return {
    "Access-Control-Allow-Origin": origin,
    "Vary": "Origin",
    "Access-Control-Allow-Methods": opts.methods ?? "POST, OPTIONS",
    "Access-Control-Allow-Headers": opts.headers ?? "authorization, content-type",
    "Access-Control-Max-Age": "86400",
  };
}
