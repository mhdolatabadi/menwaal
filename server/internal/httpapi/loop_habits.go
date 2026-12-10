package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"time"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

type loopHabitsStore interface {
	ImportLoopHabits(context.Context, string, []byte) (store.LoopImportResult, error)
}

func loopHabitsHandler(auth *authHandler, data loopHabitsStore) http.HandlerFunc {
	limits := newRateLimiter(4, time.Minute)
	return func(w http.ResponseWriter, r *http.Request) {
		user, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		if !limits.allow(user.ID) {
			writeError(w, http.StatusTooManyRequests, "rate_limited")
			return
		}
		defer r.Body.Close()
		decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, store.MaxLoopArchiveBytes*4/3+1024))
		decoder.DisallowUnknownFields()
		var body struct {
			Archive []byte `json:"archive"`
		}
		var extra any
		if err := decoder.Decode(&body); err != nil || len(body.Archive) == 0 || len(body.Archive) > store.MaxLoopArchiveBytes || decoder.Decode(&extra) != io.EOF {
			writeError(w, http.StatusBadRequest, "invalid_loop_export")
			return
		}
		result, err := data.ImportLoopHabits(r.Context(), user.ID, body.Archive)
		switch {
		case err == nil:
			writeJSON(w, http.StatusOK, result)
		case errors.Is(err, store.ErrInvalidLoopArchive):
			writeError(w, http.StatusBadRequest, "invalid_loop_export")
		case errors.Is(err, store.ErrHabitLimit):
			writeError(w, http.StatusConflict, "habit_limit_reached")
		default:
			writeError(w, http.StatusInternalServerError, "habits_unavailable")
		}
	}
}
