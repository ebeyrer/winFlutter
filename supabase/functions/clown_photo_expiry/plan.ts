/// Pure helpers of clown_photo_expiry. No network or database code.
/// Deno tests cover them (plan_test.ts).

/// The private bucket of the clown photos (same as social_push/payload.ts).
export const PHOTO_BUCKET = "clown-photos";

/// The Storage API removes at most this many files in one call (we keep a margin).
export const REMOVE_BATCH_SIZE = 100;

export type ExpiredRow = { id: string; photo_path: string | null };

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
