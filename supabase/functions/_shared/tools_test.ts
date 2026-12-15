import { assert, assertEquals, assertFalse } from "jsr:@std/assert@1";

import { heuristicTranslate } from "./heuristics.ts";
import {
  filterToRegistry,
  getTool,
  ORIGINAL_COMMAND_KINDS,
  PLAN_PROPOSAL_SCHEMA,
  registryAsJson,
  TOOL_REGISTRY,
  validateAgainstSchema,
  validatePlanProposal,
  validateToolCommand,
} from "./tools.ts";
import { validateAssistantResponse, validateCommand } from "./validation.ts";

// --- Registry shape ---------------------------------------------------------

Deno.test("registry has the 9 original kinds plus the 5 coach tools, no duplicates", () => {
  const names = TOOL_REGISTRY.map((t) => t.name);
  assertEquals(new Set(names).size, names.length);
  assertEquals(names, [
    ...ORIGINAL_COMMAND_KINDS,
    "task.setEstimate",
    "task.moveToDate",
    "task.setType",
    "focus.schedule",
    "crew.suggestSession",
  ]);
});

Deno.test("risk tiers follow the contract", () => {
  const risk = Object.fromEntries(TOOL_REGISTRY.map((t) => [t.name, t.risk]));
  assertEquals(risk["task.delete"], "destructive");
  assertEquals(risk["crew.suggestSession"], "social");
  assertEquals(risk["date.shift"], "read");
  assertEquals(risk["date.set"], "read");
  for (const name of [
    "habit.create",
    "task.create",
    "task.setCompleted",
    "habit.setCompleted",
    "reflection.append",
    "reflection.set",
    "task.setEstimate",
    "task.moveToDate",
    "task.setType",
    "focus.schedule",
  ]) {
    assertEquals(risk[name], "write", name);
  }
  assertEquals(TOOL_REGISTRY.filter((t) => t.risk === "destructive").length, 1);
  assertEquals(TOOL_REGISTRY.filter((t) => t.risk === "social").length, 1);
});

Deno.test("every tool has a description and a closed object input schema", () => {
  for (const t of TOOL_REGISTRY) {
    assert(t.description.length > 0, t.name);
    assertEquals(t.inputSchema.type, "object", t.name);
    assertEquals(t.inputSchema.additionalProperties, false, t.name);
    for (const r of t.inputSchema.required ?? []) {
      assert(t.inputSchema.properties?.[r], `${t.name}.${r} required but not declared`);
    }
    assertFalse("kind" in (t.inputSchema.properties ?? {}), t.name);
  }
});

Deno.test("tools.json is in sync with tools.ts (run supabase/scripts/gen_tools_json.ts)", async () => {
  const onDisk = await Deno.readTextFile(new URL("./tools.json", import.meta.url));
  assertEquals(onDisk, registryAsJson());
  const parsed = JSON.parse(onDisk);
  assertEquals(parsed.version, 1);
  assertEquals(parsed.tools.length, 14);
  assert(parsed.planProposalSchema.properties.mustWins);
});

// --- Command validation -----------------------------------------------------

Deno.test("valid commands for every original kind pass the registry", () => {
  const samples = [
    { kind: "date.shift", days: -2 },
    { kind: "date.set", ymd: "2026-12-15" },
    { kind: "habit.create", name: "Read" },
    { kind: "task.create", title: "Ship M1" },
    { kind: "task.create", title: "Ship M1", taskType: "must-win" },
    { kind: "task.setCompleted", title: "Ship M1", completed: true },
    { kind: "task.delete", title: "Ship M1" },
    { kind: "habit.setCompleted", name: "Read", completed: false },
    { kind: "reflection.append", text: "Good day." },
    { kind: "reflection.set", text: "" },
  ];
  for (const s of samples) {
    const r = validateToolCommand(s);
    assert(r.ok, `${s.kind}: ${!r.ok ? r.error : ""}`);
  }
});

Deno.test("valid commands for the new coach tools pass", () => {
  const samples = [
    { kind: "task.setEstimate", title: "Ship M1", estimateMinutes: 45 },
    { kind: "task.setEstimate", title: "Ship M1", taskId: "t1", estimateMinutes: 45 },
    { kind: "task.moveToDate", title: "Ship M1", ymd: "2026-12-16" },
    { kind: "task.setType", title: "Ship M1", taskType: "nice-to-do" },
    { kind: "focus.schedule", startsAt: "2026-12-15T09:00:00Z", minutes: 50 },
    { kind: "focus.schedule", startsAt: "2026-12-15T09:00:00.000-05:00", minutes: 25, taskId: "t1", title: "x" },
    { kind: "crew.suggestSession", startsAt: "2026-12-15T09:00:00Z", minutes: 60 },
    { kind: "crew.suggestSession", startsAt: "2026-12-15T09:00Z", minutes: 60, note: "Join me?" },
  ];
  for (const s of samples) {
    const r = validateToolCommand(s);
    assert(r.ok, `${s.kind}: ${!r.ok ? r.error : ""}`);
  }
});

Deno.test("invalid commands are rejected", () => {
  const bad: unknown[] = [
    null,
    [],
    "task.create",
    { title: "no kind" },
    { kind: "task.nuke", title: "x" },
    { kind: "date.shift", days: 1.5 },
    { kind: "date.shift", days: 400 },
    { kind: "date.set", ymd: "12/15/2026" },
    { kind: "task.create", title: "" },
    { kind: "task.create", title: "x".repeat(141) },
    { kind: "task.create", title: "x", taskType: "urgent" },
    { kind: "task.create", title: "x", extra: true },
    { kind: "task.setCompleted", title: "x" },
    { kind: "task.setCompleted", title: "x", completed: "yes" },
    { kind: "reflection.append", text: "" },
    { kind: "task.setEstimate", title: "x", estimateMinutes: 0 },
    { kind: "task.setEstimate", title: "x", estimateMinutes: 1441 },
    { kind: "task.moveToDate", title: "x" },
    { kind: "task.setType", title: "x", taskType: "habit" },
    { kind: "focus.schedule", startsAt: "tomorrow 9am", minutes: 30 },
    { kind: "focus.schedule", startsAt: "2026-13-45T99:00:00Z", minutes: 30 },
    { kind: "focus.schedule", startsAt: "2026-12-15T09:00:00Z", minutes: 1 },
    { kind: "crew.suggestSession", startsAt: "2026-12-15T09:00:00Z", minutes: 30, note: "x".repeat(281) },
  ];
  for (const b of bad) {
    assertFalse(validateToolCommand(b).ok, JSON.stringify(b));
  }
});

Deno.test("filterToRegistry keeps valid commands in order", () => {
  const cmds = [
    { kind: "date.shift", days: 1 },
    { kind: "task.nuke" },
    { kind: "task.create", title: "a" },
    { kind: "task.setEstimate", title: "a", estimateMinutes: -5 },
  ];
  assertEquals(filterToRegistry(cmds), [cmds[0], cmds[2]]);
});

// --- Backward compatibility with the existing assistant validator ----------

Deno.test("every command validateCommand accepts also passes the registry (fuzzed)", () => {
  const kinds = [...ORIGINAL_COMMAND_KINDS, "nope"];
  const strings = ["", " ", "x", "  padded  ", "a".repeat(200), "b".repeat(5000), "2026-01-05", " 2026-01-05 "];
  const values: unknown[] = [...strings, 0, 1, -1, 1.5, 365, 366, -366, true, false, null, undefined, "must-win", "nice-to-do"];
  let seed = 42;
  const pick = <T>(arr: readonly T[]): T => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return arr[seed % arr.length];
  };
  let accepted = 0;
  for (let i = 0; i < 3000; i++) {
    const raw = {
      kind: pick(kinds),
      days: pick(values),
      ymd: pick(values),
      name: pick(values),
      title: pick(values),
      taskType: pick(values),
      completed: pick(values),
      text: pick(values),
    };
    const v = validateCommand(raw);
    if (!v) continue;
    accepted++;
    const r = validateToolCommand(v);
    assert(r.ok, `${JSON.stringify(v)} -> ${!r.ok ? r.error : ""}`);
  }
  assert(accepted > 100, `fuzz too weak: ${accepted}`);
});

Deno.test("heuristic and validated LLM responses are unchanged by the registry filter", () => {
  const transcripts = [
    "tomorrow add task renew passport",
    "add task prep for tomorrow's call",
    "yesterday",
    "add habit meditate every day",
    "mark task renew passport done",
    "delete task renew passport",
    "note: today went well",
  ];
  for (const t of transcripts) {
    const out = heuristicTranslate(t, "2026-01-05");
    assertEquals(filterToRegistry(out.commands), out.commands, t);
  }
  const llm = validateAssistantResponse({
    say: "ok",
    commands: [
      { kind: "date.set", ymd: "2026-01-06" },
      { kind: "task.create", title: "x".repeat(300), taskType: "must-win" },
      { kind: "reflection.set", text: "" },
    ],
  });
  assertEquals(filterToRegistry(llm.commands), llm.commands);
});

Deno.test("getTool returns definitions by exact name", () => {
  assertEquals(getTool("task.delete")?.risk, "destructive");
  assertEquals(getTool("Task.Delete"), undefined);
});

// --- PlanProposal -----------------------------------------------------------

const CONTEXT_IDS = ["day:2026-12-14", "ledger:1", "ledger:2"];

function item(title: string, citations: string[] = ["ledger:1"]) {
  return { title, reason: `because ${title}`, citations };
}

Deno.test("validatePlanProposal keeps a valid proposal intact", () => {
  const p = {
    source: "heuristic",
    capacityMinutes: 160,
    mustWins: [{ ...item("A"), taskId: "t1", estimateMinutes: 30 }],
    niceToDos: [item("B", [])],
    focusBlocks: [{ startsAt: "2026-12-15T09:00:00Z", minutes: 50, taskId: "t1" }],
    notes: [{ text: "You finished 62% last week.", citations: ["day:2026-12-14"] }],
  };
  const out = validatePlanProposal(p, CONTEXT_IDS);
  assertEquals(out as unknown, p);
  assertEquals(validateAgainstSchema(out, PLAN_PROPOSAL_SCHEMA), []);
});

Deno.test("validatePlanProposal drops must-wins past 3", () => {
  const out = validatePlanProposal({
    source: "server",
    capacityMinutes: 200,
    mustWins: [item("A"), item("B"), item("C"), item("D"), item("E")],
    niceToDos: [],
    focusBlocks: [],
    notes: [],
  }, CONTEXT_IDS)!;
  assertEquals(out.mustWins.map((m) => m.title), ["A", "B", "C"]);
  assertEquals(out.niceToDos, []);
});

Deno.test("validatePlanProposal drops citations not in the context", () => {
  const out = validatePlanProposal({
    source: "on_device",
    capacityMinutes: 90,
    mustWins: [item("A", ["ledger:1", "ledger:999", "ledger:1", 7 as unknown as string])],
    niceToDos: [item("B", ["made-up"])],
    focusBlocks: [],
    notes: [{ text: "n", citations: ["day:2026-12-14", "day:1999-01-01"] }],
  }, CONTEXT_IDS)!;
  assertEquals(out.mustWins[0].citations, ["ledger:1"]);
  assertEquals(out.niceToDos[0].citations, []);
  assertEquals(out.notes[0].citations, ["day:2026-12-14"]);
  const all = [...out.mustWins, ...out.niceToDos, ...out.notes].flatMap((x) => x.citations);
  assert(all.every((c) => CONTEXT_IDS.includes(c)));
});

Deno.test("validatePlanProposal drops malformed items and clamps numbers", () => {
  const out = validatePlanProposal({
    source: "server",
    capacityMinutes: 99999,
    mustWins: [null, { title: "" , reason: "r", citations: [] }, { title: "no reason", citations: [] }, {
      title: "  ok  ",
      reason: "r",
      estimateMinutes: 0,
      taskId: "",
      extra: "ignored",
    }],
    niceToDos: "nope",
    focusBlocks: [
      { startsAt: "nope", minutes: 30 },
      { startsAt: "2026-12-15T09:00:00Z", minutes: 1 },
      { startsAt: "2026-12-15T10:00:00Z", minutes: 30.4 },
    ],
  }, [])!;
  assertEquals(out.capacityMinutes, 1440);
  assertEquals(out.mustWins, [{ title: "ok", reason: "r", citations: [] }]);
  assertEquals(out.niceToDos, []);
  assertEquals(out.focusBlocks, [{ startsAt: "2026-12-15T10:00:00Z", minutes: 30 }]);
  assertEquals(out.notes, []);
  assertEquals(validateAgainstSchema(out, PLAN_PROPOSAL_SCHEMA), []);
});

Deno.test("validatePlanProposal rejects non-objects and unknown sources", () => {
  assertEquals(validatePlanProposal(null, []), null);
  assertEquals(validatePlanProposal([], []), null);
  assertEquals(validatePlanProposal({ source: "gpt" }, []), null);
  assertEquals(validatePlanProposal({ source: "heuristic" }, [])?.capacityMinutes, 0);
});

Deno.test("PLAN_PROPOSAL_SCHEMA rejects more than 3 must-wins and missing fields", () => {
  const four = {
    source: "heuristic",
    capacityMinutes: 0,
    mustWins: [item("A"), item("B"), item("C"), item("D")],
    niceToDos: [],
    focusBlocks: [],
    notes: [],
  };
  assert(validateAgainstSchema(four, PLAN_PROPOSAL_SCHEMA).length > 0);
  assert(validateAgainstSchema({ source: "heuristic" }, PLAN_PROPOSAL_SCHEMA).length > 0);
});
