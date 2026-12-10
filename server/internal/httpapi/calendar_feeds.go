package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

type calendarFeedsStore interface {
	ListCalendarFeeds(context.Context, string) ([]store.CalendarFeed, error)
	CreateCalendarFeed(context.Context, string, string) (store.CalendarFeed, string, error)
	RotateCalendarFeedToken(context.Context, string, string) (store.CalendarFeed, string, error)
	DeleteCalendarFeed(context.Context, string, string) error
	FeedByToken(context.Context, string) (string, error)
	ReplaceCalendarFeedEvents(context.Context, string, []store.FeedEventInput) (int, error)
	ListCalendarFeedEvents(context.Context, string, time.Time, time.Time) ([]store.FeedEvent, error)
}

// maxFeedPushBytes bounds a snapshot push: 5000 events with long titles fit.
const maxFeedPushBytes = 4 << 20

func calendarFeedRoutes(mux *http.ServeMux, auth *authHandler, data calendarFeedsStore) {
	manage := calendarFeedsHandler(auth, data, newRateLimiter(20, time.Minute))
	for _, route := range []string{
		"GET /api/v1/calendar-feeds", "POST /api/v1/calendar-feeds",
		"DELETE /api/v1/calendar-feeds/{id}", "POST /api/v1/calendar-feeds/{id}/token",
		"GET /api/v1/calendar-feeds/events",
	} {
		mux.HandleFunc(route, manage)
	}
	mux.HandleFunc("PUT /api/v1/calendar-feeds/push", calendarFeedPushHandler(data, newRateLimiter(6, time.Minute), newRateLimiter(30, time.Minute)))
}

func writeFeedError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, store.ErrFeedNotFound):
		writeError(w, http.StatusNotFound, "not_found")
	case errors.Is(err, store.ErrFeedInvalid), errors.Is(err, store.ErrEventInvalid):
		writeError(w, http.StatusBadRequest, "invalid_calendar_feed")
	case errors.Is(err, store.ErrFeedLimit):
		writeError(w, http.StatusConflict, "calendar_feed_limit")
	default:
		writeError(w, http.StatusInternalServerError, "calendar_feeds_unavailable")
	}
}

func calendarFeedsHandler(auth *authHandler, data calendarFeedsStore, limits *rateLimiter) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		user, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		if r.Method != http.MethodGet && !limits.allow(user.ID) {
			writeError(w, http.StatusTooManyRequests, "rate_limited")
			return
		}
		id := r.PathValue("id")
		switch {
		case r.Method == http.MethodGet && strings.HasSuffix(r.URL.Path, "/events"):
			from, to, err := store.ParseEventWindow(r.URL.Query().Get("from"), r.URL.Query().Get("to"))
			if err != nil {
				writeFeedError(w, err)
				return
			}
			events, err := data.ListCalendarFeedEvents(r.Context(), user.ID, from, to)
			if err != nil {
				writeFeedError(w, err)
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"events": events})
		case r.Method == http.MethodGet:
			feeds, err := data.ListCalendarFeeds(r.Context(), user.ID)
			if err != nil {
				writeFeedError(w, err)
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"feeds": feeds})
		case r.Method == http.MethodPost && id == "":
			in, ok := decodeTaskRequest[struct {
				Title string `json:"title"`
			}](w, r)
			if !ok {
				return
			}
			feed, token, err := data.CreateCalendarFeed(r.Context(), user.ID, in.Title)
			if err != nil {
				writeFeedError(w, err)
				return
			}
			writeJSON(w, http.StatusCreated, map[string]any{"feed": feed, "token": token})
		case r.Method == http.MethodPost:
			feed, token, err := data.RotateCalendarFeedToken(r.Context(), user.ID, id)
			if err != nil {
				writeFeedError(w, err)
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"feed": feed, "token": token})
		case r.Method == http.MethodDelete:
			if err := data.DeleteCalendarFeed(r.Context(), user.ID, id); err != nil {
				writeFeedError(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		default:
			writeError(w, http.StatusNotFound, "not_found")
		}
	}
}

// calendarFeedPushHandler accepts a bridge's full snapshot. It authenticates
// only with a feed token, never with an account session, so a leaked bridge
// token can replace that feed's events and nothing else.
func calendarFeedPushHandler(data calendarFeedsStore, perFeed, perClient *rateLimiter) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if !perClient.allow(clientKey(r, "calendar-feed-push")) {
			writeError(w, http.StatusTooManyRequests, "rate_limited")
			return
		}
		const prefix = "Bearer "
		header := r.Header.Get("Authorization")
		if !strings.HasPrefix(header, prefix) {
			writeError(w, http.StatusUnauthorized, "missing_token")
			return
		}
		feed, err := data.FeedByToken(r.Context(), strings.TrimPrefix(header, prefix))
		if errors.Is(err, store.ErrFeedNotFound) {
			writeError(w, http.StatusUnauthorized, "invalid_token")
			return
		} else if err != nil {
			writeFeedError(w, err)
			return
		}
		if !perFeed.allow(feed) {
			writeError(w, http.StatusTooManyRequests, "rate_limited")
			return
		}
		defer r.Body.Close()
		decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxFeedPushBytes))
		decoder.DisallowUnknownFields()
		var in struct {
			Events []store.FeedEventInput `json:"events"`
		}
		if err := decoder.Decode(&in); err != nil || in.Events == nil {
			writeError(w, http.StatusBadRequest, "invalid_json")
			return
		}
		if err := decoder.Decode(&struct{}{}); err != io.EOF {
			writeError(w, http.StatusBadRequest, "invalid_json")
			return
		}
		count, err := data.ReplaceCalendarFeedEvents(r.Context(), feed, in.Events)
		if err != nil {
			writeFeedError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"events": count})
	}
}
