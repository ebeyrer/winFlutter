import { assertEquals } from "jsr:@std/assert@1";
import {
  activeFocusEnds,
  categoryFor,
  holdDecision,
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
    "exit_request",
    "exit_response",
    "friend_accepted",
    "friend_request",
    "photo_added",
    "quit_alert",
    "reaction",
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
    crew_started: null,
    quit_alert: "QUIT_ALERT",
    photo_added: "QUIT_ALERT",
    reaction: null,
    exit_request: "EXIT_REQUEST",
    exit_response: null,
    stake_owed: null,
  };
  for (const t of PUSH_TYPES) assertEquals(categoryFor(t), expected[t], t);
});

Deno.test("only exit_request is time-sensitive", () => {
  for (const t of PUSH_TYPES) {
    assertEquals(interruptionLevelFor(t), t === "exit_request" ? "time-sensitive" : "active", t);
  }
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
    { key: "social_push:pair:o:r", windowSeconds: 3600, max: 6 },
  ]);
  assertEquals(rateRules({ type: "reaction", actorId: "x", recipientId: "o", alertId: "al" }), [
    { key: "social_push:reaction:al", windowSeconds: 600, max: 1 },
    { key: "social_push:pair:x:o", windowSeconds: 3600, max: 6 },
  ]);
});

Deno.test("minutes helpers", () => {
  assertEquals(minutesBetween("2026-12-13T10:00:00Z", "2026-12-13T10:50:00Z"), 50);
  assertEquals(minutesBetween("2026-12-13T10:00:00Z", "2026-12-13T10:49:40Z"), 50);
  assertEquals(minutesBetween("2026-12-13T10:00:00Z", "2026-12-13T09:00:00Z"), 0);
  assertEquals(minutesBetween("x", "2026-12-13T09:00:00Z"), 0);
  const now = new Date("2026-12-13T10:00:00Z");
  assertEquals(minutesLeft(now, "2026-12-13T10:12:01Z"), 13);
  assertEquals(minutesLeft(now, "2026-12-13T09:00:00Z"), 0);
});
