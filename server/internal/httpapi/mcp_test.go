package httpapi

import (
	"context"
	"crypto/sha256"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

type mcpTestUsers struct {
	userStore
	seen string
}

func (s *mcpTestUsers) UserByID(_ context.Context, id string) (store.User, error) {
	s.seen = id
	return store.User{ID: id}, nil
}

func TestReadOnlyMCP(t *testing.T) {
	const token = "test-only-long-credential-0123456789"
	digest := sha256.Sum256([]byte(token))
	users := &mcpTestUsers{}
	handler := readOnlyMCP(Config{Store: users}, "owner-1", digest[:])
	call := func(method, key, origin, body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, "/api/v1/mcp", strings.NewReader(body))
		if key != "" {
			req.Header.Set("Authorization", "Bearer "+key)
		}
		if origin != "" {
			req.Header.Set("Origin", origin)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}
	list := `{"jsonrpc":"2.0","id":1,"method":"tools/list"}`
	if r := call("POST", "", "", list); r.Code != 401 || users.seen != "" {
		t.Fatal("unauthenticated request reached user store")
	}
	if r := call("POST", token, "https://evil.example", list); r.Code != 403 {
		t.Fatal("untrusted origin allowed")
	}
	if r := call("GET", token, "", ""); r.Code != 405 {
		t.Fatal("GET should not expose a stream")
	}
	if r := call("POST", token, "", list); r.Code != 200 || !strings.Contains(r.Body.String(), "list_calendar_events") || users.seen != "owner-1" {
		t.Fatalf("tools/list failed: %d %s", r.Code, r.Body)
	}
	if r := call("POST", token, "", `{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"delete_task","arguments":{}}}`); !strings.Contains(r.Body.String(), "Unknown tool") {
		t.Fatal("unlisted tool was not rejected")
	}
	if r := call("POST", token, "", `{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_habits","arguments":{"owner":"other"}}}`); !strings.Contains(r.Body.String(), "Invalid arguments") {
		t.Fatal("caller-supplied owner was not rejected")
	}
}
