package httpapi

import (
	"context"
	"errors"
	"fmt"
	"html"
	"net/http"
	"time"

	cal "github.com/mhdolatabadi/menwaal/server/internal/calendar"
)

func calendarError(w http.ResponseWriter, e error) {
	switch {
	case errors.Is(e, cal.ErrNotFound):
		writeError(w, 404, "not_found")
	case errors.Is(e, cal.ErrInvalid):
		writeError(w, 400, "invalid_calendar_input")
	case errors.Is(e, cal.ErrConflict):
		writeError(w, 409, "calendar_state_conflict")
	case errors.Is(e, cal.ErrLimit):
		writeError(w, 409, "calendar_limit_reached")
	case errors.Is(e, cal.ErrWriteConsent):
		writeError(w, 403, "calendar_write_consent_required")
	case errors.Is(e, cal.ErrSyncConflict):
		writeError(w, 409, "calendar_sync_conflict")
	case errors.Is(e, cal.ErrRemoteGone):
		writeError(w, 409, "calendar_sync_event_missing")
	case errors.Is(e, cal.ErrReconnect):
		writeError(w, 409, "calendar_reconnect_required")
	default:
		writeError(w, 502, "calendar_provider_unavailable")
	}
}
func calendarRoutes(mux *http.ServeMux, auth *authHandler, s *cal.Service) {
	limits := newRateLimiter(10, time.Minute)
	mux.HandleFunc("GET /api/v1/calendar-connections", func(w http.ResponseWriter, r *http.Request) {
		u, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		connections := []cal.Connection{}
		if s != nil {
			var e error
			connections, e = s.Connections(r.Context(), u.ID)
			if e != nil {
				calendarError(w, e)
				return
			}
		}
		writeJSON(w, 200, map[string]any{"configured": s != nil, "connections": connections, "write_consent_enabled": s != nil && s.Config.WriteConsentEnabled})
	})
	if s == nil {
		return
	}
	mux.HandleFunc("POST /api/v1/calendar-connections/google/authorize", func(w http.ResponseWriter, r *http.Request) {
		u, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		if !limits.allow(u.ID) {
			writeError(w, 429, "rate_limited")
			return
		}
		in, ok := decodeTaskRequest[struct {
			Client      string `json:"client"`
			Consent     bool   `json:"consent"`
			WriteAccess bool   `json:"write_access"`
		}](w, r)
		if !ok {
			return
		}
		start, e := s.Begin(r.Context(), u.ID, in.Client, in.Consent, in.WriteAccess)
		if e != nil {
			calendarError(w, e)
			return
		}
		writeJSON(w, 200, map[string]string{"start_url": start})
	})
	mux.HandleFunc("GET /api/v1/calendar-authorize/start", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Referrer-Policy", "no-referrer")
		authorize, cookie, e := s.Start(r.Context(), r.URL.Query().Get("ticket"))
		if e != nil {
			calendarError(w, e)
			return
		}
		http.SetCookie(w, &http.Cookie{Name: "__Host-farash-calendar", Value: cookie, Path: "/", Secure: true, HttpOnly: true, SameSite: http.SameSiteLaxMode, MaxAge: 600})
		http.Redirect(w, r, authorize, http.StatusSeeOther)
	})
	mux.HandleFunc("GET /api/v1/calendar-connections/google/callback", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Referrer-Policy", "no-referrer")
		cookie, e := r.Cookie("__Host-farash-calendar")
		if e != nil {
			writeError(w, 400, "invalid_calendar_input")
			return
		}
		http.SetCookie(w, &http.Cookie{Name: "__Host-farash-calendar", Value: "", Path: "/", Secure: true, HttpOnly: true, SameSite: http.SameSiteLaxMode, MaxAge: -1})
		ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
		defer cancel()
		completion, e := s.Callback(ctx, r.URL.Query().Get("state"), cookie.Value, r.URL.Query().Get("code"), r.URL.Query().Get("error"))
		if e != nil {
			calendarError(w, e)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'; base-uri 'none'")
		fmt.Fprintf(w, `<!doctype html><html lang="fa" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>تأیید اتصال Google</title><h1>تأیید اتصال Google</h1><p>این کد موقت را در برنامه وارد کنید.</p><p><code dir="ltr" id="completion-code">%s</code></p></html>`, html.EscapeString(completion))
	})
	completionLimits := newRateLimiter(10, time.Minute)
	mux.HandleFunc("POST /api/v1/calendar-connections/google/complete", func(w http.ResponseWriter, r *http.Request) {
		u, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		if !completionLimits.allow(u.ID) {
			writeError(w, 429, "rate_limited")
			return
		}
		in, ok := decodeTaskRequest[struct {
			Code string `json:"completion_code"`
		}](w, r)
		if !ok {
			return
		}
		connection, e := s.Complete(r.Context(), u.ID, in.Code)
		if e != nil {
			calendarError(w, e)
			return
		}
		writeJSON(w, 200, map[string]any{"connection": connection})
	})
	mux.HandleFunc("POST /api/v1/calendar-connections/{id}/sync-event", func(w http.ResponseWriter, r *http.Request) {
		u, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		if !limits.allow(u.ID) {
			writeError(w, 429, "rate_limited")
			return
		}
		in, ok := decodeTaskRequest[struct {
			EventID    string `json:"event_id"`
			CalendarID string `json:"calendar_id"`
		}](w, r)
		if !ok {
			return
		}
		if in.EventID == "" || len(in.EventID) > 100 || in.CalendarID == "" || len(in.CalendarID) > 100 {
			calendarError(w, cal.ErrInvalid)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
		defer cancel()
		if e := s.SyncNativeEvent(ctx, u.ID, r.PathValue("id"), in.CalendarID, in.EventID); e != nil {
			calendarError(w, e)
			return
		}
		writeJSON(w, 200, map[string]bool{"synced": true})
	})
	handler := func(w http.ResponseWriter, r *http.Request) {
		u, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		if !limits.allow(u.ID) {
			writeError(w, 429, "rate_limited")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
		defer cancel()
		id := r.PathValue("id")
		var result any
		var e error
		switch {
		case r.Method == http.MethodDelete:
			var revoked bool
			revoked, e = s.Disconnect(ctx, u.ID, id)
			result = map[string]bool{"disconnected": true, "revoked": revoked}
		case r.Method == http.MethodPut:
			in, ok := decodeTaskRequest[struct {
				IDs     []string `json:"calendar_ids"`
				Version int64    `json:"version"`
			}](w, r)
			if !ok {
				return
			}
			var version int64
			version, e = s.Repo.Select(ctx, u.ID, id, in.Version, in.IDs)
			result = map[string]int64{"version": version}
		case r.URL.Path == "/api/v1/calendar-connections/"+id+"/calendars":
			var choices []cal.Calendar
			var version int64
			choices, version, e = s.Calendars(ctx, u.ID, id)
			result = map[string]any{"calendars": choices, "version": version}
		default:
			var from, to time.Time
			from, e = time.Parse(time.RFC3339, r.URL.Query().Get("from"))
			if e != nil {
				calendarError(w, cal.ErrInvalid)
				return
			}
			to, e = time.Parse(time.RFC3339, r.URL.Query().Get("to"))
			if e != nil {
				calendarError(w, cal.ErrInvalid)
				return
			}
			var events []cal.Event
			events, e = s.Events(ctx, u.ID, id, from, to)
			result = map[string]any{"events": events, "complete": true}
		}
		if e != nil {
			calendarError(w, e)
			return
		}
		writeJSON(w, 200, result)
	}
	mux.HandleFunc("GET /api/v1/calendar-connections/{id}/calendars", handler)
	mux.HandleFunc("PUT /api/v1/calendar-connections/{id}/selection", handler)
	mux.HandleFunc("GET /api/v1/calendar-connections/{id}/events", handler)
	mux.HandleFunc("DELETE /api/v1/calendar-connections/{id}", handler)
}
