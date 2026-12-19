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

for (const name of ["social_push", "remote_focus_push", "clown_photo_expiry"]) {
  Deno.test(name + " rejects an ordinary bearer token before doing any work", async () => {
    // Capture the actual entry point without binding a port.
    const serve = Deno.serve;
    const url = Deno.env.get("SUPABASE_URL");
    const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    let handle: (r: Request) => Promise<Response>;
    try {
      Deno.env.set("SUPABASE_URL", "http://localhost");
      Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service");
      Object.assign(Deno, { serve: (handler: typeof handle) => { handle = handler; } });
      await import(`../${name}/index.ts`);
      assertEquals((await handle!(req("Bearer user"))).status, 401);
    } finally {
      Deno.serve = serve;
      for (const [k, old] of [["SUPABASE_URL", url], ["SUPABASE_SERVICE_ROLE_KEY", key]] as const) {
        if (old === undefined) Deno.env.delete(k);
        else Deno.env.set(k, old);
      }
    }
  });
}
