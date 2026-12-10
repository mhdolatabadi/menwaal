CREATE TABLE google_event_links (
 native_event_id text PRIMARY KEY REFERENCES native_calendar_events(id) ON DELETE CASCADE,
 calendar_id text NOT NULL REFERENCES connected_calendars(id) ON DELETE CASCADE,
 event_version bigint NOT NULL,
 etag text NOT NULL
);
