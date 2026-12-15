/// Daily Coach tool registry (M1).
///
/// One source of truth for every action the assistant or coach can propose.
/// Each tool has a name, a description, a risk tier and a JSON Schema for its
/// input. The 9 original assistant command kinds keep their exact names and
/// argument shapes (see assistant_schema.ts); the input of a tool is the
/// command object without its `kind` field.
///
/// The registry is exported to `tools.json` by `supabase/scripts/gen_tools_json.ts`
/// so the Dart mirror can contract-test against it. After editing this file,
/// run:
///   deno run --allow-write=supabase/functions/_shared/tools.json supabase/scripts/gen_tools_json.ts
/// (tools_test.ts fails if tools.json is stale.)
///
/// Rules (big-improvement-plan 3.3): the model never writes. A tool call is a
/// proposal the user sees and can edit; the client executor runs it. Social
/// tools always need an explicit tap.

// ---------------------------------------------------------------------------
// JSON Schema subset
// ---------------------------------------------------------------------------

export type JsonSchema = {
  type?: "object" | "string" | "integer" | "boolean" | "array";
  description?: string;
  properties?: Record<string, JsonSchema>;
  required?: string[];
  additionalProperties?: boolean;
  enum?: readonly (string | number | boolean)[];
  minLength?: number;
  maxLength?: number;
  pattern?: string;
  format?: "date-time";
  minimum?: number;
  maximum?: number;
  items?: JsonSchema;
  maxItems?: number;
};

export type ToolRisk = "read" | "write" | "destructive" | "social";

export type ToolDefinition = {
  name: string;
  description: string;
  risk: ToolRisk;
  inputSchema: JsonSchema;
};

// Bounds mirror validation.ts so registry validation never rejects a command
// that the existing validator accepted.
const TITLE_MAX = 140;
const YMD_PATTERN = "^\\d{4}-\\d{2}-\\d{2}$";

const title = (description: string): JsonSchema => ({
  type: "string",
  minLength: 1,
  maxLength: TITLE_MAX,
  description,
});

const taskId: JsonSchema = {
  type: "string",
  minLength: 1,
  maxLength: 64,
  description: "Id of the task when known. The client falls back to title matching.",
};

const taskType: JsonSchema = {
  type: "string",
  enum: ["must-win", "nice-to-do"],
  description: "Task type.",
};

const ymd: JsonSchema = {
  type: "string",
  pattern: YMD_PATTERN,
  description: "Local calendar date, YYYY-MM-DD.",
};

const startsAt: JsonSchema = {
  type: "string",
  format: "date-time",
  description: "Start time as an ISO 8601 date-time string.",
};

/**
 * The largest task estimate, in minutes (one day). Estimates are stored in
 * `tasks.estimated_minutes`, the one canonical estimate column, whose check
 * (`20261217000002_task_estimated_minutes_canonical.sql`) allows null or
 * 1..1440. Task Details already caps input at 1440. `task.setEstimate`,
 * `PlanItem.estimateMinutes` and the Dart heuristic planner use the same range.
 */
export const MAX_ESTIMATE_MINUTES = 1440;

function obj(properties: Record<string, JsonSchema>, required: string[]): JsonSchema {
  return { type: "object", properties, required, additionalProperties: false };
}

export const TOOL_REGISTRY: readonly ToolDefinition[] = [
  // --- The 9 original assistant command kinds (names and shapes frozen) ---
  {
    name: "date.shift",
    description: "Move the selected day by a number of days (negative goes back).",
    risk: "read",
    inputSchema: obj({
      days: { type: "integer", minimum: -365, maximum: 365, description: "Days to move." },
    }, ["days"]),
  },
  {
    name: "date.set",
    description: "Jump to a specific day.",
    risk: "read",
    inputSchema: obj({ ymd }, ["ymd"]),
  },
  {
    name: "habit.create",
    description: "Create a new recurring habit.",
    risk: "write",
    inputSchema: obj({ name: title("Habit name.") }, ["name"]),
  },
  {
    name: "task.create",
    description: "Create a task on the selected day.",
    risk: "write",
    inputSchema: obj({ title: title("Task title."), taskType }, ["title"]),
  },
  {
    name: "task.setCompleted",
    description: "Mark a task on the selected day done or not done.",
    risk: "write",
    inputSchema: obj({
      title: title("Title of the task to update."),
      completed: { type: "boolean", description: "New completion state." },
    }, ["title", "completed"]),
  },
  {
    name: "task.delete",
    description: "Delete a task on the selected day.",
    risk: "destructive",
    inputSchema: obj({ title: title("Title of the task to delete.") }, ["title"]),
  },
  {
    name: "habit.setCompleted",
    description: "Mark a habit done or not done on the selected day.",
    risk: "write",
    inputSchema: obj({
      name: title("Name of the habit to update."),
      completed: { type: "boolean", description: "New completion state." },
    }, ["name", "completed"]),
  },
  {
    name: "reflection.append",
    description: "Append text to the selected day's reflection.",
    risk: "write",
    inputSchema: obj({
      text: { type: "string", minLength: 1, maxLength: 1500, description: "Text to append." },
    }, ["text"]),
  },
  {
    name: "reflection.set",
    description: "Replace the selected day's reflection. Empty text clears it.",
    risk: "write",
    inputSchema: obj({
      text: { type: "string", maxLength: 4000, description: "New reflection text." },
    }, ["text"]),
  },

  // --- Daily Coach tools (M1) ---
  // task.setEstimate writes tasks.estimated_minutes (the canonical estimate).
  {
    name: "task.setEstimate",
    description: "Set how many minutes a task is expected to take.",
    risk: "write",
    inputSchema: obj({
      title: title("Title of the task to update."),
      taskId,
      estimateMinutes: {
        type: "integer",
        minimum: 1,
        maximum: MAX_ESTIMATE_MINUTES,
        description: "Estimate in minutes.",
      },
    }, ["title", "estimateMinutes"]),
  },
  {
    name: "task.moveToDate",
    description: "Move a task to another day.",
    risk: "write",
    inputSchema: obj({
      title: title("Title of the task to move."),
      taskId,
      ymd,
    }, ["title", "ymd"]),
  },
  {
    name: "task.setType",
    description: "Change a task between Must-Win and Nice-to-Do.",
    risk: "write",
    inputSchema: obj({
      title: title("Title of the task to update."),
      taskId,
      taskType,
    }, ["title", "taskType"]),
  },
  {
    name: "focus.schedule",
    description: "Schedule a focus block, optionally for one task.",
    risk: "write",
    inputSchema: obj({
      startsAt,
      minutes: { type: "integer", minimum: 5, maximum: 240, description: "Block length in minutes." },
      taskId,
      title: title("Title of the task to focus on."),
    }, ["startsAt", "minutes"]),
  },
  {
    name: "crew.suggestSession",
    description: "Suggest a shared focus session to the user's crew. Always needs an explicit tap.",
    risk: "social",
    inputSchema: obj({
      startsAt,
      minutes: { type: "integer", minimum: 5, maximum: 240, description: "Session length in minutes." },
      note: { type: "string", maxLength: 280, description: "Optional note shown to the crew." },
    }, ["startsAt", "minutes"]),
  },
];

export const ORIGINAL_COMMAND_KINDS = [
  "date.shift",
  "date.set",
  "habit.create",
  "task.create",
  "task.setCompleted",
  "task.delete",
  "habit.setCompleted",
  "reflection.append",
  "reflection.set",
] as const;

const TOOLS_BY_NAME: ReadonlyMap<string, ToolDefinition> = new Map(
  TOOL_REGISTRY.map((t) => [t.name, t]),
);

export function getTool(name: string): ToolDefinition | undefined {
  return TOOLS_BY_NAME.get(name);
}

// ---------------------------------------------------------------------------
// Validation
// ---------------------------------------------------------------------------

const ISO_DATE_TIME_RE =
  /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,9})?)?(Z|[+-]\d{2}:\d{2})$/;

/** Returns a list of error paths; empty means valid. */
export function validateAgainstSchema(value: unknown, schema: JsonSchema, path = "$"): string[] {
  const errors: string[] = [];
  if (schema.enum && !schema.enum.includes(value as string | number | boolean)) {
    errors.push(`${path}: not in enum`);
    return errors;
  }
  switch (schema.type) {
    case "object": {
      if (!value || typeof value !== "object" || Array.isArray(value)) {
        return [`${path}: expected object`];
      }
      const o = value as Record<string, unknown>;
      const props = schema.properties ?? {};
      for (const r of schema.required ?? []) {
        if (o[r] === undefined) errors.push(`${path}.${r}: required`);
      }
      for (const [k, v] of Object.entries(o)) {
        const ps = props[k];
        if (!ps) {
          if (schema.additionalProperties === false) errors.push(`${path}.${k}: unexpected`);
          continue;
        }
        if (v === undefined) continue;
        errors.push(...validateAgainstSchema(v, ps, `${path}.${k}`));
      }
      return errors;
    }
    case "array": {
      if (!Array.isArray(value)) return [`${path}: expected array`];
      if (schema.maxItems != null && value.length > schema.maxItems) {
        errors.push(`${path}: more than ${schema.maxItems} items`);
      }
      if (schema.items) {
        value.forEach((v, i) => errors.push(...validateAgainstSchema(v, schema.items!, `${path}[${i}]`)));
      }
      return errors;
    }
    case "string": {
      if (typeof value !== "string") return [`${path}: expected string`];
      if (schema.minLength != null && value.length < schema.minLength) errors.push(`${path}: too short`);
      if (schema.maxLength != null && value.length > schema.maxLength) errors.push(`${path}: too long`);
      if (schema.pattern != null && !new RegExp(schema.pattern).test(value)) {
        errors.push(`${path}: pattern mismatch`);
      }
      if (schema.format === "date-time" &&
        (!ISO_DATE_TIME_RE.test(value) || Number.isNaN(Date.parse(value)))) {
        errors.push(`${path}: not a date-time`);
      }
      return errors;
    }
    case "integer": {
      if (typeof value !== "number" || !Number.isInteger(value)) return [`${path}: expected integer`];
      if (schema.minimum != null && value < schema.minimum) errors.push(`${path}: below minimum`);
      if (schema.maximum != null && value > schema.maximum) errors.push(`${path}: above maximum`);
      return errors;
    }
    case "boolean":
      return typeof value === "boolean" ? errors : [`${path}: expected boolean`];
    default:
      return errors;
  }
}

/**
 * Validates a command in the assistant wire shape `{ kind, ...args }`.
 * Unknown kinds and invalid args are rejected.
 */
export function validateToolCommand(raw: unknown): { ok: true; tool: ToolDefinition } | { ok: false; error: string } {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return { ok: false, error: "not an object" };
  const { kind, ...args } = raw as Record<string, unknown>;
  if (typeof kind !== "string") return { ok: false, error: "missing kind" };
  const tool = getTool(kind);
  if (!tool) return { ok: false, error: `unknown tool: ${kind}` };
  const errors = validateAgainstSchema(args, tool.inputSchema);
  return errors.length === 0 ? { ok: true, tool } : { ok: false, error: errors.join("; ") };
}

/** Keeps only commands that are registered tools with valid args, in order. */
export function filterToRegistry<T>(commands: readonly T[]): T[] {
  return commands.filter((c) => validateToolCommand(c).ok);
}

// ---------------------------------------------------------------------------
// PlanProposal
// ---------------------------------------------------------------------------

export const MAX_MUST_WINS = 3;

export type PlanItem = {
  taskId?: string;
  title: string;
  estimateMinutes?: number;
  reason: string;
  citations: string[];
};

export type FocusBlock = { startsAt: string; minutes: number; taskId?: string };
export type PlanNote = { text: string; citations: string[] };

export type PlanProposal = {
  source: "heuristic" | "server" | "on_device";
  capacityMinutes: number;
  mustWins: PlanItem[];
  niceToDos: PlanItem[];
  focusBlocks: FocusBlock[];
  notes: PlanNote[];
};

const citations: JsonSchema = {
  type: "array",
  items: { type: "string", minLength: 1, maxLength: 64 },
  description: "Ledger row / day ids that were present in the context.",
};

const planItem: JsonSchema = obj({
  taskId,
  title: title("Task title."),
  estimateMinutes: { type: "integer", minimum: 1, maximum: MAX_ESTIMATE_MINUTES },
  reason: { type: "string", minLength: 1, maxLength: 240 },
  citations,
}, ["title", "reason", "citations"]);

export const PLAN_PROPOSAL_SCHEMA: JsonSchema = obj({
  source: { type: "string", enum: ["heuristic", "server", "on_device"] },
  capacityMinutes: { type: "integer", minimum: 0, maximum: 1440 },
  mustWins: { type: "array", items: planItem, maxItems: MAX_MUST_WINS },
  niceToDos: { type: "array", items: planItem },
  focusBlocks: {
    type: "array",
    items: obj({
      startsAt,
      minutes: { type: "integer", minimum: 5, maximum: 240 },
      taskId,
    }, ["startsAt", "minutes"]),
  },
  notes: {
    type: "array",
    items: obj({ text: { type: "string", minLength: 1, maxLength: 280 }, citations }, ["text", "citations"]),
  },
}, ["source", "capacityMinutes", "mustWins", "niceToDos", "focusBlocks", "notes"]);

const MAX_NICE_TO_DOS = 10;
const MAX_FOCUS_BLOCKS = 8;
const MAX_NOTES = 5;

function str(raw: unknown, maxLen: number): string {
  return typeof raw === "string" ? raw.trim().slice(0, maxLen) : "";
}

function intIn(raw: unknown, min: number, max: number): number | null {
  if (typeof raw !== "number" || !Number.isFinite(raw)) return null;
  const n = Math.round(raw);
  return n < min || n > max ? null : n;
}

function cleanCitations(raw: unknown, allowed: ReadonlySet<string>): string[] {
  if (!Array.isArray(raw)) return [];
  const out: string[] = [];
  for (const c of raw) {
    if (typeof c === "string" && allowed.has(c) && !out.includes(c)) out.push(c);
  }
  return out;
}

function cleanItem(raw: unknown, allowed: ReadonlySet<string>): PlanItem | null {
  if (!raw || typeof raw !== "object") return null;
  const o = raw as Record<string, unknown>;
  const t = str(o["title"], TITLE_MAX);
  const reason = str(o["reason"], 240);
  if (!t || !reason) return null;
  const item: PlanItem = {
    title: t,
    reason,
    citations: cleanCitations(o["citations"], allowed),
  };
  const id = str(o["taskId"], 64);
  if (id) item.taskId = id;
  const est = intIn(o["estimateMinutes"], 1, MAX_ESTIMATE_MINUTES);
  if (est != null) item.estimateMinutes = est;
  return item;
}

function cleanFocusBlock(raw: unknown): FocusBlock | null {
  if (!raw || typeof raw !== "object") return null;
  const o = raw as Record<string, unknown>;
  const s = str(o["startsAt"], 40);
  if (validateAgainstSchema(s, startsAt).length > 0) return null;
  const minutes = intIn(o["minutes"], 5, 240);
  if (minutes == null) return null;
  const block: FocusBlock = { startsAt: s, minutes };
  const id = str(o["taskId"], 64);
  if (id) block.taskId = id;
  return block;
}

/**
 * Coerces untrusted model output into a valid PlanProposal.
 *
 * - Keeps at most 3 must-wins (extras are dropped, not demoted).
 * - Drops every citation that is not in `allowedCitationIds` (the ledger row /
 *   day ids that were present in the context).
 * - Drops malformed items (no title or no reason), clamps capacity, and fills
 *   missing lists. The result always passes PLAN_PROPOSAL_SCHEMA.
 *
 * Returns null when the input is not an object or `source` is unknown.
 */
export function validatePlanProposal(
  raw: unknown,
  allowedCitationIds: Iterable<string>,
): PlanProposal | null {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
  const o = raw as Record<string, unknown>;
  const source = o["source"];
  if (source !== "heuristic" && source !== "server" && source !== "on_device") return null;
  const allowed = new Set(allowedCitationIds);

  const list = <T>(key: string, clean: (v: unknown) => T | null, max: number): T[] => {
    const arr = Array.isArray(o[key]) ? (o[key] as unknown[]) : [];
    const out: T[] = [];
    for (const v of arr) {
      if (out.length >= max) break;
      const c = clean(v);
      if (c) out.push(c);
    }
    return out;
  };

  const cap = typeof o["capacityMinutes"] === "number" && Number.isFinite(o["capacityMinutes"])
    ? Math.min(1440, Math.max(0, Math.round(o["capacityMinutes"] as number)))
    : 0;

  return {
    source,
    capacityMinutes: cap,
    mustWins: list("mustWins", (v) => cleanItem(v, allowed), MAX_MUST_WINS),
    niceToDos: list("niceToDos", (v) => cleanItem(v, allowed), MAX_NICE_TO_DOS),
    focusBlocks: list("focusBlocks", cleanFocusBlock, MAX_FOCUS_BLOCKS),
    notes: list("notes", (v) => {
      if (!v || typeof v !== "object") return null;
      const n = v as Record<string, unknown>;
      const text = str(n["text"], 280);
      return text ? { text, citations: cleanCitations(n["citations"], allowed) } : null;
    }, MAX_NOTES),
  };
}

// ---------------------------------------------------------------------------
// Export for the Dart mirror
// ---------------------------------------------------------------------------

export const TOOLS_JSON_VERSION = 1;

export function registryAsJson(): string {
  return JSON.stringify(
    {
      version: TOOLS_JSON_VERSION,
      tools: TOOL_REGISTRY,
      planProposalSchema: PLAN_PROPOSAL_SCHEMA,
    },
    null,
    2,
  ) + "\n";
}
