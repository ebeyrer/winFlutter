/// Auth check for Edge Functions that only the database (pg_net triggers,
/// pg_cron) may call: `Authorization: Bearer <SUPABASE_SERVICE_ROLE_KEY>`.
///
/// The comparison takes the same time wherever the first difference is, so
/// response timing does not leak how much of a guessed key is right.

const encoder = new TextEncoder();

/// Constant-time string equality (time depends only on the lengths).
export function timingSafeEqual(a: string, b: string): boolean {
  const ab = encoder.encode(a);
  const bb = encoder.encode(b);
  const len = Math.max(ab.length, bb.length);
  let diff = ab.length ^ bb.length;
  for (let i = 0; i < len; i++) {
    diff |= (ab[i] ?? 0) ^ (bb[i] ?? 0);
  }
  return diff === 0;
}

/// True when the request carries the service role key as a bearer token.
/// An empty key never matches, so a function with no key configured refuses
/// every call.
export function requireServiceRoleAuth(req: Request, serviceRoleKey: string): boolean {
  if (!serviceRoleKey) return false;
  const auth = (req.headers.get("Authorization") ?? "").trim();
  if (!auth.toLowerCase().startsWith("bearer ")) return false;
  const token = auth.slice("bearer ".length).trim();
  return token.length > 0 && timingSafeEqual(token, serviceRoleKey);
}
