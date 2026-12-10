package httpapi

import (
	"net/url"
	"testing"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

func TestSearchAndRetiredFilterRoutes(t *testing.T) {
	api := newDBAPI(t)
	alice := api.register("search@example.com")
	bob := api.register("other-search@example.com")
	project := api.createProject(alice, map[string]any{"name": "کار شخصی"})
	secret := api.createTask(bob, "", "ميکنم Secret")
	matching := api.createTask(alice, project.ID, "می‌کنم")
	api.createTask(alice, project.ID, "unrelated")
	hidden := api.createTask(alice, project.ID, "می کنم done")
	api.do("POST", "/api/v1/tasks/"+hidden.ID+"/close", alice, nil, nil)
	path := "/api/v1/search?today=2026-10-21&q=" + url.QueryEscape("ميكنم")
	var page store.SearchPage
	if code := api.do("GET", path, alice, nil, &page); code != 200 || len(page.Tasks) != 1 || page.Tasks[0].ID != matching.ID {
		t.Fatal("Persian normalized search/ownership", code, page, secret.ID)
	}
	if code := api.do("GET", path+"&completed=true", alice, nil, &page); code != 200 || len(page.Tasks) != 2 {
		t.Fatal("completed opt-in", code, page)
	}
	if code := api.do("GET", "/api/v1/search?today=2026-10-21&q="+url.QueryEscape(`#"کار شخصی" & no date`), alice, nil, &page); code != 200 || len(page.Tasks) != 2 {
		t.Fatal("project and date filter", code, page)
	}
	// A negated date keeps undated tasks: !today means "not due today".
	if code := api.do("GET", "/api/v1/search?today=2026-10-21&q="+url.QueryEscape(`#"کار شخصی" & !(today | overdue)`), alice, nil, &page); code != 200 || len(page.Tasks) != 2 {
		t.Fatal("negated date keeps undated tasks", code, page)
	}
	if code := api.do("GET", "/api/v1/search?today=2026-10-21&limit=1", alice, nil, &page); code != 200 || len(page.Tasks) != 1 || !page.HasMore {
		t.Fatal("bounded page", code, page)
	}
	for _, query := range []string{"", "?today=bad", "?today=2026-10-21&q=(", "?today=2026-10-21&sort=forged", "?today=2026-10-21&limit=201", "?today=2026-10-21&offset=-1", "?today=2026-10-21&limit=x", "?today=2026-10-21&completed=forged"} {
		if code := api.do("GET", "/api/v1/search"+query, alice, nil, nil); code != 400 {
			t.Fatal("invalid query", query, code)
		}
	}
	// Comment text finds its task; deleted comments and other owners' never do.
	commented := api.createTask(alice, project.ID, "تماس")
	var note store.Comment
	if code := api.do("POST", "/api/v1/tasks/"+commented.ID+"/comments", alice, map[string]any{"body": "شماره پيگيري ۴۲", "request_key": "search-comment"}, &note); code != 200 {
		t.Fatal("comment", code)
	}
	gone := api.createTask(alice, project.ID, "گذشته")
	var removed store.Comment
	api.do("POST", "/api/v1/tasks/"+gone.ID+"/comments", alice, map[string]any{"body": "پیگیری قدیمی", "request_key": "search-comment-gone"}, &removed)
	if code := api.do("DELETE", "/api/v1/tasks/"+gone.ID+"/comments/"+removed.ID, alice, nil, nil); code/100 != 2 {
		t.Fatal("delete comment", code)
	}
	foreign := api.createTask(bob, "", "foreign")
	api.do("POST", "/api/v1/tasks/"+foreign.ID+"/comments", bob, map[string]any{"body": "پیگیری", "request_key": "search-comment-bob"}, nil)
	if code := api.do("GET", "/api/v1/search?today=2026-10-21&q="+url.QueryEscape("پیگیری"), alice, nil, &page); code != 200 || len(page.Tasks) != 1 || page.Tasks[0].ID != commented.ID {
		t.Fatal("comment search", code, page)
	}
	for _, route := range []struct{ method, path string }{
		{"GET", "/api/v1/filters"}, {"POST", "/api/v1/filters"},
		{"PUT", "/api/v1/filters/old"}, {"DELETE", "/api/v1/filters/old"},
	} {
		if code := api.do(route.method, route.path, alice, nil, nil); code != 404 {
			t.Fatalf("retired filter route %s %s returned %d", route.method, route.path, code)
		}
	}
}
