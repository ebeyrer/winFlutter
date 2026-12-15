/// Supabase Edge Function: clown_photo_expiry
///
/// Purpose (R18 in docs/CREW_V2_SPEC.md):
/// - A clown photo expires 24 hours after its alert
///   (quit_alerts.photo_expires_at).
/// - This function removes the expired files through the Storage API, then
///   clears quit_alerts.photo_path. photo_expires_at stays, so the app shows
///   "Photo expired".
/// - A reported photo (quit_alerts.photo_reported_at, set by report_content)
///   is moved to "review/<path>" instead, for moderation. Clients cannot read
///   that folder. quit_alerts.review_photo_path stores the new path.
/// - A review copy expires 90 days after the report (photo_reported_at).
///   This function removes it and clears quit_alerts.review_photo_path.
/// - public.clown_photo_removals lists photos whose alert is gone (account
///   deletion): review copies, and reported photos kept as evidence until
///   90 days after the report. Rows with remove_after <= now are removed,
///   then the row is deleted.
/// - The pg_cron job expire_clown_photos (each 15 minutes) calls this
///   function through pg_net when one or more photos are due.
///
/// Why an Edge Function and not SQL: a delete of storage.objects rows in SQL
/// removes only the metadata. The file stays in the storage backend, and
/// newer Storage versions block a direct delete. The Storage API removes both.
///
/// Expected request body: {} (no fields).
///
/// Auth:
/// - Requires `Authorization: Bearer <SUPABASE_SERVICE_ROLE_KEY>`.
///
/// Env vars required (Supabase sets them):
/// - SUPABASE_URL
/// - SUPABASE_SERVICE_ROLE_KEY

import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import {
  expiredPhotoBatches,
  pathChunks,
  PHOTO_BUCKET,
  reviewCutoff,
  reviewPathFor,
  splitReported,
} from "./plan.ts";

function jsonResponse(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}

function getEnv(name: string, fallback = ""): string {
  try {
    return Deno.env.get(name) ?? fallback;
  } catch (_) {
    return fallback;
  }
}

function requireServiceRoleAuth(req: Request, serviceRoleKey: string): boolean {
  const auth = (req.headers.get("Authorization") ?? "").trim();
  if (!auth.toLowerCase().startsWith("bearer ")) return false;
  const token = auth.slice("bearer ".length).trim();
  return token.length > 0 && token === serviceRoleKey;
}

/// The most alerts that one call handles. The job calls again 15 minutes later.
const MAX_ALERTS = 500;

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return jsonResponse(405, { error: "Method not allowed" });

  const supabaseUrl = getEnv("SUPABASE_URL");
  const serviceRoleKey = getEnv("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse(500, { error: "Supabase env not configured" });
  }
  if (!requireServiceRoleAuth(req, serviceRoleKey)) {
    return jsonResponse(401, { error: "Unauthorized" });
  }

  const db = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });
  const nowIso = new Date().toISOString();

  const { data, error } = await db
    .from("quit_alerts")
    .select("id, photo_path, photo_reported_at")
    .not("photo_path", "is", null)
    .lte("photo_expires_at", nowIso)
    .order("photo_expires_at", { ascending: true })
    .limit(MAX_ALERTS);
  if (error) return jsonResponse(500, { error: "query_failed", details: error.message });

  let removed = 0;
  let cleared = 0;
  const failures: string[] = [];

  const { reported, expired } = splitReported(data ?? []);
  let kept = 0;

  // Reported photos: move them to the review folder, then clear photo_path.
  for (const row of reported) {
    const from = row.photo_path as string;
    const to = reviewPathFor(from);
    const moved = await db.storage.from(PHOTO_BUCKET).move(from, to);
    if (moved.error) {
      // The file is gone (for example, the owner deleted it) or the move
      // failed. Remove it as usual so the job does not retry forever.
      failures.push(`review move ${row.id}: ${moved.error.message}`);
      expired.push(row);
      continue;
    }
    const upd = await db
      .from("quit_alerts")
      .update({ photo_path: null, review_photo_path: to })
      .eq("id", row.id)
      .select("id");
    if (upd.error) {
      failures.push(upd.error.message);
      continue;
    }
    kept += (upd.data ?? []).length;
  }

  for (const batch of expiredPhotoBatches(expired)) {
    // remove() does not fail for a file that is already gone. Thus a
    // missing file still clears photo_path.
    const res = await db.storage.from(PHOTO_BUCKET).remove(batch.paths);
    if (res.error) {
      // Keep photo_path. The next run tries again.
      failures.push(res.error.message);
      continue;
    }
    removed += (res.data ?? []).length;

    const upd = await db
      .from("quit_alerts")
      .update({ photo_path: null })
      .in("id", batch.alertIds)
      .lte("photo_expires_at", nowIso)
      .select("id");
    if (upd.error) {
      failures.push(upd.error.message);
      continue;
    }
    cleared += (upd.data ?? []).length;
  }

  // Review copies whose report is older than 90 days.
  const cutoffIso = reviewCutoff(new Date(nowIso)).toISOString();
  const review = await db
    .from("quit_alerts")
    .select("id, review_photo_path")
    .not("review_photo_path", "is", null)
    .lte("photo_reported_at", cutoffIso)
    .order("photo_reported_at", { ascending: true })
    .limit(MAX_ALERTS);
  if (review.error) {
    failures.push(`review query: ${review.error.message}`);
  } else {
    const reviewRows = (review.data ?? []).map((r) => ({
      id: r.id as string,
      photo_path: r.review_photo_path as string | null,
    }));
    for (const batch of expiredPhotoBatches(reviewRows)) {
      const res = await db.storage.from(PHOTO_BUCKET).remove(batch.paths);
      if (res.error) {
        // Keep review_photo_path. The next run tries again.
        failures.push(res.error.message);
        continue;
      }
      removed += (res.data ?? []).length;
      const upd = await db
        .from("quit_alerts")
        .update({ review_photo_path: null })
        .in("id", batch.alertIds)
        .select("id");
      if (upd.error) {
        failures.push(upd.error.message);
        continue;
      }
      cleared += (upd.data ?? []).length;
    }
  }

  // Photos whose alert is gone (account deletion), when due.
  const queued = await db
    .from("clown_photo_removals")
    .select("path")
    .lte("remove_after", nowIso)
    .order("remove_after", { ascending: true })
    .limit(MAX_ALERTS);
  if (queued.error) {
    failures.push(`removals query: ${queued.error.message}`);
  } else {
    for (const paths of pathChunks((queued.data ?? []).map((r) => r.path as string))) {
      const res = await db.storage.from(PHOTO_BUCKET).remove(paths);
      if (res.error) {
        // Keep the rows. The next run tries again.
        failures.push(res.error.message);
        continue;
      }
      removed += (res.data ?? []).length;
      const del = await db
        .from("clown_photo_removals")
        .delete()
        .in("path", paths)
        .lte("remove_after", nowIso)
        .select("path");
      if (del.error) {
        failures.push(del.error.message);
        continue;
      }
      cleared += (del.data ?? []).length;
    }
  }

  if (failures.length > 0) console.warn(`clown_photo_expiry: ${failures.join("; ")}`);
  return jsonResponse(failures.length > 0 ? 207 : 200, {
    removed,
    cleared,
    kept,
    failures: failures.length,
  });
});
