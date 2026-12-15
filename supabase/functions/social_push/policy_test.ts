import { assertEquals } from "jsr:@std/assert@1";
import {
  activeFocusEnds,
  apnsHeaderOptions,
  categoryFor,
  deliveryDecision,
  exitCollapseId,
  holdDecision,
  inQuietHours,
  quietHoursEnd,
  rateReleaseAt,
  reactionCollapseId,
  interruptionLevelFor,
  isRequestType,
  minutesBetween,
  minutesLeft,
  PUSH_TYPES,
  type PushType,
  rateRules,
  releaseAfter,
} from "./policy.ts";

Deno.test("each spec type is a request type, plus outbox", () => {
  assertEquals([...PUSH_TYPES].sort(), [
    "crew_started",
    "exit_closed",
    "exit_request",
    "exit_response",
    "friend_accepted",
    "friend_request",
    "photo_added",
    "quit_alert",
    "reaction",
    "stake_off",
    "stake_owed",
  ]);
  assertEquals(isRequestType("outbox"), true);
  assertEquals(isRequestType("quit_alert"), true);
  assertEquals(isRequestType("nope"), false);
  assertEquals(isRequestType(undefined), false);
});

Deno.test("categories follow the spec table", () => {
  const expected: Record<PushType, string | null> = {
    friend_request: "FRIEND_REQUEST",
    friend_accepted: null,
    crew_started: "CREW_INVITE",
    quit_alert: "QUIT_ALERT",
    photo_added: "QUIT_ALERT",
    reaction: null,
    exit_request: "EXIT_REQUEST",
    exit_response: null,
    exit_closed: null,
    stake_owed: null,
    stake_off: null,
  };
  for (const t of PUSH_TYPES) assertEquals(categoryFor(t), expected[t], t);
});

Deno.test("only an emergency exit_request is time-sensitive", () => {
  for (const t of PUSH_TYPES) {
    const expected = t === "exit_closed" ? "passive" : "active";
    assertEquals(interruptionLevelFor(t), expected, t);
    assertEquals(interruptionLevelFor(t, "talk_down"), expected, t);
  }
  assertEquals(interruptionLevelFor("exit_request", "emergency"), "time-sensitive");
  assertEquals(interruptionLevelFor("exit_request", "talk_down"), "active");
  assertEquals(interruptionLevelFor("quit_alert", "emergency"), "active");
});

Deno.test("exit pushes: apns-expiration and one collapse id per request", () => {
  const now = new Date("2026-12-13T10:00:00Z");
  assertEquals(
    apnsHeaderOptions({
      type: "exit_request",
      requestId: "r1",
      expiresAt: "2026-12-13T10:03:00Z",
      now,
    }),
    { collapseId: "exit.r1", expiration: Date.parse("2026-12-13T10:03:00Z") / 1000 },
  );
  assertEquals(
    apnsHeaderOptions({ type: "exit_closed", requestId: "r1", now }),
    { collapseId: exitCollapseId("r1"), expiration: now.getTime() / 1000 + 86400 },
  );
  assertEquals(apnsHeaderOptions({ type: "quit_alert", requestId: null, now }), {});
  assertEquals(apnsHeaderOptions({ type: "exit_response", requestId: "r1", now }), {});
});

Deno.test("R12: no focus sends; focus holds; time-critical types drop", () => {
  const end = new Date("2026-12-13T10:00:00Z");
  for (const t of PUSH_TYPES) assertEquals(holdDecision(t, null), "send", t);
  assertEquals(holdDecision("quit_alert", end), "hold");
  assertEquals(holdDecision("photo_added", end), "hold");
  assertEquals(holdDecision("reaction", end), "hold");
  assertEquals(holdDecision("friend_request", end), "hold");
  assertEquals(holdDecision("friend_accepted", end), "hold");
  assertEquals(holdDecision("stake_owed", end), "hold");
  assertEquals(holdDecision("crew_started", end), "drop");
  assertEquals(holdDecision("exit_request", end), "drop");
  assertEquals(holdDecision("exit_closed", end), "drop");
  // The owner waits for the answer inside the session.
  assertEquals(holdDecision("exit_response", end), "send");
});

Deno.test("R12: release 60 s after the planned end", () => {
  assertEquals(
    releaseAfter(new Date("2026-12-13T10:00:00Z")).toISOString(),
    "2026-12-13T10:01:00.000Z",
  );
});

Deno.test("activeFocusEnds keeps the latest future end of each user", () => {
  const now = new Date("2026-12-13T10:00:00Z");
  const ends = activeFocusEnds([
    { user_id: "a", planned_end_at: "2026-12-13T10:30:00Z" },
    { user_id: "a", planned_end_at: "2026-12-13T10:45:00Z" },
    { user_id: "b", planned_end_at: "2026-12-13T09:59:00Z" },
    { user_id: "c", planned_end_at: null },
    { user_id: "d", planned_end_at: "not a date" },
    { user_id: "e", planned_end_at: "2026-12-13T10:00:00Z" },
  ], now);
  assertEquals([...ends.keys()], ["a"]);
  assertEquals(ends.get("a")?.toISOString(), "2026-12-13T10:45:00.000Z");
});

Deno.test("R14: one pair rule; reactions add the per-alert rule first", () => {
  assertEquals(rateRules({ type: "quit_alert", actorId: "o", recipientId: "r", alertId: "al" }), [
    { key: "social_push:pair:o:r", windowSeconds: 3600, max: 6, onLimit: "hold" },
  ]);
  // Over the per-alert limit a reaction still goes, silently (collapsed).
  assertEquals(rateRules({ type: "reaction", actorId: "x", recipientId: "o", alertId: "al" }), [
    { key: "social_push:reaction:al", windowSeconds: 600, max: 1, onLimit: "passive" },
    { key: "social_push:pair:x:o", windowSeconds: 3600, max: 6, onLimit: "hold" },
  ]);
});

Deno.test("R14: over the cap a push is held, only time-critical types drop", () => {
  for (const t of PUSH_TYPES) {
    const rules = rateRules({ type: t, actorId: "o", recipientId: "r", alertId: "al" });
    const pair = rules.find((r) => r.key.startsWith("social_push:pair:"));
    if (t === "exit_closed") {
      assertEquals(pair, undefined);
      continue;
    }
    const expected = t === "crew_started" || t === "exit_request" || t === "exit_response"
      ? "drop"
      : "hold";
    assertEquals(pair?.onLimit, expected, t);
  }
  const now = new Date("2026-12-14T10:20:00Z");
  assertEquals(rateReleaseAt(now, 2400).toISOString(), "2026-12-14T11:00:05.000Z");
  // No retry time: wait one full window.
  assertEquals(rateReleaseAt(now, null).toISOString(), "2026-12-14T11:20:05.000Z");
});

Deno.test("reactions to one alert share a collapse id", () => {
  const now = new Date("2026-12-13T10:00:00Z");
  assertEquals(
    apnsHeaderOptions({ type: "reaction", alertId: "al", now }),
    { collapseId: reactionCollapseId("al") },
  );
  assertEquals(reactionCollapseId("al"), "reactions.al");
});

Deno.test("R14: exit_closed has no rate rule", () => {
  assertEquals(rateRules({ type: "exit_closed", actorId: "o", recipientId: "r" }), []);
});

Deno.test("quiet hours: 22:00 to 08:00 in the recipient's zone", () => {
  const ny = "America/New_York";
  // 03:30 UTC = 22:30 in New York (EST, UTC-5).
  assertEquals(inQuietHours(new Date("2026-12-14T03:30:00Z"), ny), true);
  // 12:59 UTC = 07:59 in New York.
  assertEquals(inQuietHours(new Date("2026-12-14T12:59:00Z"), ny), true);
  // 13:00 UTC = 08:00 in New York.
  assertEquals(inQuietHours(new Date("2026-12-14T13:00:00Z"), ny), false);
  // 02:59 UTC = 21:59 in New York.
  assertEquals(inQuietHours(new Date("2026-12-14T02:59:00Z"), ny), false);
  // Unknown or bad zone: no quiet hours.
  assertEquals(inQuietHours(new Date("2026-12-14T03:30:00Z"), null), false);
  assertEquals(inQuietHours(new Date("2026-12-14T03:30:00Z"), "Not/AZone"), false);
});

Deno.test("quiet hours end at the next 08:00 local, across a DST change", () => {
  assertEquals(
    quietHoursEnd(new Date("2026-12-14T03:30:20Z"), "America/New_York").toISOString(),
    "2026-12-14T13:00:00.000Z",
  );
  assertEquals(
    quietHoursEnd(new Date("2026-12-14T23:10:00Z"), "Europe/Berlin").toISOString(),
    "2026-12-15T07:00:00.000Z",
  );
  // US DST starts on 2026-03-08 at 02:00. 23:00 EST on 03-07 = 04:00 UTC.
  // 08:00 EDT on 03-08 = 12:00 UTC.
  assertEquals(
    quietHoursEnd(new Date("2026-03-08T04:00:00Z"), "America/New_York").toISOString(),
    "2026-03-08T12:00:00.000Z",
  );
});

Deno.test("deliveryDecision: quiet hours defer friend pushes, drop crew_started, never hold exits", () => {
  const ny = "America/New_York";
  const night = new Date("2026-12-14T03:30:00Z"); // 22:30 local
  const morning = new Date("2026-12-14T13:00:00.000Z");
  for (const t of ["friend_request", "friend_accepted", "quit_alert", "photo_added", "reaction", "stake_owed"] as const) {
    assertEquals(
      deliveryDecision({ type: t, focusEndsAt: null, timeZone: ny, now: night }),
      { kind: "hold", releaseAt: morning },
      t,
    );
  }
  assertEquals(
    deliveryDecision({ type: "crew_started", focusEndsAt: null, timeZone: ny, now: night }),
    { kind: "drop" },
  );
  for (const t of ["exit_request", "exit_response", "exit_closed"] as const) {
    assertEquals(
      deliveryDecision({ type: t, focusEndsAt: null, timeZone: ny, now: night }),
      { kind: "send" },
      t,
    );
  }
  // Daytime: send. No zone: send.
  const day = new Date("2026-12-14T17:00:00Z");
  assertEquals(deliveryDecision({ type: "quit_alert", focusEndsAt: null, timeZone: ny, now: day }), {
    kind: "send",
  });
  assertEquals(deliveryDecision({ type: "quit_alert", focusEndsAt: null, timeZone: null, now: night }), {
    kind: "send",
  });
});

Deno.test("deliveryDecision: a focus hold that ends in quiet hours waits for 08:00", () => {
  const ny = "America/New_York";
  const now = new Date("2026-12-14T02:30:00Z"); // 21:30 local
  const focusEnd = new Date("2026-12-14T03:15:00Z"); // 22:15 local
  assertEquals(
    deliveryDecision({ type: "reaction", focusEndsAt: focusEnd, timeZone: ny, now }),
    { kind: "hold", releaseAt: new Date("2026-12-14T13:00:00.000Z") },
  );
  const dayEnd = new Date("2026-12-14T16:00:00Z");
  assertEquals(
    deliveryDecision({
      type: "reaction",
      focusEndsAt: dayEnd,
      timeZone: ny,
      now: new Date("2026-12-14T15:00:00Z"),
    }),
    { kind: "hold", releaseAt: releaseAfter(dayEnd) },
  );
  assertEquals(
    deliveryDecision({ type: "crew_started", focusEndsAt: focusEnd, timeZone: ny, now }),
    { kind: "drop" },
  );
});

Deno.test("minutes helpers", () => {
  assertEquals(minutesBetween("2026-12-13T10:00:00Z", "2026-12-13T10:50:00Z"), 50);
  assertEquals(minutesBetween("2026-12-13T10:00:00Z", "2026-12-13T10:49:40Z"), 50);
  assertEquals(minutesBetween("2026-12-13T10:00:00Z", "2026-12-13T09:00:00Z"), 0);
  assertEquals(minutesBetween("x", "2026-12-13T09:00:00Z"), 0);
  // Rounded down, so the push matches the exit screen that the tap opens.
  const now = new Date("2026-12-13T10:00:00Z");
  assertEquals(minutesLeft(now, "2026-12-13T10:12:01Z"), 12);
  assertEquals(minutesLeft(now, "2026-12-13T10:23:59Z"), 23);
  assertEquals(minutesLeft(now, "2026-12-13T10:00:30Z"), 1);
  assertEquals(minutesLeft(now, "2026-12-13T09:00:00Z"), 0);
});
