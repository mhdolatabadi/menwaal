package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	cal "github.com/mhdolatabadi/menwaal/server/internal/calendar"
)

func (s *Store) ReconcileGoogleEvent(ctx context.Context, c cal.Connection, calendarID, eventID string,
	reconcile func(cal.SyncEvent, string, cal.SyncBaseline) (cal.SyncFields, string, error)) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var version int64
		err := tx.QueryRow(ctx, `SELECT version FROM calendar_connections
			WHERE owner_id=$1 AND id=$2 AND status='connected' FOR SHARE`, c.Owner, c.ID).Scan(&version)
		if err != nil {
			return calendarErr(err)
		}
		if version != c.Version {
			return cal.ErrConflict
		}
		var providerCalendar string
		err = tx.QueryRow(ctx, `SELECT provider_id FROM connected_calendars
			WHERE connection_id=$1 AND id=$2 AND selected FOR SHARE`, c.ID, calendarID).Scan(&providerCalendar)
		if err != nil {
			return calendarErr(err)
		}
		event, err := scanEvent(tx.QueryRow(ctx, `SELECT `+eventColumns+` FROM native_calendar_events
			WHERE owner_id=$1 AND id=$2 AND deleted_at IS NULL FOR UPDATE`, c.Owner, eventID))
		if errors.Is(err, ErrEventNotFound) {
			return cal.ErrNotFound
		}
		if err != nil {
			return err
		}
		if event.RepeatUntil != nil {
			return cal.ErrInvalid
		}
		var baseline cal.SyncBaseline
		var linkedCalendar string
		err = tx.QueryRow(ctx, `SELECT calendar_id,event_version,etag FROM google_event_links
			WHERE native_event_id=$1`, eventID).Scan(&linkedCalendar, &baseline.Version, &baseline.ETag)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return err
		}
		if linkedCalendar != "" && linkedCalendar != calendarID {
			return cal.ErrSyncConflict
		}
		local := cal.SyncFields{Title: event.Title, TimeZone: event.TimeZone, Start: event.StartAt, End: event.EndAt}
		fields, tag, err := reconcile(cal.SyncEvent{SyncFields: local, Version: event.Version}, providerCalendar, baseline)
		if err != nil {
			return err
		}
		if fields.Title != local.Title || fields.TimeZone != local.TimeZone || !fields.Start.Equal(local.Start) || !fields.End.Equal(local.End) {
			start, end := fields.Start.Format(time.RFC3339Nano), fields.End.Format(time.RFC3339Nano)
			in := CalendarEventInput{Title: &fields.Title, TimeZone: &fields.TimeZone, StartAt: &start, EndAt: &end}
			if err = in.apply(&event); err != nil {
				return cal.ErrSyncConflict
			}
			event.Version++
			_, err = tx.Exec(ctx, `UPDATE native_calendar_events
				SET title=$3,time_zone=$4,start_at=$5,end_at=$6,version=$7 WHERE owner_id=$1 AND id=$2`,
				c.Owner, eventID, event.Title, event.TimeZone, event.StartAt, event.EndAt, event.Version)
			if err != nil {
				return err
			}
		}
		_, err = tx.Exec(ctx, `INSERT INTO google_event_links(native_event_id,calendar_id,event_version,etag)
			VALUES($1,$2,$3,$4) ON CONFLICT(native_event_id) DO UPDATE SET event_version=excluded.event_version, etag=excluded.etag`,
			eventID, calendarID, event.Version, tag)
		return err
	})
}
