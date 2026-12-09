import { assert, assertEquals, assertThrows } from "jsr:@std/assert@1";

import {
  APPLE_AUDIENCE,
  appleConfigFromEnv,
  base64UrlDecode,
  base64UrlEncode,
  buildClientSecret,
  CLIENT_SECRET_TTL_SECONDS,
  decodeJwtPayload,
  pemToDer,
} from "./client_secret.ts";
import { makeTestKey } from "./test_key.ts";

function decodeSegment(segment: string): Record<string, unknown> {
  return JSON.parse(new TextDecoder().decode(base64UrlDecode(segment)));
}

Deno.test("client secret has the header and claims that Apple wants", async () => {
  const { pem } = await makeTestKey();
  const now = 1_765_000_000;
  const jwt = await buildClientSecret(
    { teamId: "W27R4MDT29", keyId: "ABC123DEFG", clientId: "com.wintheyear.app", privateKeyP8: pem },
    now,
  );
  const [h, p, s] = jwt.split(".");
  assertEquals(decodeSegment(h), { alg: "ES256", kid: "ABC123DEFG", typ: "JWT" });
  assertEquals(decodeSegment(p), {
    iss: "W27R4MDT29",
    iat: now,
    exp: now + CLIENT_SECRET_TTL_SECONDS,
    aud: APPLE_AUDIENCE,
    sub: "com.wintheyear.app",
  });
  // ES256 in JWS is r || s: 64 bytes, not DER.
  assertEquals(base64UrlDecode(s).length, 64);
  assert(!/[+/=]/.test(jwt), "the JWT is base64url without padding");
});

Deno.test("client secret signature verifies with the public key", async () => {
  const { pem, publicKey } = await makeTestKey();
  const jwt = await buildClientSecret(
    { teamId: "T", keyId: "K", clientId: "com.wintheyear.app", privateKeyP8: pem },
    1_765_000_000,
  );
  const [h, p, s] = jwt.split(".");
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    publicKey,
    base64UrlDecode(s),
    new TextEncoder().encode(`${h}.${p}`),
  );
  assert(ok);
});

Deno.test("a key with escaped line breaks (from a secret store) also works", async () => {
  const { pem, publicKey } = await makeTestKey();
  const escaped = pem.replace(/\n/g, "\\n");
  const jwt = await buildClientSecret(
    { teamId: "T", keyId: "K", clientId: "c", privateKeyP8: escaped },
    1,
  );
  const [h, p, s] = jwt.split(".");
  assert(
    await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      publicKey,
      base64UrlDecode(s),
      new TextEncoder().encode(`${h}.${p}`),
    ),
  );
  assertEquals(pemToDer(escaped), pemToDer(pem));
});

Deno.test("an empty key throws", () => {
  assertThrows(() => pemToDer("-----BEGIN PRIVATE KEY-----\n-----END PRIVATE KEY-----"));
});

Deno.test("config from env: all values present, default client id", () => {
  const env: Record<string, string> = {
    APPLE_TEAM_ID: "W27R4MDT29",
    APPLE_SIWA_KEY_ID: "KEY",
    APPLE_SIWA_PRIVATE_KEY_P8: "pem",
  };
  assertEquals(appleConfigFromEnv((n) => env[n]), {
    teamId: "W27R4MDT29",
    keyId: "KEY",
    clientId: "com.wintheyear.app",
    privateKeyP8: "pem",
  });
});

Deno.test("config from env: a missing secret gives null", () => {
  assertEquals(appleConfigFromEnv((n) => (n === "APPLE_TEAM_ID" ? "T" : undefined)), null);
});

Deno.test("decodeJwtPayload reads the payload and rejects bad input", () => {
  const payload = base64UrlEncode(new TextEncoder().encode(JSON.stringify({ sub: "001.abc" })));
  assertEquals(decodeJwtPayload(`x.${payload}.y`), { sub: "001.abc" });
  assertEquals(decodeJwtPayload("not-a-jwt"), null);
  assertEquals(decodeJwtPayload("a.!!!.c"), null);
});
