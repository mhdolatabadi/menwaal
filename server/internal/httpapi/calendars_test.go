package httpapi

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	cal "github.com/mhdolatabadi/menwaal/server/internal/calendar"
	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

type calendarProvider struct {
	verifier, challenge string
	reads               int
	revokeFail          bool
	writeRequested      bool
	grantWrite          bool
	syncEvent           cal.GoogleSyncEvent
	syncInserts         int
}

func (p *calendarProvider) AuthorizeURL(state, challenge string, consent, writeAccess bool) string {
	p.challenge = challenge
	p.writeRequested = writeAccess
	return "https://accounts.google.com/consent?state=" + state
}
func (p *calendarProvider) Exchange(_ context.Context, code, verifier string) (cal.Token, error) {
	p.verifier = verifier
	if code != "valid-code" {
		return cal.Token{}, cal.ErrReconnect
	}
	scope := cal.EventsScope
	if p.grantWrite {
		scope = cal.EventsWriteScope
	}
	return cal.Token{Access: "private-access", Refresh: "private-refresh", Scope: cal.ListScope + " " + scope, Expiry: time.Now().Add(time.Hour)}, nil
}
func (p *calendarProvider) Refresh(_ context.Context, t cal.Token) (cal.Token, error) { return t, nil }
func (p *calendarProvider) Revoke(context.Context, cal.Token) error {
	if p.revokeFail {
		return errors.New("provider offline")
	}
	return nil
}
func (p *calendarProvider) Calendars(context.Context, cal.Token, string) ([]cal.Calendar, string, error) {
	p.reads++
	return []cal.Calendar{{ProviderID: "private-google-id", Title: "کار", TimeZone: "Asia/Tehran"}}, "", nil
}
func (p *calendarProvider) Events(context.Context, cal.Token, string, time.Time, time.Time, string) ([]cal.Event, string, error) {
	return []cal.Event{{ID: "google-event", Title: "جلسه", Start: cal.Moment{Date: "2026-10-25"}, End: cal.Moment{Date: "2026-10-27"}}}, "", nil
}
func (p *calendarProvider) FetchSyncEvent(context.Context, cal.Token, string, string, string) (cal.GoogleSyncEvent, error) {
	if p.syncEvent.ETag == "" {
		return cal.GoogleSyncEvent{}, cal.ErrRemoteGone
	}
	return p.syncEvent, nil
}

func (p *calendarProvider) InsertSyncEvent(_ context.Context, _ cal.Token, _, id string, fields cal.SyncFields) (cal.GoogleSyncEvent, error) {
	p.syncInserts++
	p.syncEvent = cal.GoogleSyncEvent{SyncFields: fields, ETag: "first", Marker: id}
	return p.syncEvent, nil
}

func (p *calendarProvider) PatchSyncEvent(_ context.Context, _ cal.Token, _, _, etag string, fields cal.SyncFields) (cal.GoogleSyncEvent, error) {
	if p.syncEvent.ETag != etag {
		return cal.GoogleSyncEvent{}, cal.ErrSyncConflict
	}
	p.syncEvent.ETag, p.syncEvent.SyncFields = "patched", fields
	return p.syncEvent, nil
}

func newCalendarAPI(t *testing.T, writeConsentEnabled bool) (*dbAPI, *calendarProvider) {
	t.Helper()
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL is not set")
	}
	ctx := context.Background()
	pool, e := pgxpool.New(ctx, dsn)
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(pool.Close)
	if _, e = pool.Exec(ctx, `DROP SCHEMA public CASCADE;CREATE SCHEMA public`); e != nil {
		t.Fatal(e)
	}
	if e = store.Migrate(ctx, pool); e != nil {
		t.Fatal(e)
	}
	data := store.New(pool)
	provider := &calendarProvider{}
	config := cal.Config{WriteConsentEnabled: writeConsentEnabled, ClientID: "client", ClientSecret: "secret", CallbackURL: "https://api.example/api/v1/calendar-connections/google/callback", WebReturnURL: "https://app.example/", AndroidReturnURL: "https://app.example/calendar-return", KeyID: "one", Keys: map[string][]byte{"one": make([]byte, 32)}}
	return &dbAPI{t: t, handler: NewHandler(Config{Store: data, AuthSecret: []byte("test-secret"), Calendar: &cal.Service{Repo: data, Provider: provider, Config: config}})}, provider
}
func TestCalendarDisabledIsAuthenticatedAndExplicit(t *testing.T) {
	api := &dbAPI{t: t, handler: NewHandler(Config{Store: newFakeUsers(), AuthSecret: []byte("test-secret")})}
	token := api.register("calendar-disabled@example.com")
	if code := api.do("GET", "/api/v1/calendar-connections", "", nil, nil); code != 401 {
		t.Fatal(code)
	}
	var out struct {
		Configured  bool
		Connections []cal.Connection
	}
	if code := api.do("GET", "/api/v1/calendar-connections", token, nil, &out); code != 200 || out.Configured || len(out.Connections) != 0 {
		t.Fatal(code, out)
	}
}
func TestCalendarBrokerAPIReadonlyPrivacyReplayAndRevocation(t *testing.T) {
	api, provider := newCalendarAPI(t, false)
	alice := api.register("calendar-alice@example.com")
	bob := api.register("calendar-bob@example.com")
	for _, body := range []any{map[string]any{"client": "evil", "return_url": "https://evil"}, map[string]any{"client": "web", "owner_id": "bob"}, map[string]any{"client": "web", "write_access": true}} {
		if code := api.do("POST", "/api/v1/calendar-connections/google/authorize", alice, body, nil); code != 400 {
			t.Fatal("validation", code)
		}
	}
	if code := api.do("POST", "/api/v1/calendar-connections/google/authorize", "", map[string]string{"client": "web"}, nil); code != 401 {
		t.Fatal(code)
	}
	var prepared struct {
		StartURL string `json:"start_url"`
	}
	if code := api.do("POST", "/api/v1/calendar-connections/google/authorize", alice, map[string]string{"client": "web"}, &prepared); code != 200 {
		t.Fatal(code)
	}
	startURL, e := url.Parse(prepared.StartURL)
	if e != nil || startURL.Host != "api.example" {
		t.Fatal(prepared, e)
	}
	start := httptest.NewRecorder()
	api.handler.ServeHTTP(start, httptest.NewRequest("GET", startURL.RequestURI(), nil))
	if start.Code != 303 || len(start.Result().Cookies()) != 1 {
		t.Fatal(start.Code, start.Body.String())
	}
	cookie := start.Result().Cookies()[0]
	if !cookie.Secure || !cookie.HttpOnly || cookie.SameSite != http.SameSiteLaxMode {
		t.Fatal("unsafe cookie")
	}
	authorize, _ := url.Parse(start.Header().Get("Location"))
	state := authorize.Query().Get("state")
	if len(state) != 43 {
		t.Fatal("state entropy")
	}
	callback := "/api/v1/calendar-connections/google/callback?state=" + state + "&code=valid-code"
	missing := httptest.NewRecorder()
	api.handler.ServeHTTP(missing, httptest.NewRequest("GET", callback, nil))
	if missing.Code != 400 {
		t.Fatal("cookie not required", missing.Code)
	}
	request := httptest.NewRequest("GET", callback, nil)
	request.AddCookie(cookie)
	complete := httptest.NewRecorder()
	api.handler.ServeHTTP(complete, request)
	if complete.Code != 200 {
		t.Fatal(complete.Code, complete.Body.String())
	}
	code := calendarCompletionCode(t, complete)
	completionPath := "/api/v1/calendar-connections/google/complete"
	payload := map[string]string{"completion_code": code}
	if status := api.do("POST", completionPath, bob, payload, nil); status != 404 {
		t.Fatal("foreign completion", status)
	}
	if status := api.do("POST", completionPath, alice, payload, nil); status != 200 {
		t.Fatal("complete", status)
	}
	if status := api.do("POST", completionPath, alice, payload, nil); status != 404 {
		t.Fatal("replayed completion", status)
	}
	challengeBytes := sha256.Sum256([]byte(provider.verifier))
	if provider.challenge != base64.RawURLEncoding.EncodeToString(challengeBytes[:]) {
		t.Fatal("PKCE challenge mismatch")
	}
	if len(provider.verifier) != 43 || provider.challenge == "" {
		t.Fatal("PKCE missing")
	}
	if _, e = base64.RawURLEncoding.DecodeString(provider.challenge); e != nil {
		t.Fatal("invalid challenge")
	}
	replay := httptest.NewRecorder()
	api.handler.ServeHTTP(replay, request)
	if replay.Code != 404 {
		t.Fatal("callback replay", replay.Code)
	}
	var list struct {
		Configured  bool
		Connections []cal.Connection
	}
	if code := api.do("GET", "/api/v1/calendar-connections", alice, nil, &list); code != 200 || !list.Configured || len(list.Connections) != 1 {
		t.Fatal(code, list)
	}
	id := list.Connections[0].ID
	var foreign struct{ Connections []cal.Connection }
	api.do("GET", "/api/v1/calendar-connections", bob, nil, &foreign)
	if len(foreign.Connections) != 0 {
		t.Fatal("owner list leak")
	}
	if code := api.do("GET", "/api/v1/calendar-connections/"+id+"/calendars", bob, nil, nil); code != 404 || provider.reads != 0 {
		t.Fatal("foreign provider fetch", code, provider.reads)
	}
	var choices struct {
		Calendars []cal.Calendar
		Version   int64
	}
	if code := api.do("GET", "/api/v1/calendar-connections/"+id+"/calendars", alice, nil, &choices); code != 200 || len(choices.Calendars) != 1 {
		t.Fatal(code, choices)
	}
	encoded, _ := json.Marshal(choices)
	if strings.Contains(string(encoded), "private-google-id") {
		t.Fatal("provider id exposed")
	}
	if code := api.do("PUT", "/api/v1/calendar-connections/"+id+"/selection", alice, map[string]any{"calendar_ids": []string{choices.Calendars[0].ID}, "version": choices.Version}, nil); code != 200 {
		t.Fatal(code)
	}
	var overlay struct {
		Events   []cal.Event
		Complete bool
	}
	window := "/api/v1/calendar-connections/" + id + "/events?from=2026-10-25T00:00:00Z&to=2026-10-28T00:00:00Z"
	if code := api.do("GET", window, alice, nil, &overlay); code != 200 || !overlay.Complete || len(overlay.Events) != 1 || !overlay.Events[0].ReadOnly || overlay.Events[0].End.Date != "2026-10-27" {
		t.Fatal(code, overlay)
	}
	if code := api.do("GET", "/api/v1/calendar-connections/"+id+"/events?from=2020-01-01T00:00:00Z&to=2026-01-01T00:00:00Z", alice, nil, nil); code != 400 {
		t.Fatal("range cap", code)
	}
	if code := api.do("DELETE", "/api/v1/calendar-connections/"+id, bob, nil, nil); code != 404 {
		t.Fatal("foreign delete", code)
	}
	provider.revokeFail = true
	var disconnected struct{ Disconnected, Revoked bool }
	if code := api.do("DELETE", "/api/v1/calendar-connections/"+id, alice, nil, &disconnected); code != 200 || !disconnected.Disconnected || disconnected.Revoked {
		t.Fatal(code, disconnected)
	}
	if code := api.do("GET", window, alice, nil, nil); code != 404 {
		t.Fatal("local disconnect", code)
	}
}

func calendarCompletionCode(t *testing.T, response *httptest.ResponseRecorder) string {
	t.Helper()
	_, tail, ok := strings.Cut(response.Body.String(), "id=\"completion-code\">")
	code, _, closed := strings.Cut(tail, "</code>")
	if !ok || !closed || len(code) != 43 {
		t.Fatal("missing completion code")
	}
	return code
}

func TestCalendarWriteConsentRequiresExplicitProviderGrant(t *testing.T) {
	api, provider := newCalendarAPI(t, true)
	user := api.register("calendar-write-consent@example.com")
	const authorizePath = "/api/v1/calendar-connections/google/authorize"
	const connectionsPath = "/api/v1/calendar-connections"

	runOAuth := func(writeRequested, grantWrite bool) int {
		t.Helper()
		provider.grantWrite = grantWrite
		var prepared struct {
			StartURL string `json:"start_url"`
		}
		if code := api.do("POST", authorizePath, user, map[string]any{"client": "web", "write_access": writeRequested}, &prepared); code != 200 {
			t.Fatal("begin authorization", code)
		}
		start := httptest.NewRecorder()
		api.handler.ServeHTTP(start, httptest.NewRequest("GET", prepared.StartURL, nil))
		if start.Code != 303 || provider.writeRequested != writeRequested {
			t.Fatal("start authorization", start.Code, provider.writeRequested)
		}
		location, err := url.Parse(start.Header().Get("Location"))
		if err != nil {
			t.Fatal(err)
		}
		callback := httptest.NewRequest("GET", connectionsPath+"/google/callback?state="+location.Query().Get("state")+"&code=valid-code", nil)
		callback.AddCookie(start.Result().Cookies()[0])
		complete := httptest.NewRecorder()
		api.handler.ServeHTTP(complete, callback)
		if complete.Code != 200 {
			return complete.Code
		}
		return api.do("POST", connectionsPath+"/google/complete", user,
			map[string]string{"completion_code": calendarCompletionCode(t, complete)}, nil)
	}

	if code := runOAuth(false, false); code != 200 {
		t.Fatal("read-only authorization", code)
	}
	var before, after struct{ Connections []cal.Connection }
	if code := api.do("GET", connectionsPath, user, nil, &before); code != 200 || len(before.Connections) != 1 {
		t.Fatal("initial connection", code, before)
	}
	if code := runOAuth(true, false); code != 409 {
		t.Fatal("missing write scope", code)
	}
	if code := api.do("GET", connectionsPath, user, nil, &after); code != 200 || len(after.Connections) != 1 || after.Connections[0].ID != before.Connections[0].ID {
		t.Fatal("partial consent replaced the original connection", code, after)
	}
	if code := runOAuth(true, true); code != 200 {
		t.Fatal("write authorization", code)
	}
	after.Connections = nil
	if code := api.do("GET", connectionsPath, user, nil, &after); code != 200 || len(after.Connections) != 1 {
		t.Fatal("write connection", code, after)
	}
	path := connectionsPath + "/" + after.Connections[0].ID
	var choices struct {
		Calendars []cal.Calendar
		Version   int64
	}
	if code := api.do("GET", path+"/calendars", user, nil, &choices); code != 200 || len(choices.Calendars) != 1 {
		t.Fatal("calendar choices", code, choices)
	}
	calendarID := choices.Calendars[0].ID
	if code := api.do("PUT", path+"/selection", user, map[string]any{"calendar_ids": []string{calendarID}, "version": choices.Version}, nil); code != 200 {
		t.Fatal("calendar selection", code)
	}
	eventPath := "/api/v1/events"
	var created struct{ Event store.CalendarEvent }
	input := map[string]string{
		"title": "جلسه", "start_at": "2026-12-04T10:00:00Z",
		"end_at": "2026-12-04T11:00:00Z", "time_zone": "UTC",
	}
	if code := api.do("POST", eventPath, user, input, &created); code != 201 {
		t.Fatal("native event", code)
	}
	syncBody := map[string]string{"event_id": created.Event.ID, "calendar_id": calendarID}
	for i := 0; i < 2; i++ {
		if code := api.do("POST", path+"/sync-event", user, syncBody, nil); code != 200 || provider.syncInserts != 1 {
			t.Fatal("idempotent export", code, provider.syncInserts)
		}
	}
	provider.syncEvent.Title, provider.syncEvent.ETag = "ویرایش گوگل", "changed"
	if code := api.do("POST", path+"/sync-event", user, syncBody, nil); code != 200 {
		t.Fatal("import Google edit", code)
	}
	var listing struct{ Events []store.CalendarEvent }
	if code := api.do("GET", eventPath+"?from=2026-12-04T00:00:00Z&to=2026-12-05T00:00:00Z", user, nil, &listing); code != 200 || len(listing.Events) != 1 || listing.Events[0].Title != "ویرایش گوگل" {
		t.Fatal("reconciled event", code, listing)
	}

}
