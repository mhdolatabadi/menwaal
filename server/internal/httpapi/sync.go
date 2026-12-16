package httpapi

import (
	"context"
	"crypto/hmac"
	"encoding/base64"
	"errors"
	"net/http"
	"strings"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

type syncStore interface {
	PullSync(context.Context, string, string, int) (store.SyncPage, error)
}

type syncRequest struct {
	Cursor string `json:"cursor"`
	Limit  int    `json:"limit"`
}

// The store's internal cursor is not a public trust boundary. Authenticate it
// before use, with a separate MAC domain from login tokens and the owner bound
// into the signed message. A cursor is a position, not an access credential.
func encodeSyncCursor(secret []byte, owner, internal string) string {
	payload := base64.RawURLEncoding.EncodeToString([]byte(internal))
	return "v2." + payload + "." + sign("menval-sync-cursor-v2\x00"+owner+"\x00"+payload, secret)
}

func decodeSyncCursor(secret []byte, owner, cursor string) (string, bool) {
	if cursor == "" {
		return "", true
	}
	if len(cursor) > 256 {
		return "", false
	}
	parts := strings.Split(cursor, ".")
	if len(parts) != 3 || parts[0] != "v2" {
		return "", false
	}
	expected := sign("menval-sync-cursor-v2\x00"+owner+"\x00"+parts[1], secret)
	if !hmac.Equal([]byte(parts[2]), []byte(expected)) {
		return "", false
	}
	raw, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil || len(raw) == 0 || len(raw) > 128 ||
		base64.RawURLEncoding.EncodeToString(raw) != parts[1] {
		return "", false
	}
	return string(raw), true
}

func syncHandler(auth *authHandler, data syncStore) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		user, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		input, ok := decodeTaskRequest[syncRequest](w, r)
		if !ok {
			return
		}
		if input.Limit < 0 || input.Limit > 500 {
			writeError(w, http.StatusBadRequest, "invalid_sync_request")
			return
		}
		cursor, valid := decodeSyncCursor(auth.secret, user.ID, input.Cursor)
		if !valid {
			writeError(w, http.StatusBadRequest, "sync_resync_required")
			return
		}
		page, err := data.PullSync(r.Context(), user.ID, cursor, input.Limit)
		if err != nil {
			if errors.Is(err, store.ErrInvalidSync) {
				if input.Cursor != "" {
					writeError(w, http.StatusBadRequest, "sync_resync_required")
				} else {
					writeError(w, http.StatusBadRequest, "invalid_sync_request")
				}
			} else {
				writeError(w, http.StatusInternalServerError, "sync_unavailable")
			}
			return
		}
		page.Cursor = encodeSyncCursor(auth.secret, user.ID, page.Cursor)
		writeJSON(w, http.StatusOK, page)
	}
}
