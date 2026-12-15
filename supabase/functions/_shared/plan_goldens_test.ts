// Cross-language contract: every heuristic-planner golden produced by the
// Dart coach (test/coach/goldens/*.json) must satisfy PLAN_PROPOSAL_SCHEMA,
// and validatePlanProposal must keep it unchanged when every citation is
// allowed. If the Dart PlanProposal drifts from tools.ts, this fails.
//
// The goldens store focus block times without the machine's UTC offset
// (see test/coach/heuristic_planner_golden_test.dart), so "Z" is added back
// here before validation.
import { assert, assertEquals } from "jsr:@std/assert@1";

import { PLAN_PROPOSAL_SCHEMA, validateAgainstSchema, validatePlanProposal } from "./tools.ts";

const GOLDENS_DIR = new URL("../../../test/coach/goldens/", import.meta.url);

type Json = Record<string, unknown>;

function withOffsets(plan: Json): Json {
  const blocks = (plan["focusBlocks"] as Json[] | undefined) ?? [];
  return {
    ...plan,
    focusBlocks: blocks.map((b) => {
      const s = String(b["startsAt"]);
      return /(Z|[+-]\d{2}:\d{2})$/.test(s) ? b : { ...b, startsAt: `${s}Z` };
    }),
  };
}

function citationsOf(plan: Json): string[] {
  const out: string[] = [];
  for (const key of ["mustWins", "niceToDos", "notes"]) {
    for (const item of (plan[key] as Json[] | undefined) ?? []) {
      out.push(...((item["citations"] as string[] | undefined) ?? []));
    }
  }
  return out;
}

const goldens: { name: string; plan: Json }[] = [];
for (const entry of Deno.readDirSync(GOLDENS_DIR)) {
  if (!entry.isFile || !entry.name.endsWith(".json")) continue;
  const text = Deno.readTextFileSync(new URL(entry.name, GOLDENS_DIR));
  goldens.push({ name: entry.name, plan: withOffsets(JSON.parse(text)) });
}
goldens.sort((a, b) => a.name.localeCompare(b.name));

Deno.test("Dart heuristic goldens are present", () => {
  assert(goldens.length >= 10, `expected >= 10 goldens, found ${goldens.length}`);
});

for (const { name, plan } of goldens) {
  Deno.test(`golden ${name} satisfies PLAN_PROPOSAL_SCHEMA`, () => {
    assertEquals(validateAgainstSchema(plan, PLAN_PROPOSAL_SCHEMA), []);
  });

  Deno.test(`golden ${name} survives validatePlanProposal unchanged`, () => {
    const cleaned = validatePlanProposal(plan, citationsOf(plan));
    assertEquals(cleaned, plan);
  });
}
