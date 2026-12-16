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

type mcpWriteTestTasks struct {
	tasksStore
	owner   string
	creates int
	updates int
	input   store.TaskInput
}

func (s *mcpWriteTestTasks) CreateTask(_ context.Context, owner string, input store.TaskInput) (store.Task, error) {
	s.owner = owner
	s.creates++
	s.input = input
	if input.ProjectID != "owned-project" {
		return store.Task{}, store.ErrTaskProject
	}
	return store.Task{ID: "new-task", Title: input.Title, ProjectID: input.ProjectID}, nil
}

func (s *mcpWriteTestTasks) UpdateTask(_ context.Context, owner, id string, input store.TaskUpdate) (store.Task, error) {
	s.owner = owner
	s.updates++
	if id != "new-task" {
		return store.Task{}, store.ErrTaskNotFound
	}
	if input.Title == nil {
		return store.Task{}, store.ErrInvalidTask
	}
	return store.Task{ID: id, Title: *input.Title}, nil
}

func TestMCPTaskWrite(t *testing.T) {
	const readToken = "test-read-token-01234567890123456789"
	const writeToken = "test-write-token-01234567890123456789"
	rd := sha256.Sum256([]byte(readToken))
	wd := sha256.Sum256([]byte(writeToken))
	tasks := &mcpWriteTestTasks{}
	cfg := Config{Store: &mcpTestUsers{}, TaskStore: tasks}
	reader := readOnlyMCP(cfg, "owner-1", rd[:])
	writer := mcpTransport(cfg, "owner-1", wd[:], "menwaal-tasks-dev", mcpTaskTools, mcpTaskCall)
	call := func(handler http.Handler, token, body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/api/v1/mcp/tasks-dev", strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+token)
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}
	invoke := func(name, args string) string {
		return `{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"` + name + `","arguments":` + args + `}}`
	}
	create := invoke("create_task", `{"project_id":"owned-project","title":"Study","request_key":"graduation-task-001"}`)
	if r := call(writer, readToken, create); r.Code != 401 || tasks.creates != 0 {
		t.Fatal("read token can write")
	}
	if r := call(reader, readToken, create); !strings.Contains(r.Body.String(), "Unknown tool") || tasks.creates != 0 {
		t.Fatal("read endpoint can write")
	}
	if r := call(reader, writeToken, create); r.Code != 401 {
		t.Fatal("write token also authenticates to read endpoint")
	}
	for _, args := range []string{
		`{"project_id":"owned-project","title":"Study"}`,
		`{"project_id":"owned-project","title":"Study","request_key":"graduation-task-001","owner_id":"other"}`,
		`{"title":"Study","request_key":"graduation-task-001"}`,
		`null`,
	} {
		if r := call(writer, writeToken, invoke("create_task", args)); !strings.Contains(r.Body.String(), "isError") || tasks.creates != 0 {
			t.Fatalf("invalid create reached store: %s", r.Body)
		}
	}
	if r := call(writer, writeToken, create); r.Code != 200 || !strings.Contains(r.Body.String(), "new-task") || tasks.owner != "owner-1" || tasks.creates != 1 || tasks.input.RequestKey != "graduation-task-001" {
		t.Fatalf("create failed: %s", r.Body)
	}
	if r := call(writer, writeToken, invoke("create_task", `{"project_id":"foreign","title":"Study","request_key":"graduation-task-002"}`)); !strings.Contains(r.Body.String(), "isError") {
		t.Fatal("foreign project error not returned")
	}
	if r := call(writer, writeToken, invoke("update_task", `{"task_id":"new-task","changes":{"title":"Updated"}}`)); !strings.Contains(r.Body.String(), "Updated") || tasks.owner != "owner-1" || tasks.updates != 1 {
		t.Fatalf("update failed: %s", r.Body)
	}
	if r := call(writer, writeToken, invoke("update_task", `{"task_id":"foreign","changes":{"title":"Updated"}}`)); !strings.Contains(r.Body.String(), "isError") {
		t.Fatal("foreign task error not returned")
	}
	if r := call(writer, writeToken, invoke("delete_task", `{}`)); !strings.Contains(r.Body.String(), "Unknown tool") {
		t.Fatal("unexpected delete tool")
	}
}

func TestMCPTaskWriteDisabledByDefault(t *testing.T) {
	t.Setenv("MENWAAL_MCP_WRITE_OWNER_ID", "")
	t.Setenv("MENWAAL_MCP_WRITE_TOKEN_SHA256", "")
	mux := http.NewServeMux()
	registerTaskWriteMCP(mux, Config{Store: &mcpTestUsers{}})
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/v1/mcp/tasks-dev", nil))
	if rec.Code != 404 {
		t.Fatal("task write endpoint enabled without configuration")
	}
}
