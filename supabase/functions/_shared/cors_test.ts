import { assert, assertEquals } from "jsr:@std/assert@1";
import { buildCorsHeaders, isLoopbackOrigin, isOriginAllowed, parseAllowedOrigins } from "./cors.ts";

const none = new Set<string>();

Deno.test("parseAllowedOrigins trims, drops empties and trailing slashes", () => {
  assertEquals(
    [...parseAllowedOrigins(" https://a.example , ,https://b.example/ ")],
    ["https://a.example", "https://b.example"],
  );
  assertEquals(parseAllowedOrigins("").size, 0);
});

Deno.test("no Origin header (native app) is always allowed, with no CORS headers", () => {
  assert(isOriginAllowed(null, none));
  assert(isOriginAllowed(null, parseAllowedOrigins("https://a.example")));
  assertEquals(buildCorsHeaders(null, none), {});
});

Deno.test("empty allowlist refuses a third-party site (was: reflected)", () => {
  assertEquals(isOriginAllowed("https://evil.example", none), false);
  assertEquals(buildCorsHeaders("https://evil.example", none), {});
});

Deno.test("empty allowlist allows loopback origins for local web dev", () => {
  for (const o of ["http://localhost:5000", "http://127.0.0.1:8080", "http://[::1]:3000", "http://localhost"]) {
    assert(isOriginAllowed(o, none), o);
    assertEquals(buildCorsHeaders(o, none)["Access-Control-Allow-Origin"], o);
  }
});

Deno.test("loopback lookalikes are not loopback", () => {
  for (
    const o of [
      "http://localhost.evil.example",
      "http://evil.example?localhost",
      "http://user@localhost:5000",
      "http://localhost:5000/path",
      "file://localhost",
      "null",
      "",
    ]
  ) {
    assertEquals(isLoopbackOrigin(o), false, o);
  }
});

Deno.test("set allowlist is an exact match and turns off the loopback default", () => {
  const allowed = parseAllowedOrigins("https://app.example");
  assert(isOriginAllowed("https://app.example", allowed));
  assertEquals(isOriginAllowed("https://app.example.evil", allowed), false);
  assertEquals(isOriginAllowed("http://app.example", allowed), false);
  assertEquals(isOriginAllowed("http://localhost:5000", allowed), false);
  const h = buildCorsHeaders("https://app.example", allowed);
  assertEquals(h["Access-Control-Allow-Origin"], "https://app.example");
  assertEquals(h["Vary"], "Origin");
});
