package calendar

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

func (g *Google) FetchSyncEvent(ctx context.Context, token Token, calendar, id, zone string) (GoogleSyncEvent, error) {
	return g.syncRequest(ctx, token, http.MethodGet, calendar, id, "", "", zone, SyncFields{})
}

func (g *Google) InsertSyncEvent(ctx context.Context, token Token, calendar, id string, fields SyncFields) (GoogleSyncEvent, error) {
	event, err := g.syncRequest(ctx, token, http.MethodPost, calendar, "", id, "", fields.TimeZone, fields)
	if err == ErrSyncConflict {
		return g.FetchSyncEvent(ctx, token, calendar, id, fields.TimeZone)
	}
	return event, err
}

func (g *Google) PatchSyncEvent(ctx context.Context, token Token, calendar, id, etag string, fields SyncFields) (GoogleSyncEvent, error) {
	if etag == "" {
		return GoogleSyncEvent{}, ErrProvider
	}
	return g.syncRequest(ctx, token, http.MethodPatch, calendar, id, "", etag, fields.TimeZone, fields)
}

func (g *Google) syncRequest(ctx context.Context, token Token, method, calendar, id, insertID, etag, zone string, fields SyncFields) (GoogleSyncEvent, error) {
	var result GoogleSyncEvent
	if !token.WriteAuthorized || !hasWriteScope(token.Scope) {
		return result, ErrWriteConsent
	}
	endpoint := "https://www.googleapis.com/calendar/v3/calendars/" + url.PathEscape(calendar) + "/events"
	if id != "" {
		endpoint += "/" + url.PathEscape(id)
	}
	var body io.Reader
	if method != http.MethodGet {
		payload := map[string]any{
			"summary": fields.Title,
			"start":   Moment{DateTime: fields.Start.Format(time.RFC3339Nano), TimeZone: fields.TimeZone},
			"end":     Moment{DateTime: fields.End.Format(time.RFC3339Nano), TimeZone: fields.TimeZone},
		}
		if insertID != "" {
			payload["id"] = insertID
			payload["extendedProperties"] = map[string]any{"private": map[string]string{"menvalLink": insertID}}
		}
		data, err := json.Marshal(payload)
		if err != nil {
			return result, ErrProvider
		}
		body = bytes.NewReader(data)
	}
	query := url.Values{"fields": {"etag,summary,status,start,end,recurrence,recurringEventId,extendedProperties/private"}}
	if method != http.MethodGet {
		query.Set("sendUpdates", "none")
	}
	r, err := http.NewRequestWithContext(ctx, method, endpoint+"?"+query.Encode(), body)
	if err != nil {
		return result, ErrProvider
	}
	r.Header.Set("Authorization", "Bearer "+token.Access)
	if body != nil {
		r.Header.Set("Content-Type", "application/json")
	}
	if etag != "" {
		r.Header.Set("If-Match", etag)
	}
	res, err := g.client().Do(r)
	if err != nil {
		return result, ErrProvider
	}
	defer res.Body.Close()
	switch res.StatusCode {
	case 401:
		return result, ErrReconnect
	case 403:
		return result, ErrWriteConsent
	case 404, 410:
		return result, ErrRemoteGone
	case 409, 412:
		return result, ErrSyncConflict
	}
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return result, ErrProvider
	}
	var reply struct {
		ETag, Summary, Status, RecurringEventID string
		Start, End                              Moment
		Recurrence                              []string
		ExtendedProperties                      struct{ Private map[string]string }
	}
	data, err := io.ReadAll(io.LimitReader(res.Body, 64*1024+1))
	if err != nil || len(data) > 64*1024 || json.Unmarshal(data, &reply) != nil || reply.ETag == "" {
		return result, ErrProvider
	}
	if reply.Status == "cancelled" {
		return result, ErrRemoteGone
	}
	if len(reply.Recurrence) > 0 || reply.RecurringEventID != "" || reply.Start.Date != "" {
		return result, ErrSyncConflict
	}
	start, startErr := time.Parse(time.RFC3339Nano, reply.Start.DateTime)
	end, endErr := time.Parse(time.RFC3339Nano, reply.End.DateTime)
	if startErr != nil || endErr != nil || !end.After(start) {
		return result, ErrProvider
	}
	if reply.Start.TimeZone != "" {
		zone = reply.Start.TimeZone
	}
	result = GoogleSyncEvent{
		SyncFields: SyncFields{Title: strings.TrimSpace(reply.Summary), TimeZone: zone, Start: start, End: end},
		ETag:       reply.ETag, Marker: reply.ExtendedProperties.Private["menvalLink"],
	}
	return result, nil
}
