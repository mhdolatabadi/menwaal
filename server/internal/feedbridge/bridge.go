package feedbridge

import (
	"bytes"
	"context"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"time"
)

const (
	maxCalDAVBytes = 32 << 20
	maxPushEvents  = 5000
	maxEventSpan   = 31 * 24 * time.Hour
)

// Config describes one CalDAV calendar and the Menval feed it fills.
type Config struct {
	CalendarURL string
	Username    string
	Password    string
	MenvalURL   string
	FeedToken   string
	PastDays    int
	FutureDays  int
	Options     Options
	Client      *http.Client
}

// Result summarizes one sync without any event content.
type Result struct {
	Pushed  int
	Skipped int
}

// ValidateURL requires HTTPS so credentials never travel in clear text;
// loopback hosts may use HTTP for local testing.
func ValidateURL(raw string) error {
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return errors.New("must be an absolute URL without credentials, query or fragment")
	}
	if u.Scheme == "https" {
		return nil
	}
	host := u.Hostname()
	if u.Scheme == "http" && (host == "localhost" || host == "127.0.0.1" || host == "::1") {
		return nil
	}
	return errors.New("must use https")
}

func calDAVTime(t time.Time) string { return t.UTC().Format("20060102T150405Z") }

// calendarQuery asks the server to expand recurring events into occurrences
// inside the window (RFC 4791 section 9.6.5), so no recurrence rules are
// evaluated here.
func calendarQuery(from, to time.Time) string {
	a, b := calDAVTime(from), calDAVTime(to)
	return `<?xml version="1.0" encoding="utf-8"?>
<C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
 <D:prop><C:calendar-data><C:expand start="` + a + `" end="` + b + `"/></C:calendar-data></D:prop>
 <C:filter><C:comp-filter name="VCALENDAR"><C:comp-filter name="VEVENT">
  <C:time-range start="` + a + `" end="` + b + `"/>
 </C:comp-filter></C:comp-filter></C:filter>
</C:calendar-query>`
}

type multistatus struct {
	Responses []struct {
		Propstats []struct {
			Status string `xml:"status"`
			Data   string `xml:"prop>calendar-data"`
		} `xml:"propstat"`
	} `xml:"response"`
}

// FetchCalendar returns the iCalendar documents of every event in the window.
func FetchCalendar(ctx context.Context, c Config, from, to time.Time) ([]string, error) {
	req, err := http.NewRequestWithContext(ctx, "REPORT", c.CalendarURL, strings.NewReader(calendarQuery(from, to)))
	if err != nil {
		return nil, err
	}
	req.SetBasicAuth(c.Username, c.Password)
	req.Header.Set("Depth", "1")
	req.Header.Set("Content-Type", "application/xml; charset=utf-8")
	res, err := c.Client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("calendar server unreachable: %w", redact(err))
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusUnauthorized || res.StatusCode == http.StatusForbidden {
		return nil, errors.New("calendar server rejected the username or password")
	}
	if res.StatusCode != http.StatusMultiStatus {
		return nil, fmt.Errorf("calendar server answered %d", res.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(res.Body, maxCalDAVBytes+1))
	if err != nil {
		return nil, err
	}
	if len(body) > maxCalDAVBytes {
		return nil, errors.New("calendar response is too large; shorten the window")
	}
	var status multistatus
	if err := xml.Unmarshal(body, &status); err != nil {
		return nil, errors.New("calendar server returned an unreadable response")
	}
	var documents []string
	for _, response := range status.Responses {
		for _, propstat := range response.Propstats {
			if strings.Contains(propstat.Status, " 200 ") && propstat.Data != "" {
				documents = append(documents, propstat.Data)
			}
		}
	}
	return documents, nil
}

// prepare dedupes, drops what the Menval API would reject and orders events.
func prepare(documents []string, options Options) ([]Event, int) {
	seen := map[string]bool{}
	var events []Event
	skipped := 0
	for _, document := range documents {
		parsed, bad := ParseEvents(document, options)
		skipped += bad
		for _, event := range parsed {
			if seen[event.Key] || !withinSpan(event) {
				skipped++
				continue
			}
			seen[event.Key] = true
			events = append(events, event)
		}
	}
	sort.Slice(events, func(i, j int) bool { return events[i].Key < events[j].Key })
	return events, skipped
}

func withinSpan(e Event) bool {
	layout, a, b := time.RFC3339, e.Start, e.End
	if e.StartDate != "" {
		layout, a, b = time.DateOnly, e.StartDate, e.EndDate
	}
	start, err1 := time.Parse(layout, a)
	end, err2 := time.Parse(layout, b)
	return err1 == nil && err2 == nil && end.Sub(start) <= maxEventSpan && start.Year() >= 2000 && end.Year() <= 2200
}

// Push replaces the feed's snapshot with events.
func Push(ctx context.Context, c Config, events []Event) error {
	if events == nil {
		events = []Event{}
	}
	body, err := json.Marshal(map[string]any{"events": events})
	if err != nil {
		return err
	}
	endpoint := strings.TrimRight(c.MenvalURL, "/") + "/api/v1/calendar-feeds/push"
	req, err := http.NewRequestWithContext(ctx, http.MethodPut, endpoint, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.FeedToken)
	req.Header.Set("Content-Type", "application/json")
	res, err := c.Client.Do(req)
	if err != nil {
		return fmt.Errorf("menval unreachable: %w", redact(err))
	}
	defer res.Body.Close()
	var answer struct {
		Error string `json:"error"`
	}
	_ = json.NewDecoder(io.LimitReader(res.Body, 4096)).Decode(&answer)
	switch {
	case res.StatusCode == http.StatusOK:
		return nil
	case res.StatusCode == http.StatusUnauthorized:
		return errors.New("menval rejected the feed token; create or rotate it in calendar settings")
	default:
		return fmt.Errorf("menval answered %d %s", res.StatusCode, answer.Error)
	}
}

// Sync reads the window around now and pushes it as the feed's snapshot.
func Sync(ctx context.Context, c Config, now time.Time) (Result, error) {
	from := now.AddDate(0, 0, -c.PastDays)
	to := now.AddDate(0, 0, c.FutureDays)
	documents, err := FetchCalendar(ctx, c, from, to)
	if err != nil {
		return Result{}, err
	}
	events, skipped := prepare(documents, c.Options)
	if len(events) > maxPushEvents {
		return Result{}, fmt.Errorf("%d events exceed the feed limit of %d; shorten the window", len(events), maxPushEvents)
	}
	if err := Push(ctx, c, events); err != nil {
		return Result{}, err
	}
	return Result{Pushed: len(events), Skipped: skipped}, nil
}

// redact drops the request URL from transport errors so logs carry no paths.
func redact(err error) error {
	var urlErr *url.Error
	if errors.As(err, &urlErr) {
		return urlErr.Err
	}
	return err
}
