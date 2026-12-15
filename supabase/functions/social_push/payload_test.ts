import { assertEquals } from "jsr:@std/assert@1";
import {
  APP_TITLE,
  buildApnsPayload,
  PHOTO_URL_EXPIRY_SECONDS,
  photoUrlFor,
  type SignedUrlResult,
  threadIdFor,
} from "./payload.ts";

const OWNER = "a0000000-0000-0000-0000-000000000000";

Deno.test("payload has mutable-content, title, body, sound and thread id", () => {
  const p = buildApnsPayload({
    message: "Evan quit focus 18 min early.",
    route: "/social/alerts/x",
    threadId: threadIdFor(OWNER),
  });
  assertEquals(p.aps["mutable-content"], 1);
  assertEquals(p.aps.alert.title, APP_TITLE);
  assertEquals(p.aps.alert.title, "Win the Year");
  assertEquals(p.aps.alert.body, "Evan quit focus 18 min early.");
  assertEquals(p.aps.sound, "default");
  assertEquals(p.aps["thread-id"], `social.${OWNER}`);
  assertEquals(p.route, "/social/alerts/x");
});

Deno.test("payload has top-level image_url when a photo URL exists", () => {
  const p = buildApnsPayload({
    message: "m",
    route: "/r",
    threadId: "t",
    imageUrl: "https://example.test/signed.png?token=abc",
  });
  assertEquals(p.image_url, "https://example.test/signed.png?token=abc");
  const json = JSON.parse(JSON.stringify(p));
  assertEquals(typeof json.image_url, "string");
  assertEquals("image_url" in json.aps, false);
});

Deno.test("payload has no image_url key without a photo", () => {
  for (const imageUrl of [undefined, null, ""]) {
    const json = JSON.parse(
      JSON.stringify(buildApnsPayload({ message: "m", route: "/r", threadId: "t", imageUrl })),
    );
    assertEquals("image_url" in json, false);
  }
});

Deno.test("the pushes of one person share a thread id", () => {
  assertEquals(threadIdFor(OWNER), threadIdFor(OWNER));
  assertEquals(threadIdFor(OWNER) === threadIdFor("b0000000-0000-0000-0000-000000000000"), false);
});

Deno.test("photoUrlFor signs the path with a 3600 s expiry", async () => {
  const calls: Array<[string, number]> = [];
  const url = await photoUrlFor(`${OWNER}/s1.png`, (path, expiresIn) => {
    calls.push([path, expiresIn]);
    return Promise.resolve({ data: { signedUrl: "https://example.test/s1" }, error: null });
  });
  assertEquals(url, "https://example.test/s1");
  assertEquals(calls, [[`${OWNER}/s1.png`, 3600]]);
  assertEquals(PHOTO_URL_EXPIRY_SECONDS, 3600);
});

Deno.test("photoUrlFor does not sign when the alert has no photo", async () => {
  let called = 0;
  const sign = (): Promise<SignedUrlResult> => {
    called++;
    return Promise.resolve({ data: { signedUrl: "x" }, error: null });
  };
  assertEquals(await photoUrlFor(null, sign), undefined);
  assertEquals(await photoUrlFor(undefined, sign), undefined);
  assertEquals(await photoUrlFor("", sign), undefined);
  assertEquals(called, 0);
});

Deno.test("a signing error gives no image, logs, and the push still goes", async () => {
  const logs: string[] = [];
  const url = await photoUrlFor(
    `${OWNER}/s1.png`,
    () => Promise.resolve({ data: null, error: { message: "Object not found" } }),
    (m) => logs.push(m),
  );
  assertEquals(url, undefined);
  assertEquals(logs.length, 1);
  const json = JSON.parse(
    JSON.stringify(buildApnsPayload({ message: "m", route: "/r", threadId: "t", imageUrl: url })),
  );
  assertEquals("image_url" in json, false);
  assertEquals(json.aps["mutable-content"], 1);
  assertEquals(json.aps.alert.body, "m");
});

Deno.test("a signing exception gives no image and does not throw", async () => {
  const logs: string[] = [];
  const url = await photoUrlFor(
    `${OWNER}/s1.png`,
    () => Promise.reject(new Error("network down")),
    (m) => logs.push(m),
  );
  assertEquals(url, undefined);
  assertEquals(logs.length, 1);
});

Deno.test("payload: category, interruption level and ids", () => {
  const p = buildApnsPayload({
    message: "m",
    route: "/crew/exit/r1",
    threadId: "t",
    category: "EXIT_REQUEST",
    interruptionLevel: "time-sensitive",
    ids: { requestId: "r1", alertId: null, friendshipId: "" },
  });
  const json = JSON.parse(JSON.stringify(p));
  assertEquals(json.aps.category, "EXIT_REQUEST");
  assertEquals(json.aps["interruption-level"], "time-sensitive");
  assertEquals(json.request_id, "r1");
  assertEquals("alert_id" in json, false);
  assertEquals("friendship_id" in json, false);
  assertEquals("request_id" in json.aps, false);
});

Deno.test("payload: no category key and active level by default", () => {
  const json = JSON.parse(
    JSON.stringify(buildApnsPayload({ message: "m", route: "/r", threadId: "t" })),
  );
  assertEquals("category" in json.aps, false);
  assertEquals(json.aps["interruption-level"], "active");
  const q = JSON.parse(JSON.stringify(buildApnsPayload({
    message: "m",
    route: "/r",
    threadId: "t",
    category: "QUIT_ALERT",
    ids: { alertId: "a1", friendshipId: "f1" },
  })));
  assertEquals(q.aps.category, "QUIT_ALERT");
  assertEquals(q.alert_id, "a1");
  assertEquals(q.friendship_id, "f1");
});
