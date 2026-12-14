import { assertEquals } from "jsr:@std/assert@1";
import { APP_TITLE, buildApnsPayload, threadIdFor } from "./payload.ts";

const OWNER = "a0000000-0000-0000-0000-000000000000";

Deno.test("payload has title, body, sound and thread id, and no mutable-content", () => {
  const p = buildApnsPayload({
    message: "Evan quit focus 18 min early.",
    route: "/social/alerts/x",
    threadId: threadIdFor(OWNER),
  });
  const json = JSON.parse(JSON.stringify(p));
  // No Notification Service Extension: social pushes are text only.
  assertEquals("mutable-content" in json.aps, false);
  assertEquals(p.aps.alert.title, APP_TITLE);
  assertEquals(p.aps.alert.title, "Win the Year");
  assertEquals(p.aps.alert.body, "Evan quit focus 18 min early.");
  assertEquals(p.aps.sound, "default");
  assertEquals(p.aps["thread-id"], `social.${OWNER}`);
  assertEquals(p.route, "/social/alerts/x");
});

Deno.test("payload never has an image_url (photos expire, R18)", () => {
  const json = JSON.parse(
    JSON.stringify(buildApnsPayload({
      message: "m",
      route: "/r",
      threadId: "t",
      category: "QUIT_ALERT",
      ids: { alertId: "a1" },
    })),
  );
  assertEquals("image_url" in json, false);
  assertEquals(JSON.stringify(json).includes("http"), false);
});

Deno.test("the pushes of one person share a thread id", () => {
  assertEquals(threadIdFor(OWNER), threadIdFor(OWNER));
  assertEquals(threadIdFor(OWNER) === threadIdFor("b0000000-0000-0000-0000-000000000000"), false);
});

Deno.test("a passive payload has no sound", () => {
  const json = JSON.parse(JSON.stringify(buildApnsPayload({
    message: "m",
    route: "/r",
    threadId: "t",
    interruptionLevel: "passive",
  })));
  assertEquals(json.aps["interruption-level"], "passive");
  assertEquals("sound" in json.aps, false);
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
