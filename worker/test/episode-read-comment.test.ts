// 2026-11-29 段階3.5: エピソードの既読（＝聴き終えた）とコメント
import { test } from "node:test";
import assert from "node:assert/strict";
import { setup, podcastWith } from "./helpers.ts";

const FEED = "https://pod.example/feed";

async function withShow(n = 3) {
  const s = setup();
  s.web.set(FEED, { body: podcastWith(n) });
  const pid = (await s.call("POST", "/api/podcasts", { url: FEED })).json.podcast.id;
  const eps = (await s.call("GET", `/api/podcasts/${pid}/episodes`)).json.episodes;
  return { s, pid, eps };
}

test("一覧・詳細に read_at・comment・comment_updated_at が載る（最初は null）", async () => {
  const { s, pid, eps } = await withShow();
  for (const e of eps) assert.deepEqual([e.read_at, e.comment, e.comment_updated_at], [null, null, null]);
  const all = (await s.call("GET", "/api/episodes")).json.episodes;
  assert.ok(all.every((e: any) => "read_at" in e && "comment" in e && "comment_updated_at" in e));
  const after = (await s.call("GET", "/api/episodes?after_id=0")).json.episodes;
  assert.ok(after.every((e: any) => "read_at" in e && "comment" in e));
  const d = (await s.call("GET", `/api/episodes/${eps[0].id}`)).json.episode;
  assert.equal(d.read_at, null);
  assert.equal(d.comment, null);
  assert.ok(pid);
});

test("POST /read で聴き終えた・もう一度でも時刻は変えない・DELETE で外す・無い回は 404", async () => {
  const { s, pid, eps } = await withShow();
  const id = eps[1].id;
  const r1 = await s.call("POST", `/api/episodes/${id}/read`);
  assert.equal(r1.status, 200);
  assert.equal(r1.json.episode.id, id);
  assert.equal(r1.json.episode.read_at, "2026-11-18T03:00:00.000Z");
  s.clock.addDays(1);
  const r2 = await s.call("POST", `/api/episodes/${id}/read`);
  assert.equal(r2.json.episode.read_at, "2026-11-18T03:00:00.000Z", "もう聴き終えた回は時刻を変えない");
  const list = (await s.call("GET", `/api/podcasts/${pid}/episodes`)).json.episodes;
  assert.deepEqual(list.map((e: any) => e.read_at !== null), [false, true, false]);
  const r3 = await s.call("DELETE", `/api/episodes/${id}/read`);
  assert.equal(r3.status, 200);
  assert.equal(r3.json.episode.read_at, null);
  assert.equal(s.count("SELECT COUNT(*) AS n FROM episodes WHERE read_at IS NOT NULL"), 0);
  assert.equal((await s.call("POST", "/api/episodes/999999/read")).status, 404);
  assert.equal((await s.call("DELETE", "/api/episodes/999999/read")).status, 404);
  assert.equal((await s.call("POST", "/api/episodes/abc/read")).status, 404);
});

test("PUT /comment で書く・直す・空文字（空白だけ）で消す。既読とは別。不正は 400・無い回は 404", async () => {
  const { s, eps } = await withShow();
  const id = eps[0].id;
  const r1 = await s.call("PUT", `/api/episodes/${id}/comment`, { comment: "  よかった\r\n回  " });
  assert.equal(r1.status, 200);
  assert.equal(r1.json.episode.comment, "よかった\n回");
  assert.equal(r1.json.episode.comment_updated_at, "2026-11-18T03:00:00.000Z");
  assert.equal(r1.json.episode.read_at, null, "コメントしても既読にはならない");
  s.clock.addDays(1);
  const r2 = await s.call("PUT", `/api/episodes/${id}/comment`, { comment: "直した" });
  assert.equal(r2.json.episode.comment, "直した");
  assert.equal(r2.json.episode.comment_updated_at, "2026-11-19T03:00:00.000Z");
  const r3 = await s.call("PUT", `/api/episodes/${id}/comment`, { comment: "   " });
  assert.equal(r3.status, 200);
  assert.equal(r3.json.episode.comment, null);
  assert.equal(r3.json.episode.comment_updated_at, null);
  assert.equal((await s.call("PUT", `/api/episodes/${id}/comment`, { comment: 1 })).status, 400);
  assert.equal((await s.call("PUT", `/api/episodes/${id}/comment`, { comment: "あ".repeat(4001) })).status, 400);
  assert.equal((await s.call("PUT", `/api/episodes/${id}/comment`, {})).status, 400);
  assert.equal((await s.call("PUT", "/api/episodes/999999/comment", { comment: "x" })).status, 404);
  assert.equal((await s.call("PUT", "/api/episodes/abc/comment", { comment: "x" })).status, 404);
});

test("GET /api/episodes?commented=1 はコメントのある回だけを新しい順に（番組をまたいで・続きも引ける）", async () => {
  const { s, eps } = await withShow(5);
  const FEED2 = "https://pod2.example/feed";
  s.web.set(FEED2, { body: podcastWith(2, { prefix: "b", start: "2026-11-15T12:00:00Z", title: "別番組" }) });
  const p2 = (await s.call("POST", "/api/podcasts", { url: FEED2 })).json.podcast.id;
  const eps2 = (await s.call("GET", `/api/podcasts/${p2}/episodes`)).json.episodes;
  // 第5回(11/18)・第2回(11/15)・別番組の第2回(11/15 12:00)・第1回(11/14) にコメント。第4回は既読だけ
  for (const id of [eps[4].id, eps[0].id, eps2[0].id, eps[3].id]) await s.call("PUT", `/api/episodes/${id}/comment`, { comment: `c${id}` });
  await s.call("POST", `/api/episodes/${eps[1].id}/read`);
  const r = await s.call("GET", "/api/episodes?commented=1");
  assert.equal(r.status, 200);
  assert.deepEqual(r.json.episodes.map((e: any) => e.id), [eps[0].id, eps2[0].id, eps[3].id, eps[4].id]);
  assert.ok(r.json.episodes.every((e: any) => e.comment === `c${e.id}`));
  assert.equal(r.json.next, null);
  // 続き
  const p1 = await s.call("GET", "/api/episodes?commented=1&limit=2");
  assert.deepEqual(p1.json.episodes.map((e: any) => e.id), [eps[0].id, eps2[0].id]);
  const p2r = await s.call("GET", `/api/episodes?commented=1&limit=2&before=${encodeURIComponent(p1.json.next)}`);
  assert.deepEqual(p2r.json.episodes.map((e: any) => e.id), [eps[3].id, eps[4].id]);
  // 消すと外れる
  await s.call("PUT", `/api/episodes/${eps[0].id}/comment`, { comment: "" });
  assert.equal((await s.call("GET", "/api/episodes?commented=1")).json.episodes.length, 3);
  // commented=0・指定なしは全部
  assert.equal((await s.call("GET", "/api/episodes?commented=0")).json.episodes.length, 7);
  assert.equal((await s.call("GET", "/api/episodes?commented=x")).status, 400);
});

test("取り直しでも既読・コメントは消えない（既知の回を書き換えても列は残る）", async () => {
  const { s, pid, eps } = await withShow(3);
  await s.call("POST", `/api/episodes/${eps[0].id}/read`);
  await s.call("PUT", `/api/episodes/${eps[0].id}/comment`, { comment: "残る" });
  s.web.set(FEED, { body: podcastWith(4).replace("第3回", "第3回（改題）") });
  assert.equal((await s.call("POST", `/api/feeds/${pid}/refresh`)).status, 200);
  const e = (await s.call("GET", `/api/episodes/${eps[0].id}`)).json.episode;
  assert.equal(e.comment, "残る");
  assert.notEqual(e.read_at, null);
});

test("既読・コメントの口は認証つき", async () => {
  const { s, eps } = await withShow(1);
  const id = eps[0].id;
  for (const [m, p, b] of [
    ["POST", `/api/episodes/${id}/read`, undefined],
    ["DELETE", `/api/episodes/${id}/read`, undefined],
    ["PUT", `/api/episodes/${id}/comment`, { comment: "x" }],
    ["GET", "/api/episodes?commented=1", undefined],
  ] as const) {
    assert.equal((await s.call(m, p, b, null)).status, 401, `${m} ${p}`);
    assert.equal((await s.call(m, p, b, "other.jwt")).status, 403, `${m} ${p}`);
  }
  assert.equal(s.count("SELECT COUNT(*) AS n FROM episodes WHERE read_at IS NOT NULL OR comment IS NOT NULL"), 0);
});
