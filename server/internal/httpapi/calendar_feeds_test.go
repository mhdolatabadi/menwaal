package httpapi

import (
	"net/http"
	"strings"
	"testing"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

func TestCalendarFeedLifecycle(t *testing.T) {
	api := newDBAPI(t)
	alice := api.register("feed-alice@example.com")
	bob := api.register("feed-bob@example.com")

	for _, route := range []struct{ method, path string }{
		{"GET", "/api/v1/calendar-feeds"}, {"POST", "/api/v1/calendar-feeds"},
		{"DELETE", "/api/v1/calendar-feeds/x"}, {"POST", "/api/v1/calendar-feeds/x/token"},
		{"GET", "/api/v1/calendar-feeds/events?from=2026-12-01T00:00:00Z&to=2026-12-31T00:00:00Z"},
		{"PUT", "/api/v1/calendar-feeds/push"},
	} {
		if c := api.do(route.method, route.path, "", map[string]any{}, nil); c != http.StatusUnauthorized {
			t.Fatal("auth", route, c)
		}
	}

	var created struct {
		Feed  store.CalendarFeed `json:"feed"`
		Token string             `json:"token"`
	}
	if c := api.do("POST", "/api/v1/calendar-feeds", alice, map[string]any{"title": " "}, nil); c != 400 {
		t.Fatal("blank title", c)
	}
	if c := api.do("POST", "/api/v1/calendar-feeds", alice, map[string]any{"title": "Zimbra"}, &created); c != 201 || created.Feed.Title != "Zimbra" || !strings.HasPrefix(created.Token, store.FeedTokenPrefix) {
		t.Fatal("create", c, created)
	}

	// A session token cannot push and a feed token cannot read the account.
	push := map[string]any{"events": []map[string]any{
		{"key": "uid-1|20261208T080000", "title": "Iris Daily", "start": "2026-12-08T08:00:00+03:30", "end": "2026-12-08T08:30:00+03:30"},
		{"key": "uid-2", "title": "", "start_date": "2026-12-10", "end_date": "2026-12-11"},
	}}
	if c := api.do("PUT", "/api/v1/calendar-feeds/push", alice, push, nil); c != 401 {
		t.Fatal("session token pushed", c)
	}
	if c := api.do("GET", "/api/v1/calendar-feeds", created.Token, nil, nil); c != 401 {
		t.Fatal("feed token read account", c)
	}
	var pushed struct{ Events int }
	if c := api.do("PUT", "/api/v1/calendar-feeds/push", created.Token, push, &pushed); c != 200 || pushed.Events != 2 {
		t.Fatal("push", c, pushed)
	}

	var list struct{ Events []store.FeedEvent }
	window := "/api/v1/calendar-feeds/events?from=2026-12-06T20:30:00Z&to=2026-12-13T20:30:00Z"
	if c := api.do("GET", window, alice, nil, &list); c != 200 || len(list.Events) != 2 {
		t.Fatal("list", c, list)
	}
	first := list.Events[0]
	if !first.ReadOnly || first.AllDay || first.Title != "Iris Daily" || first.StartAt.UTC().Hour() != 4 || first.StartAt.UTC().Minute() != 30 {
		t.Fatalf("timed event: %+v", first)
	}
	if second := list.Events[1]; !second.AllDay || *second.StartDate != "2026-12-10" || *second.EndDate != "2026-12-11" || second.StartAt != nil {
		t.Fatalf("all-day event: %+v", second)
	}
	if c := api.do("GET", window, bob, nil, &list); c != 200 || len(list.Events) != 0 {
		t.Fatal("private feed events", c, list)
	}
	if c := api.do("GET", "/api/v1/calendar-feeds/events?from=2026-12-08T05:00:00Z&to=2026-12-08T06:00:00Z", alice, nil, &list); c != 200 || len(list.Events) != 0 {
		t.Fatal("window excludes events ending at its start", c, list)
	}

	// Invalid snapshots change nothing; a valid one replaces everything.
	bad := map[string]any{"events": []map[string]any{{"key": "x", "start": "2026-12-08T08:00:00", "end": "2026-12-08T09:00:00"}}}
	if c := api.do("PUT", "/api/v1/calendar-feeds/push", created.Token, bad, nil); c != 400 {
		t.Fatal("invalid push", c)
	}
	if c := api.do("PUT", "/api/v1/calendar-feeds/push", created.Token, `{"events":[],"extra":1}`, nil); c != 400 {
		t.Fatal("unknown field", c)
	}
	if c := api.do("GET", window, alice, nil, &list); c != 200 || len(list.Events) != 2 {
		t.Fatal("invalid push kept snapshot", c, list)
	}
	if c := api.do("PUT", "/api/v1/calendar-feeds/push", created.Token, map[string]any{"events": push["events"].([]map[string]any)[1:]}, nil); c != 200 {
		t.Fatal("replace", c)
	}
	if c := api.do("GET", window, alice, nil, &list); c != 200 || len(list.Events) != 1 || !list.Events[0].AllDay {
		t.Fatal("replaced snapshot", c, list)
	}

	var feeds struct{ Feeds []store.CalendarFeed }
	if c := api.do("GET", "/api/v1/calendar-feeds", alice, nil, &feeds); c != 200 || len(feeds.Feeds) != 1 || feeds.Feeds[0].EventCount != 1 || feeds.Feeds[0].LastPushAt == nil {
		t.Fatal("feed status", c, feeds)
	}
	if c := api.do("GET", "/api/v1/calendar-feeds", bob, nil, &feeds); c != 200 || len(feeds.Feeds) != 0 {
		t.Fatal("private feeds", c, feeds)
	}

	path := "/api/v1/calendar-feeds/" + created.Feed.ID
	if c := api.do("POST", path+"/token", bob, nil, nil); c != 404 {
		t.Fatal("foreign rotate", c)
	}
	if c := api.do("DELETE", path, bob, nil, nil); c != 404 {
		t.Fatal("foreign delete", c)
	}
	var rotated struct{ Token string }
	if c := api.do("POST", path+"/token", alice, nil, &rotated); c != 200 || rotated.Token == created.Token {
		t.Fatal("rotate", c)
	}
	if c := api.do("PUT", "/api/v1/calendar-feeds/push", created.Token, push, nil); c != 401 {
		t.Fatal("old token still works", c)
	}
	if c := api.do("DELETE", path, alice, nil, nil); c != 204 {
		t.Fatal("delete", c)
	}
	if c := api.do("PUT", "/api/v1/calendar-feeds/push", rotated.Token, push, nil); c != 401 {
		t.Fatal("deleted feed token still works", c)
	}
	if c := api.do("GET", window, alice, nil, &list); c != 200 || len(list.Events) != 0 {
		t.Fatal("deleted feed events", c, list)
	}

	for i := 0; i < store.MaxFeedsPerOwner; i++ {
		if c := api.do("POST", "/api/v1/calendar-feeds", alice, map[string]any{"title": "feed"}, nil); c != 201 {
			t.Fatal("create up to limit", i, c)
		}
	}
	if c := api.do("POST", "/api/v1/calendar-feeds", alice, map[string]any{"title": "one too many"}, nil); c != 409 {
		t.Fatal("feed limit", c)
	}
}
