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
