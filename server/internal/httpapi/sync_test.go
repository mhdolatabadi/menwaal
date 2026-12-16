package httpapi

import (
	"context"
	"encoding/base64"
	"errors"
	"strings"
	"testing"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

func TestSyncAPIAuthValidationAndPrivacy(t *testing.T) {
	api := newDBAPI(t)
	alice := api.register("sync-api-a@example.com")
	bob := api.register("sync-api-b@example.com")
	task := api.createTask(alice, "", "Private sync task")
	api.createTask(bob, "", "Bob only")
	if code := api.do("POST", "/api/v1/sync", "", map[string]any{}, nil); code != 401 {
		t.Fatal("auth", code)
	}
	for _, body := range []any{map[string]any{"cursor": "wrong"}, map[string]any{"cursor": strings.Repeat("x", 1024*1024)}, map[string]any{"limit": -1}, map[string]any{"limit": 501}, map[string]any{"owner_id": "forged"}, `{} {}`} {
		if code := api.do("POST", "/api/v1/sync", alice, body, nil); code != 400 {
			t.Fatal("validation", code, body)
		}
	}
	var page store.SyncPage
	if code := api.do("POST", "/api/v1/sync", alice, map[string]any{}, &page); code != 200 || page.Version != 1 || len(page.Changes) != 2 || page.HasMore {
		t.Fatal(code, page)
	}
	found := false
	for _, change := range page.Changes {
		if change.Entity == "tasks" && change.ID == task.ID {
			found = true
		}
	}
	if !found {
		t.Fatal("task missing", page)
	}
	if code := api.do("POST", "/api/v1/sync", bob, map[string]any{"cursor": page.Cursor}, nil); code != 400 {
		t.Fatal("foreign cursor", code)
	}
	if code := api.do("POST", "/api/v1/sync", alice, map[string]any{"cursor": page.Cursor}, &page); code != 200 || len(page.Changes) != 0 {
		t.Fatal("idle sync", code, page)
	}
}

type unavailableSync struct{ *fakeUsers }

func (unavailableSync) PullSync(context.Context, string, string, int) (store.SyncPage, error) {
	return store.SyncPage{}, errors.New("private database connection details")
}

func TestSyncFailureDoesNotLeakDetails(t *testing.T) {
	api := &dbAPI{t: t, handler: NewHandler(Config{
		Store:      unavailableSync{newFakeUsers()},
		AuthSecret: []byte("test-secret"),
	})}
	token := api.register("sync-failure@example.com")
	var failure apiError
	if code := api.do("POST", "/api/v1/sync", token, map[string]any{}, &failure); code != 500 || failure.Error != "sync_unavailable" {
		t.Fatal(code, failure)
	}
}

func TestSyncAPIPaginationHasNoGapsOrDuplicates(t *testing.T) {
	api := newDBAPI(t)
	alice := api.register("sync-pages-a@example.com")
	bob := api.register("sync-pages-b@example.com")
	expected := map[string]bool{}
	for _, title := range []string{"One", "Two", "Three", "Four", "Five"} {
		task := api.createTask(alice, "", title)
		expected[task.ID] = true
	}
	api.createTask(bob, "", "Not Alice's task")
	cursor := ""
	seen := map[string]bool{}
	pages := 0
	for {
		var page store.SyncPage
		if code := api.do("POST", "/api/v1/sync", alice, map[string]any{"cursor": cursor, "limit": 2}, &page); code != 200 {
			t.Fatalf("page %d: status %d", pages, code)
		}
		pages++
		if pages > 10 {
			t.Fatal("pagination did not terminate")
		}
		if len(page.Changes) > 2 {
			t.Fatalf("page exceeded requested limit: %d", len(page.Changes))
		}
		for _, change := range page.Changes {
			key := change.Entity + ":" + change.ID + ":" + change.Revision
			if seen[key] {
				t.Fatalf("duplicate change %s", key)
			}
			seen[key] = true
			if change.Entity == "tasks" {
				if !expected[change.ID] {
					t.Fatalf("foreign or unexpected task %s", change.ID)
				}
				delete(expected, change.ID)
			}
		}
		if page.HasMore && (page.Cursor == cursor || len(page.Changes) == 0) {
			t.Fatal("non-progressing cursor", page)
		}
		cursor = page.Cursor
		if !page.HasMore {
			break
		}
	}
	if len(expected) != 0 {
		t.Fatalf("missing tasks across pages: %v", expected)
	}
	if pages < 3 {
		t.Fatalf("expected multiple pagination boundaries, got %d pages", pages)
	}
	var idle store.SyncPage
	if code := api.do("POST", "/api/v1/sync", alice, map[string]any{"cursor": cursor, "limit": 2}, &idle); code != 200 || len(idle.Changes) != 0 || idle.HasMore {
		t.Fatalf("idle sync after final page: %d %+v", code, idle)
	}
}

func TestAuthenticatedSyncCursor(t *testing.T) {
	secret := []byte("test-secret")
	owner := "owner-a"
	internal := "v1.b3duZXItYQ.42"
	cursor := encodeSyncCursor(secret, owner, internal)
	if got, ok := decodeSyncCursor(secret, owner, cursor); !ok || got != internal {
		t.Fatalf("round trip: %q, %t", got, ok)
	}
	if got, ok := decodeSyncCursor(secret, owner, ""); !ok || got != "" {
		t.Fatal("empty bootstrap cursor rejected")
	}
	parts := strings.Split(cursor, ".")
	changedPosition := base64.RawURLEncoding.EncodeToString([]byte("v1.b3duZXItYQ.43"))
	tampered := parts[0] + "." + changedPosition + "." + parts[2]
	for _, value := range []string{
		internal,
		tampered,
		cursor + "x",
		"v3." + parts[1] + "." + parts[2],
		strings.Repeat("x", 257),
	} {
		if _, ok := decodeSyncCursor(secret, owner, value); ok {
			t.Errorf("accepted invalid cursor %q", value)
		}
	}
	if _, ok := decodeSyncCursor(secret, "owner-b", cursor); ok {
		t.Fatal("accepted foreign owner cursor")
	}
	if _, ok := decodeSyncCursor([]byte("rotated-secret"), owner, cursor); ok {
		t.Fatal("accepted cursor signed before key rotation")
	}
}

func TestSyncAPIResyncAndReplayAcrossWrites(t *testing.T) {
	api := newDBAPI(t)
	alice := api.register("signed-sync-a@example.com")
	bob := api.register("signed-sync-b@example.com")
	firstTask := api.createTask(alice, "", "Before")
	secondTask := api.createTask(alice, "", "Second")
	var first store.SyncPage
	if code := api.do("POST", "/api/v1/sync", alice, map[string]any{"limit": 1}, &first); code != 200 || !first.HasMore || !strings.HasPrefix(first.Cursor, "v2.") {
		t.Fatalf("first page: %d %+v", code, first)
	}
	var replay store.SyncPage
	if code := api.do("POST", "/api/v1/sync", alice, map[string]any{"limit": 1}, &replay); code != 200 || replay.Cursor != first.Cursor {
		t.Fatalf("replayed page: %d %+v", code, replay)
	}
	parts := strings.Split(first.Cursor, ".")
	for _, tc := range []struct {
		token  string
		cursor string
	}{
		{bob, first.Cursor},
		{alice, parts[0] + "." + parts[1] + "A." + parts[2]},
		{alice, "v1.b3duZXI.1"},
	} {
		var failure apiError
		if code := api.do("POST", "/api/v1/sync", tc.token, map[string]any{"cursor": tc.cursor}, &failure); code != 400 || failure.Error != "sync_resync_required" {
			t.Fatalf("invalid cursor: %d %+v", code, failure)
		}
	}
	// A new task between pages must be visible after the first cursor.
	thirdTask := api.createTask(alice, "", "Third")
	expected := map[string]bool{firstTask.ID: true, secondTask.ID: true, thirdTask.ID: true}
	for _, change := range first.Changes {
		if change.Entity == "tasks" {
			delete(expected, change.ID)
		}
	}
	cursor := first.Cursor
	for i := 0; i < 10; i++ {
		var page store.SyncPage
		if code := api.do("POST", "/api/v1/sync", alice, map[string]any{"cursor": cursor, "limit": 1}, &page); code != 200 {
			t.Fatalf("page %d: %d", i, code)
		}
		for _, change := range page.Changes {
			if change.Entity == "tasks" {
				if !expected[change.ID] {
					t.Fatalf("unexpected or repeated task %q", change.ID)
				}
				delete(expected, change.ID)
			}
		}
		cursor = page.Cursor
		if !page.HasMore {
			break
		}
	}
	if len(expected) != 0 {
		t.Fatalf("missing tasks: %v", expected)
	}
	var idle store.SyncPage
	if code := api.do("POST", "/api/v1/sync", alice, map[string]any{"cursor": cursor}, &idle); code != 200 || idle.Cursor != cursor || idle.HasMore || len(idle.Changes) != 0 {
		t.Fatalf("idle page: %d %+v", code, idle)
	}
	late := api.createTask(alice, "", "After idle")
	var after store.SyncPage
	if code := api.do("POST", "/api/v1/sync", alice, map[string]any{"cursor": idle.Cursor}, &after); code != 200 {
		t.Fatalf("poll after idle: %d %+v", code, after)
	}
	found := false
	for _, change := range after.Changes {
		if change.Entity == "tasks" && change.ID == late.ID {
			found = true
		}
	}
	if !found {
		t.Fatal("late task not observed", after)
	}
}
