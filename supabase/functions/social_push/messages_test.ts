import { assertEquals } from "jsr:@std/assert@1";
import { buildMessage, REACTION_LABELS, type ReactionKey } from "./messages.ts";

Deno.test("early exit with task", () => {
  assertEquals(
    buildMessage({
      type: "quit_alert",
      actorName: "Evan",
      kind: "early_exit",
      minutes: 18,
      taskTitle: "Write Q1 plan",
    }),
    "Evan quit focus 18 min early. Task: Write Q1 plan.",
  );
});

Deno.test("early exit without task", () => {
  assertEquals(
    buildMessage({ type: "quit_alert", actorName: "Evan", kind: "early_exit", minutes: 3 }),
    "Evan quit focus 3 min early.",
  );
});

Deno.test("never checked in without task", () => {
  assertEquals(
    buildMessage({ type: "quit_alert", actorName: "@evan", kind: "went_dark", minutes: 25 }),
    "@evan never checked in from focus.",
  );
});

Deno.test("never checked in with task", () => {
  assertEquals(
    buildMessage({
      type: "quit_alert",
      actorName: "@evan",
      kind: "went_dark",
      minutes: 25,
      taskTitle: "Deep work",
    }),
    "@evan never checked in from focus. Task: Deep work.",
  );
});

Deno.test("empty or null task adds no suffix", () => {
  for (const taskTitle of ["", null, undefined]) {
    assertEquals(
      buildMessage({ type: "quit_alert", actorName: "Evan", kind: "early_exit", minutes: 5, taskTitle }),
      "Evan quit focus 5 min early.",
    );
  }
});

Deno.test("reaction", () => {
  assertEquals(
    buildMessage({ type: "reaction", actorName: "Sam", reactionKey: "clown" }),
    "Sam reacted to your quit: Clown",
  );
});

Deno.test("every reaction key has its label", () => {
  const expected: Record<ReactionKey, string> = {
    clown: "Clown",
    sad_trophy: "Sad trophy",
    weak: "Weak",
    facepalm: "Facepalm",
    snail: "Snail",
    yawn: "Yawn",
    skull: "Skull",
    try_again: "Try again",
  };
  assertEquals(REACTION_LABELS, expected);
  for (const [key, label] of Object.entries(expected)) {
    assertEquals(
      buildMessage({ type: "reaction", actorName: "Sam", reactionKey: key as ReactionKey }),
      `Sam reacted to your quit: ${label}`,
    );
  }
});

Deno.test("friend request", () => {
  assertEquals(
    buildMessage({ type: "friend_request", actorName: "Sam" }),
    "Sam wants to be your accountability friend.",
  );
});

Deno.test("early exit with a clown photo", () => {
  assertEquals(
    buildMessage({
      type: "quit_alert",
      actorName: "Evan",
      kind: "early_exit",
      minutes: 12,
      taskTitle: "Write Q1 plan",
      hasPhoto: true,
    }),
    "Evan quit focus 12 min early. Task: Write Q1 plan. See the clown photo.",
  );
  assertEquals(
    buildMessage({ type: "quit_alert", actorName: "Evan", kind: "early_exit", minutes: 3, hasPhoto: true }),
    "Evan quit focus 3 min early. See the clown photo.",
  );
});

Deno.test("early exit with hasPhoto false adds no photo text", () => {
  assertEquals(
    buildMessage({ type: "quit_alert", actorName: "Evan", kind: "early_exit", minutes: 3, hasPhoto: false }),
    "Evan quit focus 3 min early.",
  );
});

Deno.test("lost day with more than one Must-Win", () => {
  assertEquals(
    buildMessage({
      type: "quit_alert",
      actorName: "Sam",
      kind: "lost_day",
      mustWinsDone: 1,
      mustWinsTotal: 3,
    }),
    "Sam lost the day: 1 of 3 Must-Wins done.",
  );
});

Deno.test("lost day with one Must-Win uses the singular", () => {
  assertEquals(
    buildMessage({
      type: "quit_alert",
      actorName: "Sam",
      kind: "lost_day",
      mustWinsDone: 0,
      mustWinsTotal: 1,
    }),
    "Sam lost the day: 0 of 1 Must-Win done.",
  );
});

Deno.test("reaction to a lost day", () => {
  assertEquals(
    buildMessage({ type: "reaction", actorName: "Sam", reactionKey: "skull", alertKind: "lost_day" }),
    "Sam reacted to your lost day: Skull",
  );
});

Deno.test("reaction to a quit alert of each focus kind", () => {
  for (const alertKind of ["early_exit", "went_dark", undefined] as const) {
    assertEquals(
      buildMessage({ type: "reaction", actorName: "Sam", reactionKey: "clown", alertKind }),
      "Sam reacted to your quit: Clown",
    );
  }
});
