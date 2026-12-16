package httpapi

import (
	"context"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"strings"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

// This separate development transport is deliberately not a production OAuth
// endpoint. A read credential must never grant write access.
func registerTaskWriteMCP(mux *http.ServeMux, cfg Config) {
	owner := strings.TrimSpace(os.Getenv("MENWAAL_MCP_WRITE_OWNER_ID"))
	digest, err := hex.DecodeString(os.Getenv("MENWAAL_MCP_WRITE_TOKEN_SHA256"))
	readDigest, _ := hex.DecodeString(os.Getenv("MENWAAL_MCP_TOKEN_SHA256"))
	if owner == "" || err != nil || len(digest) != 32 || cfg.Store == nil ||
		subtle.ConstantTimeCompare(digest, readDigest) == 1 {
		return
	}
	mux.Handle("/api/v1/mcp/tasks-dev", mcpTransport(cfg, owner, digest, "menwaal-tasks-dev", mcpTaskTools, mcpTaskCall))
}

func mcpTaskTools() []mcpTool {
	str := func() map[string]any { return map[string]any{"type": "string"} }
	integer := func() map[string]any { return map[string]any{"type": "integer"} }
	nullable := func(schema map[string]any) map[string]any {
		return map[string]any{"anyOf": []any{schema, map[string]any{"type": "null"}}}
	}
	obj := func(props map[string]any, required ...string) map[string]any {
		schema := map[string]any{"type": "object", "properties": props, "additionalProperties": false}
		if len(required) > 0 {
			schema["required"] = required
		}
		return schema
	}
	due := obj(map[string]any{"date": str(), "datetime": str(), "timezone": str()})
	fields := func() map[string]any {
		return map[string]any{
			"title": str(), "description": str(), "project_id": str(), "section_id": str(),
			"parent_id": str(), "priority": map[string]any{"type": "integer", "minimum": 1, "maximum": 4},
			"sort_order": integer(), "deadline": nullable(map[string]any{"type": "string", "format": "date"}),
			"due": nullable(due), "duration_minutes": nullable(integer()),
			"label_ids": map[string]any{"type": "array", "items": str()},
		}
	}
	create := fields()
	create["request_key"] = map[string]any{"type": "string", "pattern": "^[A-Za-z0-9_-]{16,128}$"}
	read := map[string]any{"readOnlyHint": true, "destructiveHint": false, "openWorldHint": false}
	write := map[string]any{"readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
	edit := map[string]any{"readOnlyHint": false, "destructiveHint": true, "idempotentHint": false, "openWorldHint": false}
	return []mcpTool{
		{"list_projects", "List projects owned by this account.", obj(map[string]any{}), read},
		{"list_project_tasks", "List tasks including undated tasks in an owned project.", obj(map[string]any{"project_id": str(), "include_completed": map[string]any{"type": "boolean"}}, "project_id"), read},
		{"create_task", "Create one task in an explicit owned project. Reuse the same request_key and payload after a lost response. Confirm the user's intent before writing.", obj(create, "project_id", "title", "request_key"), write},
		{"update_task", "Update only supplied task fields. Null clears due, deadline or duration. Confirm the user's intended changes before writing.", obj(map[string]any{"task_id": str(), "changes": obj(fields())}, "task_id", "changes"), edit},
	}
}

func decodeMCPTaskArgs[T any](args json.RawMessage) (T, bool) {
	var v T
	if len(args) == 0 {
		args = json.RawMessage("{}")
	}
	if !strings.HasPrefix(strings.TrimSpace(string(args)), "{") {
		return v, false
	}
	d := json.NewDecoder(strings.NewReader(string(args)))
	d.DisallowUnknownFields()
	if d.Decode(&v) != nil || d.Decode(new(any)) != io.EOF {
		return v, false
	}
	return v, true
}

func mcpTaskCall(ctx context.Context, cfg Config, owner, name string, args json.RawMessage) (any, string) {
	if name == "list_projects" {
		if _, ok := decodeMCPTaskArgs[struct{}](args); !ok {
			return nil, "Invalid arguments"
		}
		if s, ok := cfg.Store.(projectsStore); ok {
			if projects, err := s.ListProjects(ctx, owner); err == nil {
				return map[string]any{"projects": projects}, ""
			}
		}
		return nil, "Projects unavailable"
	}
	s := cfg.TaskStore
	if s == nil {
		s, _ = cfg.Store.(tasksStore)
	}
	if s == nil {
		return nil, "Tasks unavailable"
	}
	switch name {
	case "list_project_tasks":
		p, ok := decodeMCPTaskArgs[struct {
			ProjectID        string `json:"project_id"`
			IncludeCompleted bool   `json:"include_completed"`
		}](args)
		if !ok || strings.TrimSpace(p.ProjectID) == "" {
			return nil, "Invalid arguments"
		}
		tasks, err := s.ListTasks(ctx, owner, p.ProjectID, p.IncludeCompleted)
		if err != nil {
			return nil, "Project unavailable"
		}
		return map[string]any{"tasks": tasks}, ""
	case "create_task":
		p, ok := decodeMCPTaskArgs[store.TaskInput](args)
		if !ok || strings.TrimSpace(p.ProjectID) == "" || strings.TrimSpace(p.Title) == "" ||
			len(p.RequestKey) < 16 || len(p.RequestKey) > 128 {
			return nil, "Explicit project_id, title and stable request_key required"
		}
		task, err := s.CreateTask(ctx, owner, p)
		if err != nil {
			return nil, mcpTaskWriteError(err)
		}
		return map[string]any{"task": task}, ""
	case "update_task":
		p, ok := decodeMCPTaskArgs[struct {
			TaskID  string            `json:"task_id"`
			Changes *store.TaskUpdate `json:"changes"`
		}](args)
		if !ok || strings.TrimSpace(p.TaskID) == "" || p.Changes == nil {
			return nil, "Explicit task_id and changes required"
		}
		task, err := s.UpdateTask(ctx, owner, p.TaskID, *p.Changes)
		if err != nil {
			return nil, mcpTaskWriteError(err)
		}
		return map[string]any{"task": task}, ""
	default:
		return nil, "Unknown tool"
	}
}

func mcpTaskWriteError(err error) string {
	switch {
	case errors.Is(err, store.ErrTaskRequestConflict):
		return "Request key already used with a different payload; do not retry with a new key without checking existing tasks"
	case errors.Is(err, store.ErrTaskNotFound), errors.Is(err, store.ErrTaskProject), errors.Is(err, store.ErrParentNotFound):
		return "Task or project unavailable"
	case errors.Is(err, store.ErrInvalidDuration):
		return "Duration requires a timed due date and must be 1–1440 minutes"
	case errors.Is(err, store.ErrInvalidDue), errors.Is(err, store.ErrInvalidDeadline), errors.Is(err, store.ErrInvalidTask):
		return "Invalid task fields"
	default:
		return "Task write failed; verify current state before retrying"
	}
}
