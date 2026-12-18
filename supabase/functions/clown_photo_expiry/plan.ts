/// Pure helpers of clown_photo_expiry. No network or database code.
/// Deno tests cover them (plan_test.ts).

/// The private bucket of the clown photos (same as social_push/payload.ts).
export const PHOTO_BUCKET = "clown-photos";

/// The Storage API removes at most this many files in one call (we keep a margin).
export const REMOVE_BATCH_SIZE = 100;

export type ExpiredRow = {
  id: string;
  photo_path: string | null;
  /// Set when a user reported the alert (report_content). The photo is kept
  /// for review instead of deleted.
  photo_reported_at?: string | null;
};

/// The folder of the photos kept for review. No storage policy lets a client
/// read it: the select policy matches only quit_alerts.photo_path and the
/// owner's own "<user_id>/" folder.
export const REVIEW_FOLDER = "review";

/// "<owner>/<session>.png" -> "review/<owner>/<session>.png".
export function reviewPathFor(photoPath: string): string {
  return `${REVIEW_FOLDER}/${photoPath}`;
}

/// Splits the expired rows into reported rows (kept for review) and the
/// others (deleted). Rows with no path are skipped.
export function splitReported(rows: ExpiredRow[]): { reported: ExpiredRow[]; expired: ExpiredRow[] } {
  const reported: ExpiredRow[] = [];
  const expired: ExpiredRow[] = [];
  for (const r of rows) {
    if (typeof r.photo_path !== "string" || r.photo_path.length === 0) continue;
    if (typeof r.photo_reported_at === "string" && r.photo_reported_at.length > 0) {
      reported.push(r);
    } else {
      expired.push(r);
    }
  }
  return { reported, expired };
}

export type PhotoBatch = { alertIds: string[]; paths: string[] };

/// Splits the expired alerts into batches. Rows with no path are skipped.
/// Two alerts with the same path share one remove.
export function expiredPhotoBatches(
  rows: ExpiredRow[],
  size: number = REMOVE_BATCH_SIZE,
): PhotoBatch[] {
  const batches: PhotoBatch[] = [];
  let current: PhotoBatch = { alertIds: [], paths: [] };
  for (const r of rows) {
    if (typeof r.photo_path !== "string" || r.photo_path.length === 0) continue;
    // Never delete evidence, even if a failed move is passed back here.
    if (r.photo_reported_at) continue;
    if (current.paths.length >= size && !current.paths.includes(r.photo_path)) {
      batches.push(current);
      current = { alertIds: [], paths: [] };
    }
    current.alertIds.push(r.id);
    if (!current.paths.includes(r.photo_path)) current.paths.push(r.photo_path);
  }
  if (current.alertIds.length > 0) batches.push(current);
  return batches;
}

/// A review copy expires this many days after the report
/// (quit_alerts.photo_reported_at). Same as expire_clown_photos in
/// 20261216000001_data_retention.sql.
export const REVIEW_RETENTION_DAYS = 90;

/// Review copies whose report is at or before this time are due.
export function reviewCutoff(now: Date, days: number = REVIEW_RETENTION_DAYS): Date {
  return new Date(now.getTime() - days * 24 * 60 * 60 * 1000);
}

/// Splits paths into chunks of at most [size], without duplicates or empty
/// paths (for the Storage API remove).
export function pathChunks(paths: Array<string | null | undefined>, size: number = REMOVE_BATCH_SIZE): string[][] {
  const unique: string[] = [];
  for (const p of paths) {
    if (typeof p === "string" && p.length > 0 && !unique.includes(p)) unique.push(p);
  }
  const chunks: string[][] = [];
  for (let i = 0; i < unique.length; i += size) chunks.push(unique.slice(i, i + size));
  return chunks;
}
