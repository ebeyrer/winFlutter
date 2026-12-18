import { assertEquals } from "jsr:@std/assert@1";
import {
  expiredPhotoBatches,
  pathChunks,
  PHOTO_BUCKET,
  REVIEW_RETENTION_DAYS,
  reviewCutoff,
  reviewPathFor,
  splitReported,
} from "./plan.ts";

Deno.test("the bucket is clown-photos", () => {
  assertEquals(PHOTO_BUCKET, "clown-photos");
});

Deno.test("rows with no path are skipped", () => {
  assertEquals(
    expiredPhotoBatches([{ id: "a", photo_path: null }, { id: "b", photo_path: "" }]),
    [],
  );
});

Deno.test("one batch for a few rows; a shared path is removed once", () => {
  assertEquals(
    expiredPhotoBatches([
      { id: "a", photo_path: "u/s1.png" },
      { id: "b", photo_path: "u/s2.png" },
      { id: "c", photo_path: "u/s1.png" },
    ]),
    [{ alertIds: ["a", "b", "c"], paths: ["u/s1.png", "u/s2.png"] }],
  );
});

Deno.test("batches split at the size", () => {
  const rows = [1, 2, 3, 4, 5].map((n) => ({ id: `a${n}`, photo_path: `u/s${n}.png` }));
  assertEquals(expiredPhotoBatches(rows, 2), [
    { alertIds: ["a1", "a2"], paths: ["u/s1.png", "u/s2.png"] },
    { alertIds: ["a3", "a4"], paths: ["u/s3.png", "u/s4.png"] },
    { alertIds: ["a5"], paths: ["u/s5.png"] },
  ]);
});

Deno.test("reported photos are kept for review in the review folder", () => {
  assertEquals(reviewPathFor("u/s1.png"), "review/u/s1.png");
  const { reported, expired } = splitReported([
    { id: "a", photo_path: "u/s1.png", photo_reported_at: "2026-12-14T10:00:00Z" },
    { id: "b", photo_path: "u/s2.png", photo_reported_at: null },
    { id: "c", photo_path: "u/s3.png" },
    { id: "d", photo_path: null, photo_reported_at: "2026-12-14T10:00:00Z" },
  ]);
  assertEquals(reported.map((r) => r.id), ["a"]);
  assertEquals(expired.map((r) => r.id), ["b", "c"]);
});

Deno.test("review copies are due 90 days after the report", () => {
  assertEquals(REVIEW_RETENTION_DAYS, 90);
  assertEquals(
    reviewCutoff(new Date("2026-12-31T00:00:00Z")).toISOString(),
    "2026-10-02T00:00:00.000Z",
  );
});

Deno.test("pathChunks drops empty and repeated paths and splits at the size", () => {
  assertEquals(pathChunks([]), []);
  assertEquals(
    pathChunks(["review/u/a.png", null, "", "review/u/a.png", "review/u/b.png", "u/c.png"], 2),
    [["review/u/a.png", "review/u/b.png"], ["u/c.png"]],
  );
});

Deno.test("a failed review move must never fall through to deletion", () => {
  assertEquals(expiredPhotoBatches([
    { id: "a", photo_path: "user/a.png", photo_reported_at: "2026-12-18" },
  ]), []);
});
