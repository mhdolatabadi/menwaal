ALTER TABLE native_calendar_events
  ADD COLUMN repeat_until DATE,
  ADD COLUMN repeat_weekdays INTEGER NOT NULL DEFAULT 0 CHECK (repeat_weekdays BETWEEN 0 AND 127);
