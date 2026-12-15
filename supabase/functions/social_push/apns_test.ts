import { assertEquals } from "jsr:@std/assert@1";
import {
  type ApnsAttempt,
  type ApnsEnvironment,
  apnsHost,
  apnsReason,
  firstEnvironment,
  isBadDeviceToken,
  otherEnvironment,
  parseUseSandbox,
  sendWithFallback,
} from "../_shared/apns.ts";

Deno.test("APNS_USE_SANDBOX defaults to production", () => {
  assertEquals(parseUseSandbox(undefined), false);
  assertEquals(parseUseSandbox(null), false);
  assertEquals(parseUseSandbox(""), false);
  assertEquals(parseUseSandbox("false"), false);
  assertEquals(parseUseSandbox("1"), false);
  assertEquals(parseUseSandbox(" TRUE "), true);
  assertEquals(parseUseSandbox("true"), true);
});

Deno.test("hosts", () => {
  assertEquals(apnsHost("production"), "https://api.push.apple.com");
  assertEquals(apnsHost("development"), "https://api.sandbox.push.apple.com");
  assertEquals(otherEnvironment("production"), "development");
  assertEquals(otherEnvironment("development"), "production");
});

Deno.test("the device environment wins over APNS_USE_SANDBOX", () => {
  assertEquals(firstEnvironment("development", false), "development");
  assertEquals(firstEnvironment("production", true), "production");
  assertEquals(firstEnvironment(null, false), "production");
  assertEquals(firstEnvironment(undefined, true), "development");
  assertEquals(firstEnvironment("sandbox", false), "production");
});

Deno.test("apnsReason reads the reason of an error body", () => {
  assertEquals(apnsReason('{"reason":"BadDeviceToken"}'), "BadDeviceToken");
  assertEquals(apnsReason(""), null);
  assertEquals(apnsReason("not json"), null);
  assertEquals(apnsReason('{"other":1}'), null);
  assertEquals(isBadDeviceToken(400, "BadDeviceToken"), true);
  assertEquals(isBadDeviceToken(400, "BadTopic"), false);
  assertEquals(isBadDeviceToken(410, "BadDeviceToken"), false);
});

function fakeSend(answers: Partial<Record<ApnsEnvironment, ApnsAttempt>>) {
  const calls: ApnsEnvironment[] = [];
  const send = (env: ApnsEnvironment) => {
    calls.push(env);
    return Promise.resolve(answers[env] ?? { status: 200, reason: null });
  };
  return { calls, send };
}

Deno.test("no stored environment: production works, production is stored", async () => {
  const f = fakeSend({ production: { status: 200, reason: null } });
  const r = await sendWithFallback(null, false, f.send);
  assertEquals(f.calls, ["production"]);
  assertEquals(r.ok, true);
  assertEquals(r.retried, false);
  assertEquals(r.storeEnvironment, "production");
});

Deno.test("no stored environment: BadDeviceToken on production retries sandbox once and stores it", async () => {
  const f = fakeSend({
    production: { status: 400, reason: "BadDeviceToken" },
    development: { status: 200, reason: null },
  });
  const r = await sendWithFallback(null, false, f.send);
  assertEquals(f.calls, ["production", "development"]);
  assertEquals(r.ok, true);
  assertEquals(r.retried, true);
  assertEquals(r.environment, "development");
  assertEquals(r.storeEnvironment, "development");
});

Deno.test("a wrong stored environment is corrected", async () => {
  const f = fakeSend({
    development: { status: 400, reason: "BadDeviceToken" },
    production: { status: 200, reason: null },
  });
  const r = await sendWithFallback("development", true, f.send);
  assertEquals(f.calls, ["development", "production"]);
  assertEquals(r.storeEnvironment, "production");
});

Deno.test("a correct stored environment is not written again", async () => {
  const f = fakeSend({ development: { status: 200, reason: null } });
  const r = await sendWithFallback("development", false, f.send);
  assertEquals(f.calls, ["development"]);
  assertEquals(r.storeEnvironment, null);
});

Deno.test("BadDeviceToken on both hosts: one retry only, nothing stored", async () => {
  const f = fakeSend({
    production: { status: 400, reason: "BadDeviceToken" },
    development: { status: 400, reason: "BadDeviceToken" },
  });
  const r = await sendWithFallback(null, false, f.send);
  assertEquals(f.calls, ["production", "development"]);
  assertEquals(r.ok, false);
  assertEquals(r.storeEnvironment, null);
});

Deno.test("other errors do not retry; 410 is unregistered", async () => {
  const f = fakeSend({ production: { status: 410, reason: "Unregistered" } });
  const r = await sendWithFallback("production", false, f.send);
  assertEquals(f.calls, ["production"]);
  assertEquals(r.unregistered, true);
  const g = fakeSend({ production: { status: 403, reason: "InvalidProviderToken" } });
  const r2 = await sendWithFallback(null, false, g.send);
  assertEquals(g.calls, ["production"]);
  assertEquals(r2.ok, false);
  assertEquals(r2.unregistered, false);
});
