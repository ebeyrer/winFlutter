import { handleAssistant } from "./handler.ts";
import type { createClient } from "npm:@supabase/supabase-js@2.45.4";

for (const [scenario, status] of [
  ["daily:user", 429], ["daily:global", 429], ["offline", 503], ["chunked", 413],
] as const) {
  Deno.test("assistant " + scenario, async () => {
    const client = () => ({
      auth: { getUser: () => Promise.resolve({ data: { user: { id: "user" } } }) },
      rpc: (_name: string, args: { p_key: string }) => ({
        error: scenario === "offline" ? new Error("offline") : null,
        data: [{ ok: !args.p_key.endsWith(scenario) }],
      }),
    });
    const env: Record<string, string> = {
      SUPABASE_URL: "local", SUPABASE_ANON_KEY: "anon",
      SUPABASE_SERVICE_ROLE_KEY: "service", OPENAI_API_KEY: "test",
    };
    const body = scenario === "chunked" ? new ReadableStream({
      start(controller) {
        controller.enqueue(new Uint8Array(15000));
        controller.enqueue(new Uint8Array(6000));
        controller.close();
      },
    }) : JSON.stringify({ transcript: "test", baseDateYmd: "2026-12-18" });
    const response = await handleAssistant(new Request("http://localhost", {
      method: "POST", headers: { Authorization: "Bearer test" }, body,
    }), (name, fallback = "") => env[name] ?? fallback, client as unknown as typeof createClient);
    if (response.status !== status) throw Error(String(response.status));
  });
}
