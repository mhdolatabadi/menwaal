package httpapi

import (
	"context"
	"errors"
	"net/http"
	"strconv"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

type searchStore interface {
	SearchTasks(context.Context, string, store.SearchOptions) (store.SearchPage, error)
}

func searchRoutes(mux *http.ServeMux, auth *authHandler, data searchStore) {
	handler := func(w http.ResponseWriter, r *http.Request) {
		user, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		q := r.URL.Query()
		input := store.SearchOptions{Query: q.Get("q"), Today: q.Get("today"), Sort: q.Get("sort")}
		if raw := q.Get("completed"); raw != "" {
			if raw != "true" && raw != "false" {
				writeError(w, http.StatusBadRequest, "invalid_search")
				return
			}
			input.ShowCompleted = raw == "true"
		}
		for _, value := range []struct {
			key    string
			target *int
		}{{"limit", &input.Limit}, {"offset", &input.Offset}} {
			if raw := q.Get(value.key); raw != "" {
				n, err := strconv.Atoi(raw)
				if err != nil {
					writeError(w, http.StatusBadRequest, "invalid_search")
					return
				}
				*value.target = n
			}
		}
		page, err := data.SearchTasks(r.Context(), user.ID, input)
		if err != nil {
			writeSearchError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, page)
	}
	mux.HandleFunc("GET /api/v1/search", handler)
}

func writeSearchError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, store.ErrInvalidSearch):
		writeError(w, http.StatusBadRequest, "invalid_search")
	default:
		writeError(w, http.StatusInternalServerError, "search_failed")
	}
}
