package feedbridge

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// zimbraExpanded mirrors what Zimbra returns for an expanded recurring
// meeting: a VTIMEZONE, then one VEVENT per occurrence with RECURRENCE-ID.
const zimbraExpanded = "BEGIN:VCALENDAR\r\n" +
	"BEGIN:VTIMEZONE\r\nTZID:Asia/Tehran\r\nBEGIN:STANDARD\r\nDTSTART:16010101T000000\r\nTZOFFSETFROM:+0330\r\nTZOFFSETTO:+0330\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n" +
	"BEGIN:VEVENT\r\nUID:series-1\r\nSUMMARY:Iris Daily\\, team\r\n" +
	"DTSTART;TZID=\"Asia/Tehran\":20261205T110000\r\nDTEND;TZID=\"Asia/Tehran\":20261205T113000\r\n" +
	"RECURRENCE-ID;TZID=\"Asia/Tehran\":20261205T110000\r\nSTATUS:CONFIRMED\r\nCLASS:PUBLIC\r\nTRANSP:OPAQUE\r\n" +
	"BEGIN:VALARM\r\nTRIGGER:-PT5M\r\nDESCRIPTION:not the title\r\nEND:VALARM\r\nEND:VEVENT\r\n" +
	"BEGIN:VEVENT\r\nUID:series-1\r\nSUMMARY:Iris Daily\\, team\r\n" +
	"DTSTART;TZID=\"Asia/Tehran\":20261206T110000\r\nDTEND;TZID=\"Asia/Tehran\":20261206T113000\r\n" +
	"RECURRENCE-ID;TZID=\"Asia/Tehran\":20261206T110000\r\nEND:VEVENT\r\n" +
	"BEGIN:VEVENT\r\nUID:series-1\r\nSUMMARY:Iris Daily\r\nSTATUS:CANCELLED\r\n" +
	"DTSTART;TZID=\"Asia/Tehran\":20261207T110000\r\nDTEND;TZID=\"Asia/Tehran\":20261207T113000\r\n" +
	"RECURRENCE-ID;TZID=\"Asia/Tehran\":20261207T110000\r\nEND:VEVENT\r\n" +
	"END:VCALENDAR\r\n"

func TestParseZimbraOccurrences(t *testing.T) {
	events, skipped := ParseEvents(zimbraExpanded, Options{Zone: time.UTC})
	if skipped != 0 || len(events) != 2 {
		t.Fatalf("events %+v skipped %d", events, skipped)
	}
	first := events[0]
	if first.Title != "Iris Daily, team" || first.Start != "2026-12-05T11:00:00+03:30" || first.End != "2026-12-05T11:30:00+03:30" {
		t.Fatalf("first: %+v", first)
	}
	if first.Key != "series-1|20261205T073000Z" || events[1].Key == first.Key {
		t.Fatalf("occurrence keys: %q %q", first.Key, events[1].Key)
	}
}

func TestParseEventVariants(t *testing.T) {
	tehran, _ := time.LoadLocation("Asia/Tehran")
	ics := strings.Join([]string{
		"BEGIN:VEVENT", "UID:allday", "SUMMARY:Holiday", "DTSTART;VALUE=DATE:20261210", "DTEND;VALUE=DATE:20261212", "END:VEVENT",
		"BEGIN:VEVENT", "UID:oneday", "DTSTART;VALUE=DATE:20261213", "END:VEVENT",
		"BEGIN:VEVENT", "UID:utc", "SUMMARY:Call", "DTSTART:20261208T080000Z", "DURATION:PT1H30M", "END:VEVENT",
		"BEGIN:VEVENT", "UID:floating", "SUMMARY:Lunch", "DTSTART:20261208T120000", "DTEND:20261208T130000", "END:VEVENT",
		"BEGIN:VEVENT", "UID:private", "SUMMARY:Doctor", "CLASS:PRIVATE", "DTSTART:20261208T080000Z", "DTEND:20261208T090000Z", "END:VEVENT",
		"BEGIN:VEVENT", "UID:free", "SUMMARY:FYI", "TRANSP:TRANSPARENT", "DTSTART:20261208T080000Z", "DTEND:20261208T090000Z", "END:VEVENT",
		"BEGIN:VEVENT", "UID:zero", "SUMMARY:Reminder", "DTSTART:20261208T080000Z", "END:VEVENT",
		"BEGIN:VEVENT", "UID:folded", "SUMMARY:A long", "  title", "DTSTART:20261208T080000Z", "DTEND:20261208T090000Z", "END:VEVENT",
		"BEGIN:VEVENT", "SUMMARY:no uid", "DTSTART:20261208T080000Z", "END:VEVENT",
		"BEGIN:VEVENT", "UID:mixed", "DTSTART;VALUE=DATE:20261208", "DTEND:20261208T090000Z", "END:VEVENT",
	}, "\n")
	events, skipped := ParseEvents(ics, Options{Zone: tehran})
	if skipped != 2 {
		t.Fatal("skipped", skipped)
	}
	byKey := map[string]Event{}
	for _, e := range events {
		byKey[strings.SplitN(e.Key, "|", 2)[0]] = e
	}
	if len(byKey) != 7 || byKey["free"].Key != "" {
		t.Fatalf("events: %+v", events)
	}
	if e := byKey["allday"]; e.StartDate != "2026-12-10" || e.EndDate != "2026-12-12" || e.Start != "" {
		t.Fatalf("all-day: %+v", e)
	}
	if e := byKey["oneday"]; e.StartDate != "2026-12-13" || e.EndDate != "2026-12-14" {
		t.Fatalf("one day default: %+v", e)
	}
	if e := byKey["utc"]; e.Start != "2026-12-08T08:00:00Z" || e.End != "2026-12-08T09:30:00Z" {
		t.Fatalf("duration: %+v", e)
	}
	if e := byKey["floating"]; e.Start != "2026-12-08T12:00:00+03:30" {
		t.Fatalf("floating uses fallback zone: %+v", e)
	}
	if e := byKey["private"]; e.Title != "" {
		t.Fatalf("private title leaked: %+v", e)
	}
	if e := byKey["zero"]; e.End != "2026-12-08T08:15:00Z" {
		t.Fatalf("zero-length: %+v", e)
	}
	if e := byKey["folded"]; e.Title != "A long title" {
		t.Fatalf("folded: %q", e.Title)
	}

	busy, _ := ParseEvents(ics, Options{BusyOnly: true, Zone: tehran})
	for _, e := range busy {
		if e.Title != "" {
			t.Fatalf("busy-only sent a title: %+v", e)
		}
	}
}

func TestParseDuration(t *testing.T) {
	for in, want := range map[string]time.Duration{"PT15M": 15 * time.Minute, "P1D": 24 * time.Hour, "P1W": 7 * 24 * time.Hour, "P1DT2H": 26 * time.Hour, "-PT5M": -5 * time.Minute, "PT1H0M30S": time.Hour + 30*time.Second} {
		if got, err := parseDuration(in); err != nil || got != want {
			t.Errorf("%s: %v %v", in, got, err)
		}
	}
	for _, in := range []string{"", "T1H", "P1X", "PT1", "P1H"} {
		if _, err := parseDuration(in); err == nil {
			t.Errorf("%s accepted", in)
		}
	}
}

func TestValidateURL(t *testing.T) {
	for _, ok := range []string{"https://mail.example/dav/u/Calendar/", "http://localhost:8080", "http://127.0.0.1:1"} {
		if err := ValidateURL(ok); err != nil {
			t.Error(ok, err)
		}
	}
	for _, bad := range []string{"http://mail.example/dav/", "https://user:pw@mail.example/", "https://mail.example/?token=1", "mail.example", "ftp://mail.example/"} {
		if ValidateURL(bad) == nil {
			t.Error("accepted", bad)
		}
	}
}

func TestSyncEndToEnd(t *testing.T) {
	var pushed struct {
		Events []map[string]string `json:"events"`
	}
	var gotAuth, gotQuery string
	calendar := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		user, pass, _ := r.BasicAuth()
		gotAuth = user + ":" + pass
		body, _ := io.ReadAll(r.Body)
		gotQuery = string(body)
		if r.Method != "REPORT" || r.Header.Get("Depth") != "1" {
			w.WriteHeader(400)
			return
		}
		w.WriteHeader(http.StatusMultiStatus)
		escaped := strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;").Replace(zimbraExpanded)
		io.WriteString(w, `<?xml version="1.0"?><D:multistatus xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">`+
			`<D:response><D:href>/dav/u/Calendar/1.ics</D:href><D:propstat><D:prop><C:calendar-data>`+escaped+
			`</C:calendar-data></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>`+
			`<D:response><D:href>/dav/u/Calendar/1.ics</D:href><D:propstat><D:prop><C:calendar-data>`+escaped+
			`</C:calendar-data></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>`)
	}))
	defer calendar.Close()
	menval := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPut || r.URL.Path != "/api/v1/calendar-feeds/push" || r.Header.Get("Authorization") != "Bearer mvf_test" {
			w.WriteHeader(401)
			return
		}
		_ = json.NewDecoder(r.Body).Decode(&pushed)
		io.WriteString(w, `{"events":2}`)
	}))
	defer menval.Close()

	config := Config{
		CalendarURL: calendar.URL + "/dav/u/Calendar/", Username: "u", Password: "secret",
		MenvalURL: menval.URL + "/", FeedToken: "mvf_test", PastDays: 7, FutureDays: 14,
		Options: Options{Zone: time.UTC}, Client: calendar.Client(),
	}
	now := time.Date(2026, 12, 9, 12, 0, 0, 0, time.UTC)
	result, err := Sync(context.Background(), config, now)
	if err != nil {
		t.Fatal(err)
	}
	if gotAuth != "u:secret" || !strings.Contains(gotQuery, `<C:expand start="20261202T120000Z" end="20261223T120000Z"/>`) {
		t.Fatalf("request: %q %s", gotAuth, gotQuery)
	}
	// The duplicate response is deduplicated by occurrence key.
	if result.Pushed != 2 || result.Skipped != 2 || len(pushed.Events) != 2 || pushed.Events[0]["title"] != "Iris Daily, team" {
		t.Fatalf("result %+v pushed %+v", result, pushed)
	}

	config.FeedToken = "mvf_wrong"
	if _, err := Sync(context.Background(), config, now); err == nil || !strings.Contains(err.Error(), "feed token") {
		t.Fatal("rejected token", err)
	}
	config.Password = "wrong"
	calendar.Config.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(401) })
	if _, err := Sync(context.Background(), config, now); err == nil || strings.Contains(err.Error(), "wrong") {
		t.Fatal("bad password must fail without echoing it", err)
	}
}

func TestPrepareDropsSpansTheAPIRejects(t *testing.T) {
	ics := "BEGIN:VEVENT\nUID:long\nDTSTART;VALUE=DATE:20261201\nDTEND;VALUE=DATE:20270201\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:ok\nDTSTART;VALUE=DATE:20261201\nDTEND;VALUE=DATE:20261202\nEND:VEVENT\n"
	events, skipped := prepare([]string{ics}, Options{})
	if len(events) != 1 || skipped != 1 || !strings.HasPrefix(events[0].Key, "ok|") {
		t.Fatal(events, skipped)
	}
}
