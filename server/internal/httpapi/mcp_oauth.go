package httpapi

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"html/template"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
	"golang.org/x/crypto/bcrypt"
)

type mcpOAuthStore interface {
	CreateMCPCode(context.Context, string, store.MCPCode) error
	ExchangeMCPCode(context.Context, string, string, string, string, string, string, time.Time) (store.MCPGrant, error)
	MCPGrantByToken(context.Context, string) (store.MCPGrant, error)
	RevokeMCPToken(context.Context, string, string) error
	RevokeMCPGrants(context.Context, string) error
}

type mcpOAuthResource struct {
	path  string
	scope string
	name  string
	tools func() []mcpTool
	call  func(context.Context, Config, string, string, json.RawMessage) (any, string)
}

type mcpOAuthServer struct {
	origin, clientID, redirect string
	cfg                        Config
	data                       mcpOAuthStore
	resources                  []mcpOAuthResource
	loginLimits, tokenLimits   *rateLimiter
}

const mcpAuthPath = "/api/v1/mcp-auth"
const mcpCSRF = "__Host-menwaal_mcp_csrf"

func registerMCPOAuth(mux *http.ServeMux, cfg Config) {
	if os.Getenv("MENWAAL_MCP_OAUTH_ENABLED") != "true" {
		return
	}
	origin := strings.TrimSpace(os.Getenv("MENWAAL_MCP_PUBLIC_ORIGIN"))
	client := strings.TrimSpace(os.Getenv("MENWAAL_MCP_CLIENT_ID"))
	redirect := strings.TrimSpace(os.Getenv("MENWAAL_MCP_REDIRECT_URI"))
	u, err := url.Parse(origin)
	cb, cbErr := url.Parse(redirect)
	data, ok := cfg.Store.(mcpOAuthStore)
	if !ok || err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil ||
		u.Path != "" || u.RawQuery != "" || u.Fragment != "" || (cfg.AllowedOrigin != "" && cfg.AllowedOrigin != origin) ||
		cbErr != nil || cb.Scheme != "https" || cb.Host != "chatgpt.com" || cb.User != nil ||
		cb.RawQuery != "" || cb.Fragment != "" ||
		(cb.Path != "/connector_platform_oauth_redirect" && !strings.HasPrefix(cb.Path, "/connector/oauth/")) ||
		client == "" || len(client) > 1024 || len(cfg.AuthSecret) == 0 {
		return
	}
	s := &mcpOAuthServer{
		origin: origin, clientID: client, redirect: redirect, cfg: cfg, data: data,
		resources:   []mcpOAuthResource{{"/api/v1/mcp/oauth", "menwaal:read", "menwaal", mcpTools, mcpCall}},
		loginLimits: newRateLimiter(8, time.Minute), tokenLimits: newRateLimiter(60, time.Minute),
	}
	if os.Getenv("MENWAAL_MCP_TASK_WRITE_ENABLED") == "true" {
		s.resources = append(s.resources, mcpOAuthResource{"/api/v1/mcp/tasks", "tasks:write", "menwaal-tasks", mcpTaskTools, mcpTaskCall})
	}
	s.routes(mux)
}

func (s *mcpOAuthServer) resource(value string) (mcpOAuthResource, bool) {
	for _, resource := range s.resources {
		if value == s.origin+resource.path {
			return resource, true
		}
	}
	return mcpOAuthResource{}, false
}

func (s *mcpOAuthServer) routes(mux *http.ServeMux) {
	mux.HandleFunc("GET /.well-known/oauth-authorization-server", s.metadata)
	mux.HandleFunc("GET "+mcpAuthPath+"/authorize", s.authorize)
	mux.HandleFunc("POST "+mcpAuthPath+"/authorize", s.authorize)
	mux.HandleFunc("POST "+mcpAuthPath+"/token", s.token)
	mux.HandleFunc("POST "+mcpAuthPath+"/revoke", s.revoke)
	auth := newAuthHandler(s.cfg.Store, s.cfg.AuthSecret, s.cfg.AuthTokenTTL)
	mux.HandleFunc("POST "+mcpAuthPath+"/revoke-all", func(w http.ResponseWriter, r *http.Request) {
		user, ok := auth.authenticate(w, r)
		if !ok {
			return
		}
		if err := s.data.RevokeMCPGrants(r.Context(), user.ID); err != nil {
			writeError(w, 500, "mcp_revoke_failed")
			return
		}
		w.WriteHeader(204)
	})
	for _, resource := range s.resources {
		metadataPath := "/.well-known/oauth-protected-resource" + resource.path
		mux.HandleFunc("GET "+metadataPath, func(w http.ResponseWriter, r *http.Request) {
			s.resourceMetadata(w, resource)
		})
		mux.Handle(resource.path, mcpAuthenticatedTransport(s.cfg, resource.name, resource.tools, resource.call,
			func(w http.ResponseWriter, r *http.Request) (string, bool) {
				return s.authenticate(w, r, resource)
			}))
	}
	mux.HandleFunc("GET /.well-known/oauth-protected-resource", func(w http.ResponseWriter, r *http.Request) {
		s.resourceMetadata(w, s.resources[0])
	})
}

func (s *mcpOAuthServer) metadata(w http.ResponseWriter, _ *http.Request) {
	scopes := []string{}
	for _, resource := range s.resources {
		scopes = append(scopes, resource.scope)
	}
	writeJSON(w, 200, map[string]any{
		"issuer": s.origin, "authorization_endpoint": s.origin + mcpAuthPath + "/authorize",
		"token_endpoint": s.origin + mcpAuthPath + "/token", "revocation_endpoint": s.origin + mcpAuthPath + "/revoke",
		"response_types_supported": []string{"code"}, "grant_types_supported": []string{"authorization_code"},
		"token_endpoint_auth_methods_supported": []string{"none"}, "revocation_endpoint_auth_methods_supported": []string{"none"},
		"code_challenge_methods_supported": []string{"S256"}, "scopes_supported": scopes,
		"authorization_response_iss_parameter_supported": true,
	})
}

func (s *mcpOAuthServer) resourceMetadata(w http.ResponseWriter, resource mcpOAuthResource) {
	writeJSON(w, 200, map[string]any{"resource": s.origin + resource.path,
		"authorization_servers": []string{s.origin}, "scopes_supported": []string{resource.scope},
		"bearer_methods_supported": []string{"header"}})
}

func (s *mcpOAuthServer) authenticate(w http.ResponseWriter, r *http.Request, resource mcpOAuthResource) (string, bool) {
	token, present := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if present && len(token) == 43 {
		grant, err := s.data.MCPGrantByToken(r.Context(), refreshDigest(token))
		if err == nil && grant.OwnerID != "" && grant.ClientID == s.clientID &&
			grant.Resource == s.origin+resource.path && grant.Scope == resource.scope {
			return grant.OwnerID, true
		}
	}
	w.Header().Set("WWW-Authenticate", `Bearer resource_metadata="`+s.origin+"/.well-known/oauth-protected-resource"+resource.path+`", scope="`+resource.scope+`"`)
	w.WriteHeader(401)
	return "", false
}

var mcpVerifier = regexp.MustCompile(`^[A-Za-z0-9._~-]{43,128}$`)

func mcpChallenge(verifier string) string {
	digest := sha256.Sum256([]byte(verifier))
	return base64.RawURLEncoding.EncodeToString(digest[:])
}

func mcpValidChallenge(challenge string) bool {
	raw, err := base64.RawURLEncoding.DecodeString(challenge)
	return err == nil && len(raw) == 32 && base64.RawURLEncoding.EncodeToString(raw) == challenge
}

type mcpAuthorizeRequest struct {
	ClientID, RedirectURI, Resource, Scope, Challenge, State, CSRF string
}

func mcpSingleValues(v url.Values) bool {
	for _, values := range v {
		if len(values) != 1 {
			return false
		}
	}
	return true
}

func (s *mcpOAuthServer) authorizationRequest(v url.Values) (mcpAuthorizeRequest, bool) {
	p := mcpAuthorizeRequest{ClientID: v.Get("client_id"), RedirectURI: v.Get("redirect_uri"),
		Resource: v.Get("resource"), Scope: v.Get("scope"), Challenge: v.Get("code_challenge"), State: v.Get("state")}
	resource, ok := s.resource(p.Resource)
	if p.Scope == "" {
		p.Scope = resource.scope
	}
	return p, ok && mcpSingleValues(v) && p.ClientID == s.clientID && p.RedirectURI == s.redirect &&
		p.Scope == resource.scope && v.Get("response_type") == "code" &&
		v.Get("code_challenge_method") == "S256" && mcpValidChallenge(p.Challenge) && len(p.State) <= 1024
}

var mcpConsentPage = template.Must(template.New("mcp-consent").Parse(`<!doctype html>
<html lang="fa" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>اتصال منوال</title><body><main>
<h1>اتصال منوال به ChatGPT</h1>
<p>دسترسی درخواستی: {{.Scope}}</p>
<p>با ورود و انتخاب تأیید، اجازه دسترسی فوق را به کلاینت از پیش ثبت‌شده می‌دهید. گذرواژه فقط به منوال ارسال می‌شود.</p>
<form method="post" action="/api/v1/mcp-auth/authorize">
<input type="hidden" name="client_id" value="{{.ClientID}}">
<input type="hidden" name="redirect_uri" value="{{.RedirectURI}}">
<input type="hidden" name="resource" value="{{.Resource}}">
<input type="hidden" name="scope" value="{{.Scope}}">
<input type="hidden" name="code_challenge" value="{{.Challenge}}">
<input type="hidden" name="code_challenge_method" value="S256">
<input type="hidden" name="response_type" value="code">
<input type="hidden" name="state" value="{{.State}}">
<input type="hidden" name="csrf" value="{{.CSRF}}">
<p><label>ایمیل <input type="email" name="email" autocomplete="username" required></label></p>
<p><label>گذرواژه <input type="password" name="password" autocomplete="current-password" required></label></p>
<button name="decision" value="allow">ورود و تأیید دسترسی</button>
<button name="decision" value="deny" formnovalidate>رد دسترسی</button>
</form></main></body></html>`))

func (s *mcpOAuthServer) authorize(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("X-Frame-Options", "DENY")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
	if r.Method == http.MethodPost {
		r.Body = http.MaxBytesReader(w, r.Body, 16<<10)
		if r.ParseForm() != nil || r.URL.RawQuery != "" {
			writeError(w, 400, "invalid_request")
			return
		}
	} else if len(r.URL.RawQuery) > 8192 || r.ParseForm() != nil {
		writeError(w, 400, "invalid_request")
		return
	}
	p, ok := s.authorizationRequest(r.Form)
	if !ok {
		writeError(w, 400, "invalid_request")
		return
	}
	if r.Method == http.MethodGet {
		nonce, err := newRefreshToken()
		if err != nil {
			writeError(w, 500, "server_error")
			return
		}
		p.CSRF = nonce
		http.SetCookie(w, &http.Cookie{Name: mcpCSRF, Value: nonce, Path: "/", Secure: true, HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: 300})
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_ = mcpConsentPage.Execute(w, p)
		return
	}
	cookie, err := r.Cookie(mcpCSRF)
	if err != nil || len(cookie.Value) != 43 || subtle.ConstantTimeCompare([]byte(cookie.Value), []byte(r.Form.Get("csrf"))) != 1 ||
		(r.Header.Get("Origin") != "" && r.Header.Get("Origin") != s.origin) {
		writeError(w, 403, "invalid_consent")
		return
	}
	http.SetCookie(w, &http.Cookie{Name: mcpCSRF, Value: "", Path: "/", Secure: true, HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	if r.Form.Get("decision") == "deny" {
		s.redirectResult(w, r, p, "error", "access_denied")
		return
	}
	if r.Form.Get("decision") != "allow" {
		writeError(w, 400, "invalid_consent")
		return
	}
	email := store.NormalizeEmail(r.Form.Get("email"))
	password := r.Form.Get("password")
	if !s.loginLimits.allow(clientKey(r, "mcp-login")) || !s.loginLimits.allow("mcp-account:"+email) {
		writeError(w, 429, "rate_limited")
		return
	}
	if validateAuthRequest(authRequest{Email: email, Password: password}) != "" {
		writeError(w, 400, "invalid_credentials")
		return
	}
	user, err := s.cfg.Store.UserByEmail(r.Context(), email)
	hash := unknownAccountPasswordHash
	if err == nil {
		hash = user.PasswordHash
	}
	if bcrypt.CompareHashAndPassword([]byte(hash), []byte(password)) != nil || err != nil {
		writeError(w, 401, "invalid_credentials")
		return
	}
	code, err := newRefreshToken()
	if err != nil || s.data.CreateMCPCode(r.Context(), refreshDigest(code), store.MCPCode{
		MCPGrant:    store.MCPGrant{OwnerID: user.ID, ClientID: p.ClientID, Resource: p.Resource, Scope: p.Scope},
		RedirectURI: p.RedirectURI, Challenge: p.Challenge, ExpiresAt: time.Now().Add(5 * time.Minute),
	}) != nil {
		writeError(w, 500, "server_error")
		return
	}
	s.redirectResult(w, r, p, "code", code)
}

func (s *mcpOAuthServer) redirectResult(w http.ResponseWriter, r *http.Request, p mcpAuthorizeRequest, key, value string) {
	u, _ := url.Parse(s.redirect)
	query := u.Query()
	query.Set(key, value)
	query.Set("iss", s.origin)
	if p.State != "" {
		query.Set("state", p.State)
	}
	u.RawQuery = query.Encode()
	http.Redirect(w, r, u.String(), http.StatusSeeOther)
}

func (s *mcpOAuthServer) form(w http.ResponseWriter, r *http.Request) bool {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Pragma", "no-cache")
	if !s.tokenLimits.allow(clientKey(r, "mcp-token")) {
		writeError(w, 429, "rate_limited")
		return false
	}
	r.Body = http.MaxBytesReader(w, r.Body, 16<<10)
	if r.ParseForm() != nil || r.URL.RawQuery != "" || !mcpSingleValues(r.PostForm) {
		writeError(w, 400, "invalid_request")
		return false
	}
	if r.PostForm.Get("client_id") != s.clientID || r.PostForm.Get("client_secret") != "" || r.Header.Get("Authorization") != "" {
		writeError(w, 400, "invalid_client")
		return false
	}
	return true
}

func (s *mcpOAuthServer) token(w http.ResponseWriter, r *http.Request) {
	if !s.form(w, r) {
		return
	}
	v := r.PostForm
	if v.Get("grant_type") != "authorization_code" {
		writeError(w, 400, "unsupported_grant_type")
		return
	}
	resource, ok := s.resource(v.Get("resource"))
	if !ok {
		writeError(w, 400, "invalid_target")
		return
	}
	if v.Get("redirect_uri") != s.redirect || !mcpVerifier.MatchString(v.Get("code_verifier")) || len(v.Get("code")) != 43 {
		writeError(w, 400, "invalid_grant")
		return
	}
	token, err := newRefreshToken()
	if err != nil {
		writeError(w, 500, "server_error")
		return
	}
	grant, err := s.data.ExchangeMCPCode(r.Context(), refreshDigest(v.Get("code")), s.clientID, s.redirect,
		s.origin+resource.path, mcpChallenge(v.Get("code_verifier")), refreshDigest(token), time.Now().Add(time.Hour))
	if err != nil || grant.Scope != resource.scope {
		writeError(w, 400, "invalid_grant")
		return
	}
	writeJSON(w, 200, map[string]any{"access_token": token, "token_type": "Bearer", "expires_in": 3600, "scope": grant.Scope})
}

func (s *mcpOAuthServer) revoke(w http.ResponseWriter, r *http.Request) {
	if !s.form(w, r) {
		return
	}
	if len(r.PostForm.Get("token")) == 43 {
		if err := s.data.RevokeMCPToken(r.Context(), refreshDigest(r.PostForm.Get("token")), s.clientID); err != nil {
			writeError(w, 500, "server_error")
			return
		}
	}
	w.WriteHeader(200)
}
