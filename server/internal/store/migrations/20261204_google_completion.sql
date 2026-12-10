CREATE TABLE google_calendar_completions (
 code_hash text PRIMARY KEY,
 owner_id text NOT NULL REFERENCES users(id) ON DELETE CASCADE,
 epoch bigint NOT NULL,
 connection_id text NOT NULL,
 credentials bytea NOT NULL,
 expires_at timestamptz NOT NULL DEFAULT now() + interval '10 minutes'
);
CREATE INDEX google_calendar_completions_owner ON google_calendar_completions(owner_id);
