/// Writes supabase/functions/_shared/tools.json from the TypeScript registry.
///
/// Run from the repo root:
///   deno run --allow-write=supabase/functions/_shared/tools.json supabase/scripts/gen_tools_json.ts
///
/// The Dart ToolRegistry mirror contract-tests against tools.json, and
/// supabase/functions/_shared/tools_test.ts fails when the file is stale.

import { registryAsJson } from "../functions/_shared/tools.ts";

const out = new URL("../functions/_shared/tools.json", import.meta.url);
await Deno.writeTextFile(out, registryAsJson());
console.log(`wrote ${out.pathname}`);
