-- 段階4.5: Grok Bot の投稿の閲覧と収集精度のフィードバック（設計: jinsei vault hestia/projects/RSSフィーダー設計.md「段階4.5」）
--   social_posts に任意の項目（訳・種別・タグ・拾った理由）を足す。既存行は NULL／[]
--   social_feedback: 投稿ごとの評価（1投稿1行・最新だけ）。投稿が 90 日で消えても残すため、評価時点の写しを持つ
ALTER TABLE social_posts ADD COLUMN text_ja TEXT;
ALTER TABLE social_posts ADD COLUMN kind TEXT CHECK (kind IN ('post', 'article'));
ALTER TABLE social_posts ADD COLUMN tags TEXT NOT NULL DEFAULT '[]';
ALTER TABLE social_posts ADD COLUMN pick_reason TEXT;

CREATE TABLE social_feedback (
  platform TEXT NOT NULL,
  post_id TEXT NOT NULL,
  author_handle TEXT NOT NULL,
  url TEXT NOT NULL,
  kind TEXT,
  tags TEXT NOT NULL DEFAULT '[]',
  pick_reason TEXT,
  rating TEXT NOT NULL CHECK (rating IN ('up', 'down')),
  note TEXT,
  rated_at TEXT NOT NULL,
  PRIMARY KEY (platform, post_id)
);
CREATE INDEX social_feedback_rated ON social_feedback (rated_at DESC);
