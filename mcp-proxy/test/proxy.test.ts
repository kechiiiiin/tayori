import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { type Env } from "../src/index.ts";

type Seen = { url: string; method: string; auth: string | null; body: string };

function setup() {
  const seen: Seen[] = [];
  const env = {
    TAYORI: {
      async fetch(req: Request) {
        seen.push({
          url: req.url,
          method: req.method,
          auth: req.headers.get("authorization"),
          body: await req.text(),
        });
        return new Response("from-tayori", { status: 200 });
      },
    },
  } as unknown as Env;
  return { seen, env };
}

test("許可パスは tayori の URL へ、Authorization と本文つきで渡る", async () => {
  const { seen, env } = setup();
  const res = await worker.fetch(
    new Request("https://tayori-mcp.example.workers.dev/mcp?x=1", {
      method: "POST",
      headers: { authorization: "Bearer dummy-token", "content-type": "application/json" },
      body: '{"jsonrpc":"2.0"}',
    }),
    env,
  );
  assert.equal(res.status, 200);
  assert.equal(await res.text(), "from-tayori");
  assert.equal(seen.length, 1);
  assert.equal(seen[0]!.url, "https://tayori.kechiiiiin.com/mcp?x=1");
  assert.equal(seen[0]!.method, "POST");
  assert.equal(seen[0]!.auth, "Bearer dummy-token");
  assert.equal(seen[0]!.body, '{"jsonrpc":"2.0"}');
});

for (const p of [
  "/.well-known/oauth-protected-resource",
  "/.well-known/oauth-protected-resource/mcp",
  "/.well-known/oauth-authorization-server",
  "/.well-known/oauth-authorization-server/mcp",
  "/.well-known/openid-configuration",
]) {
  test(`許可: ${p}`, async () => {
    const { seen, env } = setup();
    const res = await worker.fetch(new Request("https://x.workers.dev" + p), env);
    assert.equal(res.status, 200);
    assert.equal(seen[0]!.url, "https://tayori.kechiiiiin.com" + p);
  });
}

for (const p of [
  "/api/social/posts",
  "/",
  "/mcpx",
  "/mcp/",
  "/.well-known/other",
  "/.well-known/oauth-protected-resourcex",
  "/.well-known/openid-configuration/x",
]) {
  test(`不許可は 404 で tayori を呼ばない: ${p}`, async () => {
    const { seen, env } = setup();
    const res = await worker.fetch(new Request("https://x.workers.dev" + p), env);
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "not_found" });
    assert.equal(seen.length, 0);
  });
}
