import { assert, assertEquals } from "jsr:@std/assert@1";
import { requireServiceRoleAuth, timingSafeEqual } from "./service_auth.ts";

function req(auth?: string): Request {
  const headers = new Headers();
  if (auth !== undefined) headers.set("Authorization", auth);
  return new Request("http://localhost/fn", { method: "POST", headers });
}

Deno.test("timingSafeEqual matches plain equality", () => {
  assert(timingSafeEqual("", ""));
  assert(timingSafeEqual("abc", "abc"));
  assertEquals(timingSafeEqual("abc", "abd"), false);
  assertEquals(timingSafeEqual("abc", "ab"), false);
  assertEquals(timingSafeEqual("ab", "abc"), false);
  assertEquals(timingSafeEqual("é", "e"), false);
});

Deno.test("requireServiceRoleAuth accepts only the exact bearer key", () => {
  const key = "service-key-123";
  assert(requireServiceRoleAuth(req(`Bearer ${key}`), key));
  assert(requireServiceRoleAuth(req(`bearer   ${key}  `), key));
  assertEquals(requireServiceRoleAuth(req(), key), false);
  assertEquals(requireServiceRoleAuth(req(key), key), false);
  assertEquals(requireServiceRoleAuth(req("Bearer "), key), false);
  assertEquals(requireServiceRoleAuth(req(`Bearer ${key}x`), key), false);
  assertEquals(requireServiceRoleAuth(req("Bearer anon-key"), key), false);
});

Deno.test("an unset service role key refuses every call", () => {
  assertEquals(requireServiceRoleAuth(req("Bearer "), ""), false);
  assertEquals(requireServiceRoleAuth(req("Bearer x"), ""), false);
});
