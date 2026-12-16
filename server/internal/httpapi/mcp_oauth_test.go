package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

const oauthTestOrigin = "https://menwaal.example"
const oauthTestClient = "menwaal-test-client"
const oauthTestRedirect = "https://chatgpt.com/connector_platform_oauth_redirect"
const oauthTestVerifier = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"

func setupMCPTestOAuth(t *testing.T) *dbAPI {
	t.Helper()
	t.Setenv("MENWAAL_MCP_OAUTH_ENABLED", "true")
	t.Setenv("MENWAAL_MCP_PUBLIC_ORIGIN", oauthTestOrigin)
	t.Setenv("MENWAAL_MCP_CLIENT_ID", oauthTestClient)
	t.Setenv("MENWAAL_MCP_REDIRECT_URI", oauthTestRedirect)
	return newDBAPI(t)
}

func oauthRequest(api *dbAPI, method, path string, form url.Values, cookie *http.Cookie, token string) *httptest.ResponseRecorder {
	api.t.Helper()
	var body string
	if method == http.MethodGet && form != nil {
		path += "?" + form.Encode()
	} else if form != nil {
		body = form.Encode()
	}
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	if method == http.MethodPost {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	if cookie != nil {
		req.AddCookie(cookie)
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	api.handler.ServeHTTP(rec, req)
	return rec
}

func oauthCode(t *testing.T, api *dbAPI, email, path, scope string) url.Values {
	t.Helper()
	form := url.Values{
		"client_id": {oauthTestClient}, "redirect_uri": {oauthTestRedirect},
		"resource": {oauthTestOrigin + path}, "scope": {scope},
		"response_type": {"code"}, "code_challenge_method": {"S256"},
		"code_challenge": {mcpChallenge(oauthTestVerifier)}, "state": {"test-state"},
	}
	rec := oauthRequest(api, "GET", mcpAuthPath+"/authorize", form, nil, "")
	if rec.Code != 200 || len(rec.Result().Cookies()) != 1 || !strings.Contains(rec.Body.String(), scope) {
		t.Fatalf("consent page: %d %s", rec.Code, rec.Body)
	}
	cookie := rec.Result().Cookies()[0]
	if !cookie.Secure || !cookie.HttpOnly || cookie.SameSite != http.SameSiteStrictMode {
		t.Fatal("insecure consent cookie")
	}
	form.Set("csrf", cookie.Value)
	form.Set("decision", "allow")
	form.Set("email", email)
	form.Set("password", "long-enough")
	if r := oauthRequest(api, "POST", mcpAuthPath+"/authorize", form, nil, ""); r.Code != 403 {
		t.Fatal("consent without CSRF cookie accepted")
	}
	rec = oauthRequest(api, "POST", mcpAuthPath+"/authorize", form, cookie, "")
	redirect, err := url.Parse(rec.Header().Get("Location"))
	if rec.Code != 303 || err != nil || redirect.Query().Get("state") != "test-state" ||
		redirect.Query().Get("iss") != oauthTestOrigin || redirect.Query().Get("code") == "" {
		t.Fatalf("authorize: %d %s %s", rec.Code, rec.Header().Get("Location"), rec.Body)
	}
	return url.Values{
		"grant_type": {"authorization_code"}, "client_id": {oauthTestClient},
		"redirect_uri": {oauthTestRedirect}, "resource": {oauthTestOrigin + path},
		"code_verifier": {oauthTestVerifier}, "code": {redirect.Query().Get("code")},
	}
}

func oauthExchange(t *testing.T, api *dbAPI, form url.Values) string {
	t.Helper()
	rec := oauthRequest(api, "POST", mcpAuthPath+"/token", form, nil, "")
	var response struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int    `json:"expires_in"`
	}
	if rec.Code != 200 || json.Unmarshal(rec.Body.Bytes(), &response) != nil ||
		len(response.AccessToken) != 43 || response.ExpiresIn != 3600 {
		t.Fatalf("exchange: %d %s", rec.Code, rec.Body)
	}
	return response.AccessToken
}

func TestMCPOAuthReadFlow(t *testing.T) {
	api := setupMCPTestOAuth(t)
	alice := api.register("mcp-alice@example.com")
	bob := api.register("mcp-bob@example.com")
	const path = "/api/v1/mcp/oauth"
	const scope = "menwaal:read"
	for _, token := range []string{"", alice} {
		rec := httptest.NewRecorder()
		req := httptest.NewRequest("POST", path, strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"tools/list"}`))
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		api.handler.ServeHTTP(rec, req)
		if rec.Code != 401 || !strings.Contains(rec.Header().Get("WWW-Authenticate"), "resource_metadata") {
			t.Fatal("missing OAuth challenge or accepted ordinary API token")
		}
	}
	var metadata map[string]any
	if code := api.do("GET", "/.well-known/oauth-protected-resource"+path, "", nil, &metadata); code != 200 || metadata["resource"] != oauthTestOrigin+path {
		t.Fatal("resource metadata", code, metadata)
	}
	if code := api.do("GET", "/.well-known/oauth-authorization-server", "", nil, &metadata); code != 200 || metadata["issuer"] != oauthTestOrigin {
		t.Fatal("authorization metadata", code, metadata)
	}
	for _, entry := range []struct{ token, title string }{{alice, "Alice only"}, {bob, "Bob secret"}} {
		if code := api.do("POST", "/api/v1/tasks", entry.token, map[string]any{
			"title": entry.title, "due": map[string]string{"date": "2027-01-01"},
		}, nil); code != 201 {
			t.Fatal("create dated task", code)
		}
	}
	for _, entry := range []struct{ token, title string }{{alice, "Alice event"}, {bob, "Bob event"}} {
		if code := api.do("POST", "/api/v1/events", entry.token, map[string]any{
			"title": entry.title, "start_at": "2027-01-01T10:00:00Z", "end_at": "2027-01-01T11:00:00Z", "time_zone": "UTC",
		}, nil); code != 201 {
			t.Fatal("create event", code)
		}
	}
	for _, entry := range []struct{ token, title string }{{alice, "Alice habit"}, {bob, "Bob habit"}} {
		if code := api.do("POST", "/api/v1/habits", entry.token, map[string]any{"name": entry.title}, nil); code != 201 {
			t.Fatal("create habit", code)
		}
	}
	form := oauthCode(t, api, "mcp-alice@example.com", path, scope)
	form.Set("code_verifier", strings.Repeat("x", 43))
	if rec := oauthRequest(api, "POST", mcpAuthPath+"/token", form, nil, ""); rec.Code != 400 {
		t.Fatal("wrong PKCE verifier accepted")
	}
	form.Set("code_verifier", oauthTestVerifier)
	form.Set("resource", oauthTestOrigin+"/wrong")
	if rec := oauthRequest(api, "POST", mcpAuthPath+"/token", form, nil, ""); rec.Code != 400 {
		t.Fatal("wrong resource accepted")
	}
	form.Set("resource", oauthTestOrigin+path)
	token := oauthExchange(t, api, form)
	if rec := oauthRequest(api, "POST", mcpAuthPath+"/token", form, nil, ""); rec.Code != 400 {
		t.Fatal("code replay accepted")
	}
	const read = `{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_due_tasks","arguments":{"from":"2027-01-01","to":"2027-01-02"}}}`
	var result map[string]any
	if code := api.do("POST", path, token, read, &result); code != 200 {
		t.Fatal("read", code)
	}
	raw, _ := json.Marshal(result)
	if !strings.Contains(string(raw), "Alice only") || strings.Contains(string(raw), "Bob secret") {
		t.Fatal("owner isolation failure", string(raw))
	}
	for _, check := range []struct{ call, own, foreign string }{
		{`{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"list_calendar_events","arguments":{"from":"2027-01-01T00:00:00Z","to":"2027-01-02T00:00:00Z"}}}`, "Alice event", "Bob event"},
		{`{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"list_habits","arguments":{}}}`, "Alice habit", "Bob habit"},
	} {
		if code := api.do("POST", path, token, check.call, &result); code != 200 {
			t.Fatal("read", code)
		}
		raw, _ = json.Marshal(result)
		if !strings.Contains(string(raw), check.own) || strings.Contains(string(raw), check.foreign) {
			t.Fatal("owner isolation failure", string(raw))
		}
	}
	const write = `{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"create_task","arguments":{}}}`
	if code := api.do("POST", path, token, write, &result); code != 200 {
		t.Fatal("unexpected response", code)
	}
	raw, _ = json.Marshal(result)
	if !strings.Contains(string(raw), "Unknown tool") {
		t.Fatal("read scope exposes writes", string(raw))
	}
	if code := api.do("GET", "/api/v1/me", token, nil, nil); code != 401 {
		t.Fatal("MCP token authenticated to normal API", code)
	}
	if code := api.do("POST", mcpAuthPath+"/revoke-all", bob, nil, nil); code != 204 {
		t.Fatal("bob revocation", code)
	}
	if code := api.do("POST", path, token, read, nil); code != 200 {
		t.Fatal("foreign revocation affected Alice", code)
	}
	if code := api.do("POST", mcpAuthPath+"/revoke-all", alice, nil, nil); code != 204 {
		t.Fatal("revocation", code)
	}
	if code := api.do("POST", path, token, read, nil); code != 401 {
		t.Fatal("revoked token accepted", code)
	}
}
