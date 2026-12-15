import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import {
  buildMessage,
  formatUsd,
  joinNames,
  ordinal,
  REACTION_LABELS,
  type ReactionKey,
} from "./messages.ts";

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
      buildMessage({
        type: "quit_alert",
        actorName: "Evan",
        kind: "early_exit",
        minutes: 5,
        taskTitle,
      }),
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
    buildMessage({
      type: "quit_alert",
      actorName: "Evan",
      kind: "early_exit",
      minutes: 3,
      hasPhoto: true,
    }),
    "Evan quit focus 3 min early. See the clown photo.",
  );
});

Deno.test("early exit with hasPhoto false adds no photo text", () => {
  assertEquals(
    buildMessage({
      type: "quit_alert",
      actorName: "Evan",
      kind: "early_exit",
      minutes: 3,
      hasPhoto: false,
    }),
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
    buildMessage({
      type: "reaction",
      actorName: "Sam",
      reactionKey: "skull",
      alertKind: "lost_day",
    }),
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

Deno.test("R14: early exit copy at each escalation level", () => {
  const base = {
    type: "quit_alert" as const,
    actorName: "Evan",
    kind: "early_exit" as const,
    minutes: 18,
  };
  assertEquals(buildMessage({ ...base, escalationLevel: 1 }), "Evan quit focus 18 min early.");
  assertEquals(
    buildMessage({ ...base, escalationLevel: 2, taskTitle: "Plan" }),
    "Evan quit focus 18 min early. 2nd quit this week. Task: Plan.",
  );
  assertEquals(
    buildMessage({ ...base, escalationLevel: 3, hasPhoto: true }),
    "Evan quit focus 18 min early. 3rd quit this week. See the clown photo.",
  );
  // Without a count, the level (max 3) is used.
  assertEquals(
    buildMessage({ ...base, escalationLevel: 7 }),
    "Evan quit focus 18 min early. 3rd quit this week.",
  );
  // The real count past the 3rd quit (the level stays 3).
  assertEquals(
    buildMessage({ ...base, escalationLevel: 3, quitCount: 4 }),
    "Evan quit focus 18 min early. 4th quit this week.",
  );
  assertEquals(
    buildMessage({ ...base, escalationLevel: 3, quitCount: 6 }),
    "Evan quit focus 18 min early. 6th quit this week.",
  );
  assertEquals(
    buildMessage({ ...base, escalationLevel: 1, quitCount: 1 }),
    "Evan quit focus 18 min early.",
  );
});

Deno.test("ordinal and joinNames", () => {
  assertEquals([1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 101].map(ordinal), [
    "1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "23rd", "101st",
  ]);
  assertEquals(joinNames(["Sam"]), "Sam");
  assertEquals(joinNames(["Sam", "Marcus"]), "Sam and Marcus");
  assertEquals(joinNames(["Sam", "Marcus", "Kim"]), "Sam, Marcus and Kim");
  assertEquals(joinNames(["Sam", "Marcus", "Kim", "Lee"]), "Sam, Marcus and 2 others");
});

Deno.test("collapsed reactions name every reactor", () => {
  assertEquals(
    buildMessage({
      type: "reaction",
      actorName: "Marcus",
      reactionKey: "try_again",
      alertKind: "early_exit",
      reactors: [
        { name: "Ex", reactionKey: "clown" },
        { name: "Marcus", reactionKey: "try_again" },
      ],
    }),
    "Ex and Marcus reacted to your quit: Clown, Try again",
  );
  // Same reaction twice: one label.
  assertEquals(
    buildMessage({
      type: "reaction",
      actorName: "Kim",
      reactionKey: "skull",
      alertKind: "lost_day",
      reactors: [
        { name: "Sam", reactionKey: "skull" },
        { name: "Kim", reactionKey: "skull" },
      ],
    }),
    "Sam and Kim reacted to your lost day: Skull",
  );
  // One reactor: the single copy.
  assertEquals(
    buildMessage({
      type: "reaction",
      actorName: "Sam",
      reactionKey: "clown",
      reactors: [{ name: "Sam", reactionKey: "clown" }],
    }),
    "Sam reacted to your quit: Clown",
  );
});

Deno.test("R5: friend_accepted and crew_started", () => {
  assertEquals(
    buildMessage({ type: "friend_accepted", actorName: "Alex" }),
    "Alex accepted. You are crew now.",
  );
  assertEquals(
    buildMessage({ type: "crew_started", actorName: "Sam", minutes: 50 }),
    "Sam wants you on a 50-min session.",
  );
});

Deno.test("R22: the referee invite names the stake; stake_off names the referee", () => {
  assertEquals(
    buildMessage({
      type: "crew_started",
      actorName: "Sam",
      minutes: 50,
      stake: { amountCents: 1000, charity: "Red Cross" },
    }),
    "Sam wants you on a 50-min session, and as referee for $10 to Red Cross.",
  );
  assertEquals(
    buildMessage({ type: "stake_off", actorName: "Bo", status: "declined" }),
    "No stake this time: Bo said no.",
  );
  assertEquals(
    buildMessage({ type: "stake_off", actorName: "Bo", status: "expired" }),
    "No stake this time: Bo did not answer.",
  );
});

Deno.test("R7: photo_added", () => {
  assertEquals(
    buildMessage({ type: "photo_added", actorName: "Sam" }),
    "Sam added a clown photo to the quit. See it.",
  );
});

Deno.test("R8, R17: exit requests and answers", () => {
  assertEquals(
    buildMessage({ type: "exit_request", actorName: "Sam", kind: "talk_down", minutesLeft: 12 }),
    "Sam wants to quit focus with 12 min left. Stay or let go?",
  );
  // The emergency reason never goes on the lock screen.
  const emergency = buildMessage({
    type: "exit_request",
    actorName: "Sam",
    kind: "emergency",
    minutesLeft: 12,
  });
  assertEquals(emergency, "Sam asks to leave focus for an emergency. Let them go?");
  assertEquals(
    buildMessage({ type: "exit_closed", actorName: "Sam", status: "expired" }),
    "Sam's exit request expired. Nothing to answer.",
  );
  assertEquals(
    buildMessage({ type: "exit_closed", actorName: "Sam", status: "withdrawn" }),
    "Sam withdrew the exit request. Nothing to answer.",
  );
  assertEquals(
    buildMessage({ type: "exit_closed", actorName: "Sam", status: "approved" }),
    "Sam's exit request is settled. Nothing to answer.",
  );
  assertEquals(
    buildMessage({ type: "exit_response", actorName: "Alex", kind: "talk_down", response: "stay" }),
    "Alex says: stay. You can finish this.",
  );
  assertEquals(
    buildMessage({
      type: "exit_response",
      actorName: "Alex",
      kind: "talk_down",
      response: "release",
    }),
    "Alex says: let go.",
  );
  assertEquals(
    buildMessage({
      type: "exit_response",
      actorName: "Alex",
      kind: "emergency",
      response: "release",
    }),
    "Alex excused you. Go take care of it.",
  );
});

Deno.test("R11: stake_owed", () => {
  assertEquals(
    buildMessage({ type: "stake_owed", actorName: "Sam", amountCents: 1000, charity: "Red Cross" }),
    "Sam quit early and owes $10 to Red Cross. You are the referee.",
  );
  assertEquals(formatUsd(1050), "$10.50");
  assertEquals(formatUsd(105), "$1.05");
  assertEquals(formatUsd(10000), "$100");
});

Deno.test("an interrupted alert has no push copy", () => {
  assertThrows(() =>
    buildMessage({ type: "quit_alert", actorName: "Sam", kind: "interrupted", minutes: 3 })
  );
});
