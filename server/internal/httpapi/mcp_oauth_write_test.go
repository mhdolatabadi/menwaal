package httpapi

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestMCPOAuthWriteFlow(t *testing.T) {
	t.Setenv("MENWAAL_MCP_TASK_WRITE_ENABLED", "true")
	api := setupMCPTestOAuth(t)
	alice := api.register("mcp-write-alice@example.com")
	bob := api.register("mcp-write-bob@example.com")
	project := api.createProject(alice, map[string]any{"name": "Graduation"})
	foreign := api.createProject(bob, map[string]any{"name": "Private"})
	foreignTask := api.createTask(bob, foreign.ID, "Bob private")
	const readPath = "/api/v1/mcp/oauth"
	const writePath = "/api/v1/mcp/tasks"
	readToken := oauthExchange(t, api, oauthCode(t, api, "mcp-write-alice@example.com", readPath, "menwaal:read"))
	writeForm := oauthCode(t, api, "mcp-write-alice@example.com", writePath, "tasks:write")
	writeForm.Set("resource", oauthTestOrigin+readPath)
	if rec := oauthRequest(api, "POST", mcpAuthPath+"/token", writeForm, nil, ""); rec.Code != 400 {
		t.Fatal("code accepted for different supported resource")
	}
	writeForm.Set("resource", oauthTestOrigin+writePath)
	writeToken := oauthExchange(t, api, writeForm)
	call := func(path, token, name string, args map[string]any, status int) string {
		t.Helper()
		var result map[string]any
		body := map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/call",
			"params": map[string]any{"name": name, "arguments": args}}
		if code := api.do("POST", path, token, body, &result); code != status {
			t.Fatalf("%s: %d != %d", name, code, status)
		}
		raw, _ := json.Marshal(result)
		return string(raw)
	}
	create := map[string]any{"project_id": project.ID, "title": "Study", "request_key": "graduation-import-001", "deadline": "2027-01-03", "description": "Estimate: 30 minutes"}
	// The unauthorized response has an empty body; dbAPI.do handles that.
	call(writePath, readToken, "create_task", create, 401)
	call(readPath, writeToken, "list_habits", map[string]any{}, 401)
	if raw := call(writePath, writeToken, "list_projects", map[string]any{}, 200); !strings.Contains(raw, "Graduation") || strings.Contains(raw, "Private") {
		t.Fatal("project isolation", raw)
	}
	for range 2 {
		if raw := call(writePath, writeToken, "create_task", create, 200); strings.Contains(raw, "isError") || !strings.Contains(raw, "Study") {
			t.Fatal("create or retry failed", raw)
		}
	}
	var tasks taskList
	if code := api.do("GET", "/api/v1/tasks?projectId="+project.ID, alice, nil, &tasks); code != 200 || len(tasks.Tasks) != 1 {
		t.Fatal("retry created a duplicate", code, tasks)
	}
	task := tasks.Tasks[0]
	if task.Deadline == nil || *task.Deadline != "2027-01-03" {
		t.Fatal("deadline lost", task)
	}
	if raw := call(writePath, writeToken, "update_task", map[string]any{"task_id": task.ID, "changes": map[string]any{"title": "Study now"}}, 200); strings.Contains(raw, "isError") || !strings.Contains(raw, "Study now") {
		t.Fatal("update failed", raw)
	}
	if raw := call(writePath, writeToken, "create_task", map[string]any{"project_id": foreign.ID, "title": "Wrong", "request_key": "graduation-import-002"}, 200); !strings.Contains(raw, "isError") {
		t.Fatal("foreign project write accepted", raw)
	}
	if raw := call(writePath, writeToken, "update_task", map[string]any{"task_id": foreignTask.ID, "changes": map[string]any{"title": "Wrong"}}, 200); !strings.Contains(raw, "isError") {
		t.Fatal("foreign task write accepted", raw)
	}
	if raw := call(writePath, writeToken, "delete_task", map[string]any{"task_id": task.ID}, 200); !strings.Contains(raw, "Unknown tool") {
		t.Fatal("delete exposed", raw)
	}
	if code := api.do("POST", mcpAuthPath+"/revoke-all", alice, nil, nil); code != 204 {
		t.Fatal("revoke", code)
	}
	call(writePath, writeToken, "create_task", create, 401)
}
