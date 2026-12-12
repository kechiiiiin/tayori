// 段階4.5: 訳・種別・タグ・理由と、評価（social_feedback）。設計の受け入れ条件 1〜6
import { test } from "node:test";
import assert from "node:assert/strict";
import { setup } from "./helpers.ts";
import { purgeOld } from "../src/store.ts";

function post(n: number, o: Record<string, unknown> = {}) {
  return {
    platform: "x",
    post_id: `18630000000000000${n}`,
    url: `https://x.com/someone/status/18630000000000000${n}`,
    author_handle: "someone",
    text: `  Hello ${n}\n  🙂 `,
    posted_at: `2026-12-0${n}T09:30:00Z`,
    ...o,
  };
}

async function mcp(s: ReturnType<typeof setup>, name: string, args: unknown) {
  const res = await s.request("POST", "/api/mcp", { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } }, "ok.jwt", {
    Accept: "application/json, text/event-stream",
  });
  const j = (await res.json()) as any;
  return { isError: j.result.isError as boolean, body: JSON.parse(j.result.content[0].text) };
}

// 1. 新しい項目なしの呼び出しがそのまま通り、新しい項目は空
test("新しい項目なし（今の Grok Bot の形）はそのまま通り、新しい項目は空", async () => {
  const s = setup({ now: "2026-12-12T03:00:00Z" });
  const r = await mcp(s, "add_posts", { posts: [post(1)] });
  assert.equal(r.isError, false);
  assert.deepEqual(r.body, { inserted: 1, skipped: 0, rejected: [] });
  const p = (await s.call("GET", "/api/social/posts")).json.posts[0];
  assert.equal(p.text_ja, null);
  assert.equal(p.kind, null);
  assert.deepEqual(p.tags, []);
  assert.equal(p.pick_reason, null);
  assert.equal(p.rating, null);
  assert.equal(p.note, null);
  assert.equal(p.text, post(1).text);
});

// 2. 新しい項目つきで入り、読み戻せる
test("新しい項目つきで入り、読み戻せる（text は1字違わず・tags は整える）", async () => {
  const s = setup({ now: "2026-12-12T03:00:00Z" });
  const r = await s.call("POST", "/api/social/posts", [
    post(1, { text_ja: "こんにちは\n  1", kind: "article", tags: [" AI ", "", "AI", "iOS", "AI "], pick_reason: "新しい API の話" }),
    post(2, { text_ja: null, kind: null, tags: null, pick_reason: null }),
  ]);
  assert.deepEqual(r.json, { inserted: 2, skipped: 0, rejected: [] });
  const list = (await s.call("GET", "/api/social/posts")).json.posts;
  const p = list.find((x: any) => x.post_id.endsWith("1"));
  assert.equal(p.text, post(1).text);
  assert.equal(p.text_ja, "こんにちは\n  1");
  assert.equal(p.kind, "article");
  assert.deepEqual(p.tags, ["AI", "iOS"]);
  assert.equal(p.pick_reason, "新しい API の話");
  // 重複は飛ばすだけ（後から項目を埋めない）
  const again = await s.call("POST", "/api/social/posts", [post(2, { text_ja: "あとから", kind: "post", tags: ["x"] })]);
  assert.deepEqual(again.json, { inserted: 0, skipped: 1, rejected: [] });
  const p2 = (await s.call("GET", "/api/social/posts")).json.posts.find((x: any) => x.post_id.endsWith("2"));
  assert.equal(p2.text_ja, null);
  assert.deepEqual(p2.tags, []);
});

// 3. 型・長さの違う行は理由つき rejected・ほかの行は入る
test("型・長さの違う行は理由つきで rejected・ほかの行は入る", async () => {
  const s = setup();
  const r = await mcp(s, "add_posts", {
    posts: [
      post(1),
      post(2, { text_ja: 5 }),
      post(3, { text_ja: "あ".repeat(10001) }),
      post(4, { kind: "video" }),
      post(5, { tags: "ai" }),
      post(6, { tags: Array.from({ length: 11 }, (_, i) => `t${i}`) }),
      post(7, { tags: ["あ".repeat(31)] }),
      post(8, { tags: [1] }),
      post(9, { pick_reason: "あ".repeat(201) }),
    ],
  });
  assert.equal(r.isError, true);
  assert.equal(r.body.inserted, 1);
  assert.deepEqual(r.body.rejected.map((x: any) => x.index), [1, 2, 3, 4, 5, 6, 7, 8]);
  assert.match(r.body.rejected[0].reason, /text_ja/);
  assert.match(r.body.rejected[2].reason, /kind/);
  assert.match(r.body.rejected[3].reason, /tags/);
  assert.match(r.body.rejected[7].reason, /pick_reason/);
  // 境界: 10 個・30 字・10000 字・200 字は通る
  const ok = await mcp(s, "add_posts", {
    posts: [post(1, { post_id: "ok1", url: "https://x.com/a/status/1", text_ja: "あ".repeat(10000), tags: Array.from({ length: 10 }, (_, i) => `${i}`.padEnd(30, "あ")), pick_reason: "あ".repeat(200) })],
  });
  assert.deepEqual(ok.body, { inserted: 1, skipped: 0, rejected: [] });
});

// 4. kind・tag の絞り込みと before の続き
test("kind・tag で絞り込み・before の続きが合っている・タグ一覧は多い順", async () => {
  const s = setup({ now: "2026-12-12T03:00:00Z" });
  await s.call("POST", "/api/social/posts", [
    post(1, { kind: "article", tags: ["AI", "iOS"] }),
    post(2, { kind: "post", tags: ["AI"] }),
    post(3, { kind: "article", tags: ["AI"] }),
    post(4, { kind: "post", tags: ["料理"] }),
    post(5, { tags: ["AI", "Swift"] }),
  ]);
  const ids = async (q: string) => ((await s.call("GET", `/api/social/posts?${q}`)).json.posts as any[]).map((p) => p.post_id.slice(-1));
  assert.deepEqual(await ids("kind=article"), ["3", "1"]);
  assert.deepEqual(await ids("kind=post"), ["4", "2"]);
  assert.deepEqual(await ids("tag=AI"), ["5", "3", "2", "1"]);
  assert.deepEqual(await ids("tag=AI&kind=article"), ["3", "1"]);
  assert.deepEqual(await ids("tag=" + encodeURIComponent("料理")), ["4"]);
  assert.deepEqual(await ids("tag=nothing"), []);
  // before の続き（絞り込みのまま）
  let r = (await s.call("GET", "/api/social/posts?tag=AI&limit=2")).json;
  assert.deepEqual(r.posts.map((p: any) => p.post_id.slice(-1)), ["5", "3"]);
  assert.ok(r.next);
  r = (await s.call("GET", `/api/social/posts?tag=AI&limit=2&before=${encodeURIComponent(r.next)}`)).json;
  assert.deepEqual(r.posts.map((p: any) => p.post_id.slice(-1)), ["2", "1"]);
  assert.equal(r.next, null);
  assert.equal((await s.call("GET", "/api/social/posts?kind=video")).status, 400);
  // タグ一覧
  const t = (await s.call("GET", "/api/social/tags?platform=x")).json;
  assert.deepEqual(t.tags, [
    { tag: "AI", count: 4 },
    { tag: "Swift", count: 1 },
    { tag: "iOS", count: 1 },
    { tag: "料理", count: 1 },
  ]);
  assert.equal((await s.call("GET", "/api/social/tags?platform=threads")).status, 400);
});

function idOf(s: ReturnType<typeof setup>, n: number): number {
  return s.count(`SELECT id AS n FROM social_posts WHERE post_id LIKE '%0000${n}'`);
}

// 5. 評価の付け・押し直し・解除・メモ・list_feedback
test("評価: 付け・押し直し・メモ・解除が効き、list_feedback に新しい順で出る", async () => {
  const s = setup({ now: "2026-12-12T03:00:00Z" });
  const added = await s.call("POST", "/api/social/posts", [post(1, { kind: "article", tags: ["AI"], pick_reason: "理由1" }), post(2), post(3, { platform: "instagram", post_id: "C1", url: "https://www.instagram.com/p/C1/" })]);
  assert.deepEqual(added.json, { inserted: 3, skipped: 0, rejected: [] });
  const id1 = idOf(s, 1);
  const id2 = idOf(s, 2);
  const id3 = s.count("SELECT id AS n FROM social_posts WHERE post_id = 'C1'");

  let r = await s.call("PUT", `/api/social/posts/${id1}/feedback`, { rating: "up" });
  assert.deepEqual(r.json, { rating: "up", note: null, rated_at: "2026-12-12T03:00:00.000Z" });
  s.clock.set("2026-12-12T04:00:00Z");
  r = await s.call("PUT", `/api/social/posts/${id2}/feedback`, { rating: "down", note: "宣伝" });
  assert.equal(r.json.note, "宣伝");
  s.clock.set("2026-12-12T05:00:00Z");
  r = await s.call("PUT", `/api/social/posts/${id3}/feedback`, { rating: "up" });
  // 押し直し（down→up）・メモは保つ
  s.clock.set("2026-12-12T06:00:00Z");
  r = await s.call("PUT", `/api/social/posts/${id2}/feedback`, { rating: "up" });
  assert.deepEqual(r.json, { rating: "up", note: "宣伝", rated_at: "2026-12-12T06:00:00.000Z" });
  // メモだけ更新・空文字はメモを消す
  r = await s.call("PUT", `/api/social/posts/${id2}/feedback`, { rating: "up", note: "  " });
  assert.equal(r.json.note, null);
  s.clock.set("2026-12-12T07:00:00Z");
  r = await s.call("PUT", `/api/social/posts/${id1}/feedback`, { rating: "up", note: "良い記事" });
  assert.equal(r.json.note, "良い記事");
  assert.equal(s.count("SELECT COUNT(*) AS n FROM social_feedback"), 3); // 1投稿1行

  // 一覧に rating・note
  const list = (await s.call("GET", "/api/social/posts?platform=x")).json.posts;
  const p1 = list.find((p: any) => p.id === id1);
  assert.equal(p1.rating, "up");
  assert.equal(p1.note, "良い記事");

  // list_feedback: 新しい順・写しを持つ
  let fb = (await mcp(s, "list_feedback", {})).body;
  assert.equal(fb.since, "2026-11-28T07:00:00.000Z"); // 省略は now（07:00）の14日前
  assert.deepEqual(fb.feedback.map((f: any) => f.post_id.slice(-2)), ["01", "02", "C1"]); // 評価や更新が新しい順（1: 最後にメモ→2→C1）
  assert.deepEqual(Object.keys(fb.feedback[0]).sort(), ["author_handle", "kind", "note", "pick_reason", "platform", "post_id", "rated_at", "rating", "tags", "url"]);
  assert.equal(fb.feedback[0].kind, "article");
  assert.deepEqual(fb.feedback[0].tags, ["AI"]);
  assert.equal(fb.feedback[0].pick_reason, "理由1");

  // platform・since
  fb = (await mcp(s, "list_feedback", { platform: "instagram" })).body;
  assert.deepEqual(fb.feedback.map((f: any) => f.post_id), ["C1"]);
  fb = (await mcp(s, "list_feedback", { since: "2026-12-12T05:30:00Z" })).body;
  assert.equal(fb.feedback.length, 2);
  assert.equal((await mcp(s, "list_feedback", { since: "2026-12-12" })).isError, true);
  assert.equal((await mcp(s, "list_feedback", { platform: "threads" })).isError, true);

  // 解除（メモごと消える）
  r = await s.call("PUT", `/api/social/posts/${id1}/feedback`, { rating: null });
  assert.deepEqual(r.json, { rating: null, note: null, rated_at: null });
  assert.equal(s.count("SELECT COUNT(*) AS n FROM social_feedback"), 2);
  assert.equal(((await s.call("GET", "/api/social/posts?platform=x")).json.posts.find((p: any) => p.id === id1)).rating, null);
});

test("評価の不正な入力は 400・無い投稿は 404・メモは200字まで・Access の内側", async () => {
  const s = setup();
  await s.call("POST", "/api/social/posts", [post(1)]);
  const id = idOf(s, 1);
  const put = (b: unknown, t: string | null = "ok.jwt") => s.call("PUT", `/api/social/posts/${id}/feedback`, b, t);
  assert.equal((await put({ rating: "meh" })).status, 400);
  assert.equal((await put({})).status, 400);
  assert.equal((await put({ rating: "up", note: 5 })).status, 400);
  assert.equal((await put({ rating: "up", note: "あ".repeat(201) })).status, 400);
  assert.equal((await put({ rating: "up", note: "あ".repeat(200) })).status, 200);
  assert.equal((await s.call("PUT", "/api/social/posts/99999/feedback", { rating: "up" })).status, 404);
  assert.equal((await put({ rating: "up" }, null)).status, 401);
  assert.equal((await put({ rating: "up" }, "other.jwt")).status, 403);
});

// 6. 投稿が掃除で消えても評価は残る
test("90日の掃除で投稿が消えても評価は list_feedback に残る", async () => {
  const s = setup({ now: "2026-12-12T03:00:00Z" });
  await s.call("POST", "/api/social/posts", [post(1, { tags: ["AI"], kind: "post" })]);
  const id = idOf(s, 1);
  await s.call("PUT", `/api/social/posts/${id}/feedback`, { rating: "down", note: "不要" });
  await s.call("POST", "/api/social/posts/read", { ids: [id] });
  s.clock.addDays(91);
  await purgeOld(s.db, s.clock.now());
  assert.equal(s.count("SELECT COUNT(*) AS n FROM social_posts"), 0);
  const fb = (await mcp(s, "list_feedback", { since: "2026-12-01T00:00:00Z" })).body;
  assert.equal(fb.feedback.length, 1);
  assert.equal(fb.feedback[0].rating, "down");
  assert.equal(fb.feedback[0].note, "不要");
  assert.deepEqual(fb.feedback[0].tags, ["AI"]);
  assert.equal(fb.feedback[0].url, post(1).url);
});

test("MCP の initialize と add_posts の説明に新しい項目と list_feedback が書いてある", async () => {
  const s = setup();
  const init = (await (await s.request("POST", "/api/mcp", { jsonrpc: "2.0", id: 1, method: "initialize", params: {} })).json()) as any;
  for (const w of ["text_ja", "tags", "pick_reason", "list_feedback"]) assert.ok(init.result.instructions.includes(w), w);
  const tl = (await (await s.request("POST", "/api/mcp", { jsonrpc: "2.0", id: 2, method: "tools/list" })).json()) as any;
  const add = tl.result.tools.find((t: any) => t.name === "add_posts");
  assert.ok(add.description.includes("list_feedback"));
  assert.ok(add.inputSchema.properties.posts.items.properties.text_ja);
});
