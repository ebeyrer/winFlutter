import { assertEquals } from "jsr:@std/assert@1";
import {
  acceptedFriendIds,
  currentDevices,
  escalationRecipients,
  withoutBlocked,
} from "./recipients.ts";

const OWNER = "owner";

Deno.test("withoutBlocked keeps members with no block", () => {
  assertEquals(withoutBlocked(["b", "c"], OWNER, []), ["b", "c"]);
});

Deno.test("withoutBlocked drops a member that the owner blocks", () => {
  assertEquals(
    withoutBlocked(["b", "c"], OWNER, [{ blocker_id: OWNER, blocked_id: "b" }]),
    ["c"],
  );
});

Deno.test("withoutBlocked drops a member that blocks the owner", () => {
  assertEquals(
    withoutBlocked(["b", "c"], OWNER, [{ blocker_id: "c", blocked_id: OWNER }]),
    ["b"],
  );
});

Deno.test("withoutBlocked ignores blocks between other users", () => {
  assertEquals(
    withoutBlocked(["b", "c"], OWNER, [{ blocker_id: "b", blocked_id: "c" }]),
    ["b", "c"],
  );
});

Deno.test("withoutBlocked for a reaction: a block stops the push to the owner", () => {
  // For a reaction, the recipient is the alert owner and the other side is the reactor.
  assertEquals(
    withoutBlocked([OWNER], "reactor", [{ blocker_id: OWNER, blocked_id: "reactor" }]),
    [],
  );
});

Deno.test("currentDevices keeps a token that only the recipient has", () => {
  const mine = { id: "d1", user_id: "b", push_token: "t1", last_seen_at: "2026-12-01T00:00:00Z" };
  assertEquals(currentDevices([mine], [mine]), [mine]);
});

Deno.test("currentDevices drops a token with a newer row of a different user", () => {
  const old = { id: "d1", user_id: "a", push_token: "t1", last_seen_at: "2026-12-01T00:00:00Z" };
  const newer = { id: "d2", user_id: "b", push_token: "t1", last_seen_at: "2026-12-02T00:00:00Z" };
  assertEquals(currentDevices([old], [old, newer]), []);
});

Deno.test("currentDevices keeps a token when the other user's row is older", () => {
  const mine = { id: "d2", user_id: "b", push_token: "t1", last_seen_at: "2026-12-02T00:00:00Z" };
  const old = { id: "d1", user_id: "a", push_token: "t1", last_seen_at: "2026-12-01T00:00:00Z" };
  assertEquals(currentDevices([mine], [old, mine]), [mine]);
});

Deno.test("currentDevices uses updated_at when last_seen_at is null", () => {
  const old = {
    id: "d1",
    user_id: "a",
    push_token: "t1",
    last_seen_at: null,
    updated_at: "2026-12-01T00:00:00Z",
  };
  const newer = {
    id: "d2",
    user_id: "b",
    push_token: "t1",
    last_seen_at: null,
    updated_at: "2026-12-03T00:00:00Z",
  };
  assertEquals(currentDevices([old], [old, newer]), []);
});

Deno.test("currentDevices sends one push for each token", () => {
  const d1 = { id: "d1", user_id: "b", push_token: "t1", last_seen_at: "2026-12-01T00:00:00Z" };
  const d2 = { id: "d2", user_id: "b", push_token: "t1", last_seen_at: "2026-12-01T00:00:00Z" };
  assertEquals(currentDevices([d1, d2], [d1, d2]).length, 1);
});

Deno.test("acceptedFriendIds returns the other side of each accepted friendship", () => {
  assertEquals(
    acceptedFriendIds(OWNER, [
      { requester_id: OWNER, addressee_id: "b", status: "accepted" },
      { requester_id: "c", addressee_id: OWNER, status: "accepted" },
    ]),
    ["b", "c"],
  );
});

Deno.test("acceptedFriendIds ignores pending and declined rows", () => {
  assertEquals(
    acceptedFriendIds(OWNER, [
      { requester_id: OWNER, addressee_id: "b", status: "pending" },
      { requester_id: "c", addressee_id: OWNER, status: "declined" },
      { requester_id: OWNER, addressee_id: "d", status: "accepted" },
    ]),
    ["d"],
  );
});

Deno.test("acceptedFriendIds ignores rows of other users and removes duplicates", () => {
  assertEquals(
    acceptedFriendIds(OWNER, [
      { requester_id: "x", addressee_id: "y", status: "accepted" },
      { requester_id: OWNER, addressee_id: "b", status: "accepted" },
      { requester_id: "b", addressee_id: OWNER, status: "accepted" },
    ]),
    ["b"],
  );
});

Deno.test("lost day recipients: friends minus a block in either direction", () => {
  const friends = acceptedFriendIds(OWNER, [
    { requester_id: OWNER, addressee_id: "b", status: "accepted" },
    { requester_id: "c", addressee_id: OWNER, status: "accepted" },
    { requester_id: OWNER, addressee_id: "d", status: "accepted" },
  ]);
  assertEquals(
    withoutBlocked(friends, OWNER, [
      { blocker_id: "c", blocked_id: OWNER },
      { blocker_id: OWNER, blocked_id: "d" },
    ]),
    ["b"],
  );
});

Deno.test("R14: levels 1 and 2 go to the crew only", () => {
  assertEquals(escalationRecipients(1, OWNER, ["b", "c"], ["d"]), ["b", "c"]);
  assertEquals(escalationRecipients(2, OWNER, ["b", "c"], ["d"]), ["b", "c"]);
});

Deno.test("R14: level 3 adds all accepted friends, no duplicates, no owner", () => {
  assertEquals(escalationRecipients(3, OWNER, ["b", "c"], ["c", "d", OWNER]), ["b", "c", "d"]);
});
