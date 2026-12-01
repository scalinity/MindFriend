function assert(condition: unknown, message = "assertion failed"): asserts condition {
  if (!condition) throw new Error(message);
}

type Handler = (req: Request) => Response | Promise<Response>;

Deno.test("track-coping-kit binds the verified user, validates input and surfaces database failures", async () => {
  const originalServe = Deno.serve;
  const originalFetch = globalThis.fetch;
  let handler: Handler | undefined;
  const rpcs: Array<{ name: string; body: Record<string, unknown> }> = [];
  const rpcCount = () => rpcs.length;
  let trackResult: { status: number; body: unknown } = { status: 200, body: { success: true } };
  Deno.env.set("SUPABASE_URL", "http://supabase.invalid");
  Deno.env.set("SUPABASE_ANON_KEY", "anon");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
  try {
    globalThis.fetch = (input: Request | URL | string, init?: RequestInit) => {
      const url = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
      const reply = (status: number, body: unknown) => Promise.resolve(new Response(JSON.stringify(body), {
        status, headers: { "Content-Type": "application/json" } }));
      if (url.pathname.endsWith("/auth/v1/user")) {
        return reply(200, { id: "17640000-0000-4000-8000-000000000001", aud: "authenticated" });
      }
      if (url.pathname.includes("/rest/v1/rpc/")) {
        const name = url.pathname.split("/").pop()!;
        rpcs.push({ name, body: JSON.parse(String(init?.body)) });
        return reply(trackResult.status, trackResult.body);
      }
      throw new Error("Unexpected request " + url.pathname);
    };
    Object.defineProperty(Deno, "serve", { configurable: true, value: (h: Handler) => { handler = h; } });
    await import("../functions/track-coping-kit/index.ts");
    assert(handler);
    const kit = "17640000-0000-4000-8000-0000000000b1";
    const call = (body: unknown, auth: string | null = "Bearer synthetic") => handler!(new Request("http://localhost/t", {
      method: "POST", headers: auth ? { Authorization: auth } : {}, body: JSON.stringify(body) }));

    assert((await call({ kit_id: kit, action: "start" }, null)).status === 401);
    assert((await handler(new Request("http://localhost/t"))).status === 405);
    assert((await call({ kit_id: kit })).status === 400);
    assert((await call({ kit_id: kit, action: "explode" })).status === 400);
    assert((await call({ kit_id: kit, action: "step_complete" })).status === 400);
    assert((await call({ kit_id: kit, action: "step_complete", step_index: -1 })).status === 400);
    assert((await call({ kit_id: "not-a-uuid", action: "start" })).status === 404);
    assert((await call({ kit_id: kit, action: "complete", feedback: { helpful: "yes" } })).status === 400);
    assert((await call({ kit_id: kit, action: "complete", progress_id: "nope" })).status === 400);
    assert((await call({ kit_id: kit, action: "complete", progress_id: 5 })).status === 400);
    assert(rpcCount() === 0, "invalid requests reached the database");

    // The owner is the verified user, never a body field.
    const run = "17640000-0000-4000-8000-0000000000c1";
    const res = await call({ kit_id: kit, action: "step_complete", step_index: 0, user_id: "attacker", progress_id: run, step_result: { a: 1 } });
    assert(res.status === 200);
    const track = rpcs.find((r) => r.name === "track_coping_kit")!;
    assert(track.body.p_user_id === "17640000-0000-4000-8000-000000000001");
    assert(track.body.p_step_index === 0 && track.body.p_kit_id === kit);
    assert(track.body.p_progress_id === run, "named run was not forwarded");
    assert(rpcCount() === 1, "extra database calls per request");
    await call({ kit_id: kit, action: "start" });
    assert(rpcs[1].body.p_progress_id === null);

    // Database refusals keep their status; database failures are not reported as success.
    trackResult = { status: 200, body: { error: "Premium kit - upgrade required", code: "PREMIUM_REQUIRED", http: 403 } };
    const denied = await call({ kit_id: kit, action: "start" });
    assert(denied.status === 403);
    const deniedBody = await denied.json();
    assert(deniedBody.code === "PREMIUM_REQUIRED" && deniedBody.http === undefined);
    trackResult = { status: 500, body: { code: "XX000", message: "boom" } };
    const failed = await call({ kit_id: kit, action: "complete" });
    assert(failed.status === 500 && (await failed.json()).success !== true);
  } finally {
    globalThis.fetch = originalFetch;
    Object.defineProperty(Deno, "serve", { configurable: true, value: originalServe });
  }
});
