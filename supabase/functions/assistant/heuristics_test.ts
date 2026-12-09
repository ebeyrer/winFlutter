import { assertEquals } from "jsr:@std/assert@1";

import { heuristicTranslate, leadingDateWord } from "../_shared/heuristics.ts";

Deno.test("leading date word shifts the date and parses the action", () => {
  const out = heuristicTranslate("tomorrow add task renew passport", "2026-01-05");
  assertEquals(out.commands[0], { kind: "date.shift", days: 1 });
  assertEquals(out.commands[1], { kind: "task.create", title: "renew passport" });
  assertEquals(out.commands.length, 2);
});

Deno.test("date word inside a title does not shift the date", () => {
  const out = heuristicTranslate("add task prep for tomorrow's call", "2026-01-05");
  assertEquals(out.commands, [{ kind: "task.create", title: "prep for tomorrow's call" }]);
});

Deno.test("date word alone shifts the date", () => {
  assertEquals(heuristicTranslate("Yesterday", "2026-01-05").commands, [{ kind: "date.shift", days: -1 }]);
  assertEquals(heuristicTranslate("go to tomorrow", "2026-01-05").commands, [{ kind: "date.shift", days: 1 }]);
});

Deno.test("leadingDateWord ignores possessive and later words", () => {
  assertEquals(leadingDateWord("tomorrow's plan"), null);
  assertEquals(leadingDateWord("note: call today"), null);
  assertEquals(leadingDateWord("go to tomorrow add task x"), null);
  assertEquals(leadingDateWord("today: note hi")?.days, 0);
});
