import { assert, assertEquals } from "jsr:@std/assert@1";

import { APPLE_REVOKE_URL, APPLE_TOKEN_URL, type FetchFn } from "./apple_api.ts";
import { base64UrlDecode, base64UrlEncode } from "./client_secret.ts";
import { handleRequest, type HandlerDeps, type SiwaUser } from "./handler.ts";
import { makeTestKey } from "./test_key.ts";

const USER: SiwaUser = { id: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", appleSub: "001234.apple.sub" };

interface Call {
  url: string;
  form: URLSearchParams;
}

function idTokenFor(sub: string): string {
  const enc = (v: unknown) => base64UrlEncode(new TextEncoder().encode(JSON.stringify(v)));
  return `${enc({ alg: "RS256" })}.${enc({ sub, aud: "com.wintheyear.app" })}.sig`;
}

/// A fake fetch. [responses] answers each call in order.
function fakeFetch(responses: Array<Response | Error>): { fetchFn: FetchFn; calls: Call[] } {
  const calls: Call[] = [];
  const fetchFn: FetchFn = (input, init) => {
    calls.push({ url: input, form: new URLSearchParams(String(init?.body ?? "")) });
    const next = responses.shift();
    if (!next) return Promise.reject(new Error("no more responses"));
    if (next instanceof Error) return Promise.reject(next);
    return Promise.resolve(next);
  };
  return { fetchFn, calls };
}

class MemoryStore {
  rows = new Map<string, { appleSub: string; refreshToken: string }>();
  failGet = false;
  save(userId: string, appleSub: string, refreshToken: string) {
    this.rows.set(userId, { appleSub, refreshToken });
    return Promise.resolve();
  }
  get(userId: string) {
    if (this.failGet) return Promise.reject(new Error("db down"));
    return Promise.resolve(this.rows.get(userId)?.refreshToken ?? null);
  }
  remove(userId: string) {
    this.rows.delete(userId);
    return Promise.resolve();
  }
}

async function deps(
  overrides: Partial<HandlerDeps> & { responses?: Array<Response | Error> } = {},
): Promise<{ deps: HandlerDeps; calls: Call[]; store: MemoryStore; logs: string[] }> {
  const { pem } = await makeTestKey();
  const { fetchFn, calls } = fakeFetch(overrides.responses ?? []);
  const store = new MemoryStore();
  const logs: string[] = [];
  return {
    calls,
    store,
    logs,
    deps: {
      getUser: (jwt) => Promise.resolve(jwt === "good-jwt" ? USER : null),
      store,
      config: { teamId: "W27R4MDT29", keyId: "KEY123", clientId: "com.wintheyear.app", privateKeyP8: pem },
      fetchFn,
      log: (event, details) => {
        logs.push(event);
        // No secret value may reach the logs.
        const text = JSON.stringify(details);
        assert(!text.includes("refresh-"), "a log line has a token");
        assert(!text.includes("code-"), "a log line has a code");
      },
      nowSeconds: () => 1_765_000_000,
      ...overrides,
    },
  };
}

function post(body: unknown, jwt: string | null = "good-jwt"): Request {
  return new Request("http://localhost/apple_siwa", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      ...(jwt ? { Authorization: `Bearer ${jwt}` } : {}),
    },
    body: JSON.stringify(body),
  });
}

function decodeSegment(segment: string): Record<string, unknown> {
  return JSON.parse(new TextDecoder().decode(base64UrlDecode(segment)));
}

// ---------------------------------------------------------------------------
// Auth and input
// ---------------------------------------------------------------------------

Deno.test("rejects a request without a valid user JWT", async () => {
  const d = await deps();
  assertEquals((await handleRequest(post({ action: "revoke" }, null), d.deps)).status, 401);
  assertEquals((await handleRequest(post({ action: "revoke" }, "bad"), d.deps)).status, 401);
  assertEquals(d.calls.length, 0);
});

Deno.test("rejects other methods, bad JSON and unknown actions", async () => {
  const d = await deps();
  const get = new Request("http://localhost/apple_siwa", { method: "GET" });
  assertEquals((await handleRequest(get, d.deps)).status, 405);
  const badJson = new Request("http://localhost/apple_siwa", {
    method: "POST",
    headers: { Authorization: "Bearer good-jwt" },
    body: "{",
  });
  assertEquals((await handleRequest(badJson, d.deps)).status, 400);
  assertEquals((await handleRequest(post({ action: "nope" }), d.deps)).status, 400);
  assertEquals((await handleRequest(post({ action: "store_code" }), d.deps)).status, 400);
  assertEquals(
    (await handleRequest(post({ action: "store_code", code: "x".repeat(3000) }), d.deps)).status,
    400,
  );
});

// ---------------------------------------------------------------------------
// store_code
// ---------------------------------------------------------------------------

Deno.test("store_code exchanges the code with a client secret and stores the token", async () => {
  const d = await deps({
    responses: [
      Response.json({ refresh_token: "refresh-1", id_token: idTokenFor(USER.appleSub!) }),
    ],
  });
  const res = await handleRequest(post({ action: "store_code", code: "code-1" }), d.deps);
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { stored: true });

  assertEquals(d.calls.length, 1);
  const call = d.calls[0];
  assertEquals(call.url, APPLE_TOKEN_URL);
  assertEquals(call.form.get("grant_type"), "authorization_code");
  assertEquals(call.form.get("code"), "code-1");
  assertEquals(call.form.get("client_id"), "com.wintheyear.app");
  const secret = call.form.get("client_secret") ?? "";
  const [h, p] = secret.split(".");
  assertEquals(decodeSegment(h).alg, "ES256");
  assertEquals(decodeSegment(p).sub, "com.wintheyear.app");

  assertEquals(d.store.rows.get(USER.id), { appleSub: USER.appleSub!, refreshToken: "refresh-1" });
});

Deno.test("store_code refuses a code of another Apple ID", async () => {
  const d = await deps({
    responses: [Response.json({ refresh_token: "refresh-x", id_token: idTokenFor("someone.else") })],
  });
  const res = await handleRequest(post({ action: "store_code", code: "code-x" }), d.deps);
  assertEquals(res.status, 400);
  assertEquals(d.store.rows.size, 0);
  assertEquals(d.logs, ["apple_code_sub_mismatch"]);
});

Deno.test("store_code refuses a user without an Apple identity", async () => {
  const d = await deps({
    getUser: () => Promise.resolve({ id: USER.id, appleSub: null }),
  });
  const res = await handleRequest(post({ action: "store_code", code: "code-1" }), d.deps);
  assertEquals(res.status, 400);
  assertEquals(d.calls.length, 0);
});

Deno.test("store_code reports an Apple error as 502 and stores nothing", async () => {
  const d = await deps({
    responses: [Response.json({ error: "invalid_grant" }, { status: 400 })],
  });
  const res = await handleRequest(post({ action: "store_code", code: "code-old" }), d.deps);
  assertEquals(res.status, 502);
  assertEquals(d.store.rows.size, 0);
  assertEquals(d.logs, ["apple_code_exchange_failed"]);
});

Deno.test("store_code without secrets returns 503 and calls nothing", async () => {
  const d = await deps({ config: null });
  const res = await handleRequest(post({ action: "store_code", code: "code-1" }), d.deps);
  assertEquals(res.status, 503);
  assertEquals(d.calls.length, 0);
  assertEquals(d.logs, ["apple_siwa_not_configured"]);
});

// ---------------------------------------------------------------------------
// revoke
// ---------------------------------------------------------------------------

Deno.test("revoke calls Apple with the refresh token and deletes the row", async () => {
  const d = await deps({ responses: [new Response(null, { status: 200 })] });
  d.store.rows.set(USER.id, { appleSub: USER.appleSub!, refreshToken: "refresh-1" });

  const res = await handleRequest(post({ action: "revoke" }), d.deps);
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { revoked: true });

  assertEquals(d.calls.length, 1);
  const call = d.calls[0];
  assertEquals(call.url, APPLE_REVOKE_URL);
  assertEquals(call.form.get("token"), "refresh-1");
  assertEquals(call.form.get("token_type_hint"), "refresh_token");
  assertEquals(call.form.get("client_id"), "com.wintheyear.app");
  assert((call.form.get("client_secret") ?? "").split(".").length === 3);
  assertEquals(d.store.rows.size, 0);
});

Deno.test("revoke failure at Apple still returns 200 and logs", async () => {
  const d = await deps({
    responses: [Response.json({ error: "invalid_client" }, { status: 400 })],
  });
  d.store.rows.set(USER.id, { appleSub: USER.appleSub!, refreshToken: "refresh-1" });

  const res = await handleRequest(post({ action: "revoke" }), d.deps);
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { revoked: false, reason: "apple_error" });
  // Account deletion transfers this remaining token to the retry queue.
  assertEquals(d.store.rows.get(USER.id)?.refreshToken, "refresh-1");
  // A client error is not retried.
  assertEquals(d.calls.length, 1);
  assertEquals(d.logs, ["apple_revoke_failed"]);
});

Deno.test("revoke retries once after a network error", async () => {
  const d = await deps({
    responses: [new TypeError("connection reset"), new Response(null, { status: 200 })],
  });
  d.store.rows.set(USER.id, { appleSub: USER.appleSub!, refreshToken: "refresh-1" });

  const res = await handleRequest(post({ action: "revoke" }), d.deps);
  assertEquals(await res.json(), { revoked: true });
  assertEquals(d.calls.length, 2);
});

Deno.test("revoke after two server errors returns 200 and logs", async () => {
  const d = await deps({
    responses: [new Response("", { status: 503 }), new Response("", { status: 503 })],
  });
  d.store.rows.set(USER.id, { appleSub: USER.appleSub!, refreshToken: "refresh-1" });

  const res = await handleRequest(post({ action: "revoke" }), d.deps);
  assertEquals(res.status, 200);
  assertEquals((await res.json()).revoked, false);
  assertEquals(d.calls.length, 2);
  assertEquals(d.logs, ["apple_revoke_failed"]);
});

Deno.test("revoke without a stored token returns 200 and calls nothing", async () => {
  const d = await deps();
  const res = await handleRequest(post({ action: "revoke" }), d.deps);
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { revoked: false, reason: "no_token" });
  assertEquals(d.calls.length, 0);
});

Deno.test("revoke without secrets or with a store error returns 200", async () => {
  const noConfig = await deps({ config: null });
  noConfig.store.rows.set(USER.id, { appleSub: USER.appleSub!, refreshToken: "refresh-1" });
  const a = await handleRequest(post({ action: "revoke" }), noConfig.deps);
  assertEquals(a.status, 200);
  assertEquals((await a.json()).reason, "not_configured");

  const storeDown = await deps();
  storeDown.store.failGet = true;
  const b = await handleRequest(post({ action: "revoke" }), storeDown.deps);
  assertEquals(b.status, 200);
  assertEquals((await b.json()).reason, "store_error");
  assertEquals(storeDown.calls.length, 0);
});
