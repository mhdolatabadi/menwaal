CREATE TABLE calendar_feeds (
 id TEXT PRIMARY KEY,
 owner_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
 title TEXT NOT NULL CHECK (char_length(title) BETWEEN 1 AND 100),
 token_hash BYTEA NOT NULL UNIQUE,
 last_push_at TIMESTAMPTZ,
 created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX calendar_feeds_owner ON calendar_feeds(owner_id);
CREATE TABLE calendar_feed_events (
 feed_id TEXT NOT NULL REFERENCES calendar_feeds(id) ON DELETE CASCADE,
 event_key TEXT NOT NULL CHECK (char_length(event_key) BETWEEN 1 AND 256),
 title TEXT NOT NULL DEFAULT '' CHECK (char_length(title) <= 200),
 start_at TIMESTAMPTZ,
 end_at TIMESTAMPTZ,
 start_date DATE,
 end_date DATE,
 PRIMARY KEY (feed_id, event_key),
 CHECK (
  (start_at IS NOT NULL AND end_at IS NOT NULL AND start_date IS NULL AND end_date IS NULL
   AND end_at > start_at AND end_at <= start_at + interval '31 days')
  OR
  (start_at IS NULL AND end_at IS NULL AND start_date IS NOT NULL AND end_date IS NOT NULL
   AND end_date > start_date AND end_date <= start_date + 31)
 )
);
CREATE INDEX calendar_feed_events_timed ON calendar_feed_events(feed_id, start_at, end_at) WHERE start_at IS NOT NULL;
CREATE INDEX calendar_feed_events_dated ON calendar_feed_events(feed_id, start_date, end_date) WHERE start_date IS NOT NULL;
