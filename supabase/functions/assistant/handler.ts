/// Supabase Edge Function: assistant
///
/// Contract:
/// POST { transcript, baseDateYmd } -> { say, commands[], debug? }
///
/// Guardrails:
/// - Auth required (verify user via Supabase JWT)
/// - Origin allowlist (ASSISTANT_ALLOWED_ORIGINS); when unset, browsers may
///   call only from loopback origins. Native apps send no Origin. See _shared/cors.ts.
/// - Authenticated minute limits and durable daily limits for paid requests
/// - Input size limits
/// - Output validation (drop unknown/invalid commands)

import { createClient } from "npm:@supabase/supabase-js@2.45.4";

import type { AssistantResponse } from "../_shared/assistant_schema.ts";
import { buildCorsHeaders, isOriginAllowed, parseAllowedOrigins } from "../_shared/cors.ts";
import { heuristicTranslate } from "../_shared/heuristics.ts";
import { checkRateLimit } from "../_shared/rate_limit.ts";
import { parseAssistantRequestBodyStrict, validateAssistantResponse } from "../_shared/validation.ts";

function jsonResponse(status: number, body: unknown, headers?: HeadersInit): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...headers,
    },
  });
}

function readEnv(name: string, fallback = ""): string {
  try {
    return Deno.env.get(name) ?? fallback;
  } catch (_) {
    return fallback;
  }
}

function getClientIp(req: Request): string {
  // Prefer proxy-provided headers. On Supabase Edge Functions, `x-forwarded-for` is typical.
  const xff = req.headers.get("x-forwarded-for") ?? "";
  const first = xff.split(",")[0]?.trim();
  const direct = req.headers.get("cf-connecting-ip") ?? req.headers.get("x-real-ip") ?? "";
  const ip = (first || direct).trim();
  // Keep keys bounded (avoid unbounded memory/row growth on weird inputs).
  return ip.length > 0 && ip.length <= 80 ? ip : "unknown";
}

function buildOpenAiPrompt(args: { transcript: string; baseDateYmd: string }): string {
  // Keep the prompt tightly scoped so the model can't invent commands.
  return [
    "You translate user transcript text into a strict JSON object with a small allowlisted command list.",
    "Return ONLY JSON (no markdown, no commentary).",
    "",
    "Schema:",
    `{`,
    `  "say": string,`,
    `  "commands": [`,
    `    { "kind": "date.shift", "days": integer },`,
    `    { "kind": "date.set", "ymd": "YYYY-MM-DD" },`,
    `    { "kind": "habit.create", "name": string },`,
    `    { "kind": "task.create", "title": string, "taskType"?: "must-win" | "nice-to-do" },`,
    `    { "kind": "task.setCompleted", "title": string, "completed": boolean },`,
    `    { "kind": "task.delete", "title": string },`,
    `    { "kind": "habit.setCompleted", "name": string, "completed": boolean },`,
    `    { "kind": "reflection.append", "text": string },`,
    `    { "kind": "reflection.set", "text": string }`,
    `  ]`,
    `}`,
    "",
    "Rules:",
    "- Output must be valid JSON.",
    "- Only include commands from the allowlist above.",
    "- Max 5 commands.",
    "- Emit a date command ONLY when the transcript STARTS with a date word (e.g. \"tomorrow add task X\") or is only a date (e.g. \"tomorrow\", \"go to yesterday\"). Then emit the date command FIRST, then the action(s).",
    "- A date word inside a title or note is part of the text, not a date command. Example: \"add task prep for tomorrow's call\" -> one task.create with title \"prep for tomorrow's call\" and NO date command.",
    "- Prefer task.create for ambiguous items; only use habit.create for clearly recurring behaviors (habit, track, every day, daily).",
    "- Do not invent names/titles; use the words the user provided.",
    "- If you can't safely map to a command, return an empty commands array and a helpful 'say'.",
    "",
    `baseDateYmd: ${args.baseDateYmd}`,
    `transcript: ${args.transcript}`,
  ].join("\n");
}

async function callOpenAi(opts: {
  apiKey: string;
  model: string;
  transcript: string;
  baseDateYmd: string;
  timeoutMs: number;
}): Promise<unknown> {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), opts.timeoutMs);
  try {
    const res = await fetch("https://api.openai.com/v1/chat/completions", {
      method: "POST",
      signal: controller.signal,
      headers: {
        "Content-Type": "application/json",
        "Authorization": `Bearer ${opts.apiKey}`,
      },
      body: JSON.stringify({
        model: opts.model,
        temperature: 0,
        max_tokens: 350,
        messages: [
          { role: "system", content: "You are a strict JSON translator." },
          { role: "user", content: buildOpenAiPrompt({ transcript: opts.transcript, baseDateYmd: opts.baseDateYmd }) },
        ],
      }),
    });
    const data = await res.json().catch(() => null);
    if (!res.ok) throw new Error(`openai_http_${res.status}`);
    // Chat Completions response: choices[0].message.content is a JSON string.
    const content = data?.choices?.[0]?.message?.content;
    if (typeof content !== "string") throw new Error("openai_no_content");
    return JSON.parse(content);
  } finally {
    clearTimeout(timeout);
  }
}

export async function handleAssistant(
  req: Request, getEnv = readEnv, makeClient = createClient,
): Promise<Response> {
  const allowedOrigins = parseAllowedOrigins(getEnv("ASSISTANT_ALLOWED_ORIGINS", ""));
  const origin = req.headers.get("Origin");
  if (!isOriginAllowed(origin, allowedOrigins)) {
    return jsonResponse(403, { error: "Origin not allowed" });
  }
  const corsHeaders = buildCorsHeaders(origin, allowedOrigins);

  if (req.method === "OPTIONS") {
    // CORS preflight; never execute handler logic.
    return new Response(null, { status: 204, headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse(405, { error: "Method not allowed" }, { "Allow": "POST", ...corsHeaders });
  }

  const supabaseUrl = getEnv("SUPABASE_URL");
  const supabaseAnonKey = getEnv("SUPABASE_ANON_KEY");
  if (!supabaseUrl || !supabaseAnonKey) {
    // Function isn't configured; for safety we still require auth header, but can't validate.
    return jsonResponse(500, { error: "Supabase env not configured for function" }, corsHeaders);
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.toLowerCase().startsWith("bearer ")) {
    return jsonResponse(401, { error: "Missing Authorization" }, corsHeaders);
  }

  // Prefer durable rate limiting using the service role key (server-side only).
  // Only the no-key heuristic mode accepts an in-memory limit.
  const serviceRoleKey = getEnv("SUPABASE_SERVICE_ROLE_KEY");
  const supabaseAdmin = serviceRoleKey
    ? makeClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } })
    : null;

  const supabase = makeClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false },
  });

  const userRes = await supabase.auth.getUser().catch(() => null);
  const userId = userRes?.data?.user?.id;
  if (!userId) return jsonResponse(401, { error: "Unauthorized" }, corsHeaders);

  const openAiKey = getEnv("OPENAI_API_KEY");
  async function limit(key: string, seconds: number, setting: string, fallback: number) {
    const result = await checkRateLimit({
      client: supabaseAdmin ?? undefined,
      key: `assistant:${key}`,
      windowSeconds: seconds,
      maxRequests: Number(getEnv(setting)) || fallback,
    });
    if (openAiKey && result.mode !== "db") {
      return jsonResponse(503, { error: "Rate limiter unavailable" }, corsHeaders);
    }
    if (!result.ok) {
      return jsonResponse(429, { error: "Rate limit exceeded" }, {
        "Retry-After": String(result.retryAfterSeconds),
        "X-RateLimit-Limit": String(result.limit),
        "X-RateLimit-Remaining": String(result.remaining),
        "X-RateLimit-Reset": String(result.resetSeconds),
        ...corsHeaders,
      });
    }
  }
  const blocked = await limit(`ip:${getClientIp(req)}`, 60, "ASSISTANT_IP_RPM", 60) ??
    await limit(`user:${userId}`, 60, "ASSISTANT_RPM", 20);
  if (blocked) return blocked;

  const maxTranscriptChars = Number(getEnv("ASSISTANT_MAX_TRANSCRIPT_CHARS", "2000")) || 2000;
  const maxBodyBytes = Number(getEnv("ASSISTANT_MAX_BODY_BYTES", "20000")) || 20000;
  const debugEnabled = getEnv("ASSISTANT_DEBUG", "false").toLowerCase().trim() === "true";

  const contentLength = Number(req.headers.get("content-length") ?? "0") || 0;
  if (contentLength > maxBodyBytes) {
    return jsonResponse(413, { error: "Request too large" }, corsHeaders);
  }

  let parsedBody: any = null;
  try {
    const reader = req.body?.getReader();
    if (!reader) throw new Error("Missing body");
    const decoder = new TextDecoder();
    let body = "";
    let bytes = 0;
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > maxBodyBytes) {
        void reader.cancel().catch(() => {});
        return jsonResponse(413, { error: "Request too large" }, corsHeaders);
      }
      body += decoder.decode(value, { stream: true });
    }
    parsedBody = JSON.parse(body + decoder.decode());
  } catch (_) {
    return jsonResponse(400, { error: "Invalid JSON" }, corsHeaders);
  }

  const reqParsed = parseAssistantRequestBodyStrict(parsedBody, { maxTranscriptChars });
  if (!reqParsed.ok) {
    return jsonResponse(400, { error: reqParsed.error }, corsHeaders);
  }
  const { transcript, baseDateYmd } = reqParsed.value;

  // LLM mode if configured, otherwise heuristic fallback.
  const openAiModel = getEnv("OPENAI_MODEL", "gpt-4o-mini");
  const timeoutMs = Number(getEnv("ASSISTANT_OPENAI_TIMEOUT_MS", "12000")) || 12000;

  let out: AssistantResponse;
  if (openAiKey) {
    const daily = await limit(`daily:${userId}`, 86400, "ASSISTANT_USER_DAILY", 100) ??
      await limit("daily:global", 86400, "ASSISTANT_GLOBAL_DAILY", 5000);
    if (daily) return daily;
    try {
      const raw = await callOpenAi({
        apiKey: openAiKey,
        model: openAiModel,
        transcript,
        baseDateYmd,
        timeoutMs,
      });
      out = validateAssistantResponse(raw, { debug: debugEnabled });
      if (debugEnabled) {
        out.debug = {
          ...(out.debug ?? {}),
          mode: "openai",
          model: openAiModel,
        };
      }
    } catch (e) {
      out = heuristicTranslate(transcript, baseDateYmd);
      if (debugEnabled) {
        out.debug = {
          ...(out.debug ?? {}),
          mode: "heuristic_fallback",
          openaiError: (e instanceof Error ? e.message : "openai_failed"),
        };
      }
    }
  } else {
    out = heuristicTranslate(transcript, baseDateYmd);
    if (debugEnabled) {
      out.debug = { ...(out.debug ?? {}), mode: "heuristic_no_key" };
    }
  }

  return jsonResponse(200, out, corsHeaders);
}

