import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { checkRateLimit } from "../_shared/rate_limit.ts";

async function mintSecret(key: string): Promise<string | null> {
  const response = await fetch(
    "https://api.openai.com/v1/realtime/client_secrets",
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${key}`,
        "Content-Type": "application/json",
      },
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({
        expires_after: { anchor: "created_at", seconds: 60 },
        session: {
          type: "transcription",
          audio: {
            input: {
              format: { type: "audio/pcm", rate: 24000 },
              transcription: { model: "gpt-4o-transcribe", language: "en" },
              noise_reduction: { type: "near_field" },
              turn_detection: { type: "semantic_vad", eagerness: "medium" },
            },
          },
        },
      }),
    },
  );
  if (!response.ok) return null;
  const { value } = await response.json();
  return typeof value === "string" ? value : null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response(null, { status: 405 });
  const authorization = req.headers.get("Authorization") ?? "";
  const unauthorized = () => new Response(null, { status: 401 });
  if (!/^Bearer /i.test(authorization)) return unauthorized();
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const key = Deno.env.get("OPENAI_API_KEY");
  if (!url || !anon || !key) return new Response(null, { status: 503 });

  const auth = { persistSession: false };
  const client = createClient(url, anon, {
    global: { headers: { Authorization: authorization } },
    auth,
  });
  const result = await client.auth.getUser().catch(() => null);
  const id = result?.data.user?.id;
  if (!id) return unauthorized();

  const role = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const limit = await checkRateLimit({
    client: role ? createClient(url, role, { auth }) : undefined,
    key: `voice_session:user:${id}`,
    windowSeconds: 60,
    maxRequests: Number(Deno.env.get("ASSISTANT_RPM")) || 20,
  });
  if (!limit.ok) return new Response(null, { status: 429 });

  const value = await mintSecret(key).catch(() => null);
  if (!value) return new Response(null, { status: 502 });
  return Response.json({ value }, { headers: { "Cache-Control": "no-store" } });
});
