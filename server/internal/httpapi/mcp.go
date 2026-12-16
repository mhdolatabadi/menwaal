package httpapi

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"strings"
	"time"

	cal "github.com/mhdolatabadi/menwaal/server/internal/calendar"
)

type mcpRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params"`
}

type mcpTool struct {
	Name        string         `json:"name"`
	Description string         `json:"description"`
	InputSchema map[string]any `json:"inputSchema"`
	Annotations map[string]any `json:"annotations"`
}

func mcpTools() []mcpTool {
	window := func(format string) map[string]any {
		return map[string]any{"type": "object", "properties": map[string]any{
			"from": map[string]any{"type": "string", "format": format},
			"to":   map[string]any{"type": "string", "format": format},
		}, "required": []string{"from", "to"}, "additionalProperties": false}
	}
	empty := map[string]any{"type": "object", "additionalProperties": false}
	read := map[string]any{"readOnlyHint": true, "destructiveHint": false, "openWorldHint": false}
	return []mcpTool{
		{"list_calendar_events", "Read native, bridged and selected connected calendars. RFC3339 boundaries; inspect source errors before assuming a free slot.", window("date-time"), read},
		{"list_due_tasks", "Read incomplete dated tasks across projects, inclusive YYYY-MM-DD dates.", window("date"), read},
		{"list_habits", "Read the account's habits and available entries.", empty, read},
	}
}

// Opt-in single-account development transport. The dedicated credential cannot
// authenticate to the normal API. Production ChatGPT OAuth is a separate step.
func registerReadOnlyMCP(mux *http.ServeMux, cfg Config) {
	owner := strings.TrimSpace(os.Getenv("MENWAAL_MCP_OWNER_ID"))
	digest, err := hex.DecodeString(os.Getenv("MENWAAL_MCP_TOKEN_SHA256"))
	if owner == "" || err != nil || len(digest) != sha256.Size || cfg.Store == nil {
		return
	}
	mux.Handle("/api/v1/mcp", readOnlyMCP(cfg, owner, digest))
}

func readOnlyMCP(cfg Config, owner string, digest []byte) http.Handler {
	return mcpTransport(cfg, owner, digest, "menwaal-readonly", mcpTools, mcpCall)
}

func mcpTransport(cfg Config, owner string, digest []byte, serverName string, tools func() []mcpTool, call func(context.Context, Config, string, string, json.RawMessage) (any, string)) http.Handler {
	return mcpAuthenticatedTransport(cfg, serverName, tools, call, func(w http.ResponseWriter, r *http.Request) (string, bool) {
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		sum := sha256.Sum256([]byte(token))
		if !ok || len(token) < 32 || subtle.ConstantTimeCompare(sum[:], digest) != 1 {
			w.Header().Set("WWW-Authenticate", "Bearer")
			w.WriteHeader(http.StatusUnauthorized)
			return "", false
		}
		return owner, true
	})
}

func mcpAuthenticatedTransport(cfg Config, serverName string, tools func() []mcpTool, call func(context.Context, Config, string, string, json.RawMessage) (any, string), authenticate func(http.ResponseWriter, *http.Request) (string, bool)) http.Handler {
	limits := newRateLimiter(30, time.Minute)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if origin := r.Header.Get("Origin"); origin != "" && (cfg.AllowedOrigin == "" || origin != cfg.AllowedOrigin) {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		owner, ok := authenticate(w, r)
		if !ok {
			return
		}
		if r.Method != http.MethodPost {
			w.Header().Set("Allow", "POST")
			w.WriteHeader(http.StatusMethodNotAllowed)
			return
		}
		if !limits.allow(owner) {
			w.WriteHeader(http.StatusTooManyRequests)
			return
		}
		if _, err := cfg.Store.UserByID(r.Context(), owner); err != nil {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
		defer cancel()
		var req mcpRequest
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10))
		if err := dec.Decode(&req); err != nil {
			mcpError(w, nil, -32700, "Parse error")
			return
		}
		if err := dec.Decode(new(any)); err != io.EOF {
			mcpError(w, nil, -32600, "Invalid request")
			return
		}
		if req.JSONRPC != "2.0" || req.Method == "" {
			mcpError(w, req.ID, -32600, "Invalid request")
			return
		}
		if len(req.ID) == 0 {
			w.WriteHeader(http.StatusAccepted)
			return
		}
		switch req.Method {
		case "initialize":
			var p struct {
				ProtocolVersion string `json:"protocolVersion"`
			}
			_ = json.Unmarshal(req.Params, &p)
			version := "2025-03-26"
			if p.ProtocolVersion == "2025-06-18" || p.ProtocolVersion == "2025-11-25" {
				version = p.ProtocolVersion
			}
			mcpResult(w, req.ID, map[string]any{"protocolVersion": version, "capabilities": map[string]any{"tools": map[string]any{}}, "serverInfo": map[string]string{"name": serverName, "version": "0.1.0"}})
		case "ping":
			mcpResult(w, req.ID, map[string]any{})
		case "tools/list":
			mcpResult(w, req.ID, map[string]any{"tools": tools()})
		case "tools/call":
			var p struct {
				Name      string          `json:"name"`
				Arguments json.RawMessage `json:"arguments"`
			}
			if json.Unmarshal(req.Params, &p) != nil || p.Name == "" {
				mcpError(w, req.ID, -32602, "Invalid params")
				return
			}
			// Reject tools outside the authenticated resource's advertised list
			// before inspecting their arguments or calling any storage method.
			allowed := false
			for _, tool := range tools() {
				if tool.Name == p.Name {
					allowed = true
					break
				}
			}
			if !allowed {
				mcpResult(w, req.ID, map[string]any{"isError": true, "content": []map[string]string{{"type": "text", "text": "Unknown tool"}}})
				return
			}
			result, err := call(ctx, cfg, owner, p.Name, p.Arguments)
			if err != "" {
				mcpResult(w, req.ID, map[string]any{"isError": true, "content": []map[string]string{{"type": "text", "text": err}}})
				return
			}
			raw, e := json.Marshal(result)
			if e != nil || len(raw) > 2<<20 {
				mcpError(w, req.ID, -32603, "Result unavailable or too large; use a smaller date range")
				return
			}
			mcpResult(w, req.ID, map[string]any{"content": []map[string]string{{"type": "text", "text": string(raw)}}})
		default:
			mcpError(w, req.ID, -32601, "Method not found")
		}
	})
}

func mcpResult(w http.ResponseWriter, id json.RawMessage, result any) {
	writeJSON(w, http.StatusOK, map[string]any{"jsonrpc": "2.0", "id": id, "result": result})
}
func mcpError(w http.ResponseWriter, id json.RawMessage, code int, message string) {
	writeJSON(w, http.StatusOK, map[string]any{"jsonrpc": "2.0", "id": id, "error": map[string]any{"code": code, "message": message}})
}

func mcpCall(ctx context.Context, cfg Config, owner, name string, args json.RawMessage) (any, string) {
	var p struct {
		From string `json:"from"`
		To   string `json:"to"`
	}
	if len(args) > 0 {
		d := json.NewDecoder(strings.NewReader(string(args)))
		d.DisallowUnknownFields()
		if d.Decode(&p) != nil {
			return nil, "Invalid arguments"
		}
	}
	switch name {
	case "list_calendar_events":
		from, e1 := time.Parse(time.RFC3339, p.From)
		to, e2 := time.Parse(time.RFC3339, p.To)
		if e1 != nil || e2 != nil || !to.After(from) || to.Sub(from) > 31*24*time.Hour {
			return nil, "Provide RFC3339 boundaries within 31 days"
		}
		out := map[string]any{}
		failures := []string{}
		if s, ok := cfg.Store.(calendarEventsStore); ok {
			if v, e := s.ListCalendarEvents(ctx, owner, from, to); e == nil {
				out["native"] = v
			} else {
				failures = append(failures, "native")
			}
		} else {
			failures = append(failures, "native")
		}
		if s, ok := cfg.Store.(calendarFeedsStore); ok {
			if v, e := s.ListCalendarFeedEvents(ctx, owner, from, to); e == nil {
				out["feeds"] = v
			} else {
				failures = append(failures, "feeds")
			}
		} else {
			failures = append(failures, "feeds")
		}
		connected := map[string][]cal.Event{}
		if cfg.Calendar != nil {
			if cs, e := cfg.Calendar.Connections(ctx, owner); e == nil {
				for _, c := range cs {
					if v, e := cfg.Calendar.Events(ctx, owner, c.ID, from, to); e == nil {
						connected[c.ID] = v
					} else {
						failures = append(failures, "connection:"+c.ID)
					}
				}
			} else {
				failures = append(failures, "connections")
			}
		}
		out["connected"] = connected
		out["failed_sources"] = failures
		out["complete"] = len(failures) == 0
		return out, ""
	case "list_due_tasks":
		from, e1 := time.Parse("2006-01-02", p.From)
		to, e2 := time.Parse("2006-01-02", p.To)
		if e1 != nil || e2 != nil || to.Before(from) || to.Sub(from) > 31*24*time.Hour {
			return nil, "Provide YYYY-MM-DD dates within 31 days"
		}
		s := cfg.TaskStore
		if s == nil {
			s, _ = cfg.Store.(tasksStore)
		}
		if s != nil {
			if v, e := s.ListDueTasks(ctx, owner, p.From, p.To); e == nil {
				return map[string]any{"tasks": v}, ""
			}
		}
		return nil, "Tasks unavailable"
	case "list_habits":
		if p.From != "" || p.To != "" {
			return nil, "This tool takes no arguments"
		}
		if s, ok := cfg.Store.(habitsStore); ok {
			if v, e := s.ListHabits(ctx, owner); e == nil {
				return map[string]any{"habits": v}, ""
			}
		}
		return nil, "Habits unavailable"
	default:
		return nil, "Unknown tool"
	}
}
