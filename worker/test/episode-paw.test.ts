// 2026-11-29 段階3.5: 番組の聴き終えた回を rururu へ paw（記事と同じキュー・同じ口）
import { test } from "node:test";
import assert from "node:assert/strict";
import { setup, fixture, podcastWith } from "./helpers.ts";
import { EPISODE_PAW_KEY_OFFSET } from "../src/store.ts";

const FEED = "https://pod.example/feed";

async function world() {
  const s = setup();
  s.web.set("https://anikuma.example/feed", { body: fixture("rss2.xml") });
  const feed = (await s.call("POST", "/api/feeds", { url: "https://anikuma.example/feed" })).json.feed;
  const items = (await s.call("GET", "/api/items")).json.items as any[];
  s.web.set(FEED, { body: podcastWith(3).replace(/<guid>e-(\d)<\/guid>/g, "<guid>e-$1</guid><link>https://pod.example/ep/$1</link>") });
  const show = (await s.call("POST", "/api/podcasts", { url: FEED })).json.podcast;
  const eps = (await s.call("GET", `/api/podcasts/${show.id}/episodes`)).json.episodes as any[];
  return { s, feed, items, show, eps };
}

test("オンの番組の回を聴き終えると積まれる。記事と同じ形で一緒に出る（鍵は 1兆 + 回の id）・コメントは送る時点のもの", async () => {
  const { s, feed, items, show, eps } = await world();
  await s.call("PATCH", `/api/feeds/${feed.id}`, { rururu_paw: true });
  await s.call("PATCH", `/api/feeds/${show.id}`, { rururu_paw: true });
  await s.call("POST", `/api/items/${items[0].id}/read`);
  s.clock.addDays(1);
  await s.call("PUT", `/api/episodes/${eps[0].id}/comment`, { comment: "よかった" });
  await s.call("POST", `/api/episodes/${eps[0].id}/read`);
  await s.call("POST", `/api/episodes/${eps[0].id}/read`); // 二度目は積まない
  const q = (await s.call("GET", "/api/paw_queue")).json.queue;
  assert.equal(q.length, 2);
  assert.deepEqual(Object.keys(q[1]).sort(), Object.keys(q[0]).sort(), "記事と回は同じ形");
  assert.equal(q[0].kind, "article");
  assert.equal(q[1].kind, "episode");
  assert.equal(q[1].item_id, EPISODE_PAW_KEY_OFFSET + eps[0].id);
  assert.equal(q[1].episode_id, eps[0].id);
  assert.equal(q[1].url, "https://pod.example/ep/3");
  assert.equal(q[1].title, "第3回");
  assert.equal(q[1].feed_id, show.id);
  assert.equal(q[1].feed_title, "長寿番組");
  assert.equal(q[1].feed_url, FEED);
  assert.equal(q[1].site_url, "https://pod.example/");
  assert.equal(q[1].comment, "よかった");
  assert.equal(q[1].queued_at, "2026-11-19T03:00:00.000Z");
  assert.equal(q[1].read_at, "2026-11-19T03:00:00.000Z");
  await s.call("PUT", `/api/episodes/${eps[0].id}/comment`, { comment: "書き直した" });
  assert.equal((await s.call("GET", "/api/paw_queue")).json.queue[1].comment, "書き直した");
  assert.equal(s.count("SELECT COUNT(*) AS n FROM paw_queue"), 1, "記事の表に回は入らない");
});

test("聴き終えたを戻すと外れる。オフの番組は積まれない・オンにしても過去は遡らない・オフにすると未送信は外れる", async () => {
  const { s, show, eps } = await world();
  await s.call("POST", `/api/episodes/${eps[2].id}/read`); // オフのうちに聴いた
  await s.call("PATCH", `/api/feeds/${show.id}`, { rururu_paw: true });
  assert.equal((await s.call("GET", "/api/paw_queue")).json.queue.length, 0);
  await s.call("POST", `/api/episodes/${eps[2].id}/read`); // もう聴き終えている → 積まない
  assert.equal((await s.call("GET", "/api/paw_queue")).json.queue.length, 0);
  await s.call("POST", `/api/episodes/${eps[0].id}/read`);
  await s.call("POST", `/api/episodes/${eps[1].id}/read`);
  assert.equal((await s.call("GET", "/api/paw_queue")).json.queue.length, 2);
  await s.call("DELETE", `/api/episodes/${eps[0].id}/read`);
  assert.deepEqual((await s.call("GET", "/api/paw_queue")).json.queue.map((x: any) => x.episode_id), [eps[1].id]);
  await s.call("PATCH", `/api/feeds/${show.id}`, { rururu_paw: false });
  assert.equal((await s.call("GET", "/api/paw_queue")).json.queue.length, 0);
  assert.equal(s.count("SELECT COUNT(*) AS n FROM episode_paw_queue"), 0);
});

test("sent／skip は記事と同じ口で回にも効く。送った控えは残り、聴き直しても積み直さない。番組を外すと消える", async () => {
  const { s, feed, items, show, eps } = await world();
  await s.call("PATCH", `/api/feeds/${feed.id}`, { rururu_paw: true });
  await s.call("PATCH", `/api/feeds/${show.id}`, { rururu_paw: true });
  await s.call("POST", `/api/items/${items[0].id}/read`);
  await s.call("POST", `/api/episodes/${eps[0].id}/read`);
  await s.call("POST", `/api/episodes/${eps[1].id}/read`);
  const k0 = EPISODE_PAW_KEY_OFFSET + eps[0].id;
  const k1 = EPISODE_PAW_KEY_OFFSET + eps[1].id;
  assert.equal((await s.call("POST", `/api/paw_queue/${k0}/sent`, { rururu_item_id: 777 })).status, 200);
  assert.equal((await s.call("POST", `/api/paw_queue/${k0}/sent`, { rururu_item_id: 777 })).status, 409);
  assert.equal((await s.call("POST", `/api/paw_queue/${k1}/skip`, { reason: "not_in_rururu" })).status, 200);
  assert.equal((await s.call("POST", `/api/paw_queue/${EPISODE_PAW_KEY_OFFSET + 99999}/sent`, { rururu_item_id: 1 })).status, 404);
  assert.deepEqual((await s.call("GET", "/api/paw_queue")).json.queue.map((x: any) => x.item_id), [items[0].id]);
  // 記事の口は今までどおり（回の鍵と取り違えない）
  assert.equal((await s.call("POST", `/api/paw_queue/${items[0].id}/sent`, { rururu_item_id: 5 })).status, 200);
  const row = (id: number) => ({ ...(s.raw.prepare("SELECT rururu_item_id, sent_at IS NOT NULL AS sent, skip_reason FROM episode_paw_queue WHERE episode_id = ?").get(id) as object) });
  assert.deepEqual(row(eps[0].id), { rururu_item_id: 777, sent: 1, skip_reason: null });
  assert.deepEqual(row(eps[1].id), { rururu_item_id: null, sent: 0, skip_reason: "not_in_rururu" });
  // 送った回は戻して聴き直しても積み直さない
  await s.call("DELETE", `/api/episodes/${eps[0].id}/read`);
  await s.call("POST", `/api/episodes/${eps[0].id}/read`);
  assert.equal((await s.call("GET", "/api/paw_queue")).json.queue.length, 0);
  // 番組を外すと回のキューも消える
  assert.equal((await s.call("DELETE", `/api/podcasts/${show.id}`)).status, 200);
  assert.equal(s.count("SELECT COUNT(*) AS n FROM episode_paw_queue"), 0);
});
