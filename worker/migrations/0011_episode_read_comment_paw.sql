-- 段階3.5: エピソードの既読（＝聴き終えた）・コメント・rururu への paw（2026-11-29・設計: jinsei vault hestia/projects/RSSフィーダー設計.md「段階3.5」）
--   read_at: 聴き終えた時刻（最初に聴き終えた時刻を残す。POST /api/episodes/:id/read・DELETE で NULL へ）
--   comment・comment_updated_at: 回ごとの自分だけのメモ（PUT /api/episodes/:id/comment・空文字で消す）
-- 列の名前と意味は items と同じ。episodes は今までどおり 90 日の掃除の対象外。
ALTER TABLE episodes ADD COLUMN read_at TEXT;
ALTER TABLE episodes ADD COLUMN comment TEXT;
ALTER TABLE episodes ADD COLUMN comment_updated_at TEXT;
-- コメントのある回の一覧（新しい順・GET /api/episodes?commented=1）
CREATE INDEX episodes_commented ON episodes (sort_at DESC, id DESC) WHERE comment IS NOT NULL;

-- 回の paw キュー。paw_queue（記事）とは別の表にする:
--   paw_queue.item_id は items(id) の主キー兼外部キーで、episodes の id は 0006 以降 items と別に増えるため同じ数になりうる。
--   本番の paw_queue を作り直さずに済むよう、列は paw_queue と同じにそろえた別表にする。
-- GET /api/paw_queue は両方を同じ形で返し、sent／skip も同じ口（/api/paw_queue/:item_id/...）で受ける。
--   :item_id は記事なら items.id、回なら 1000000000000 + episodes.id（podcast.ts の EPISODE_PAW_KEY_OFFSET）
-- 積むのは rururu_paw=1 の番組の回が「未聴→聴き終えた」になったときだけ。聴き終えたを戻したら未送信の行を外す（送った控えは残す）
CREATE TABLE episode_paw_queue (
  episode_id     INTEGER PRIMARY KEY REFERENCES episodes (id) ON DELETE CASCADE,
  queued_at      TEXT NOT NULL,
  sent_at        TEXT,
  error          TEXT,
  rururu_item_id INTEGER,
  skipped_at     TEXT,
  skip_reason    TEXT
);
CREATE INDEX episode_paw_queue_pending ON episode_paw_queue (sent_at, skipped_at, queued_at);
