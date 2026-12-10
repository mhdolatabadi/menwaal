package store

import (
	"strings"
	"testing"
)

func TestNormalizeFeedEvents(t *testing.T) {
	timed := FeedEventInput{Key: "uid-1|20261208T080000", Title: "  جلسه  ", Start: "2026-12-08T08:00:00+03:30", End: "2026-12-08T10:00:00+03:30"}
	dated := FeedEventInput{Key: "uid-2", Title: "", StartDate: "2026-12-10", EndDate: "2026-12-11"}
	rows, err := normalizeFeedEvents([]FeedEventInput{timed, dated})
	if err != nil || len(rows) != 2 {
		t.Fatal(rows, err)
	}
	if rows[0].title != "جلسه" || rows[0].start.Location().String() != "UTC" || rows[0].end.Sub(*rows[0].start).Hours() != 2 || rows[0].startDate != nil {
		t.Fatalf("timed: %+v", rows[0])
	}
	if rows[1].start != nil || rows[1].startDate.Format("2006-01-02") != "2026-12-10" || rows[1].endDate.Format("2006-01-02") != "2026-12-11" {
		t.Fatalf("all-day keeps its dates: %+v", rows[1])
	}
	if rows, err := normalizeFeedEvents([]FeedEventInput{}); err != nil || len(rows) != 0 {
		t.Fatal("empty snapshot clears the feed", rows, err)
	}
	for name, change := range map[string]func(*FeedEventInput){
		"no key":          func(e *FeedEventInput) { e.Key = "" },
		"long key":        func(e *FeedEventInput) { e.Key = strings.Repeat("k", 257) },
		"long title":      func(e *FeedEventInput) { e.Title = strings.Repeat("ش", 201) },
		"floating time":   func(e *FeedEventInput) { e.Start = "2026-12-08T08:00:00" },
		"end before":      func(e *FeedEventInput) { e.End = "2026-12-08T07:00:00+03:30" },
		"empty span":      func(e *FeedEventInput) { e.End = e.Start },
		"too long":        func(e *FeedEventInput) { e.End = "2027-01-20T08:00:00+03:30" },
		"timed and dated": func(e *FeedEventInput) { e.StartDate, e.EndDate = "2026-12-08", "2026-12-09" },
		"half timed":      func(e *FeedEventInput) { e.End = "" },
		"neither":         func(e *FeedEventInput) { e.Start, e.End = "", "" },
		"bad date":        func(e *FeedEventInput) { e.Start, e.End, e.StartDate, e.EndDate = "", "", "2026-12-32", "2027-01-01" },
		"same day":        func(e *FeedEventInput) { e.Start, e.End, e.StartDate, e.EndDate = "", "", "2026-12-08", "2026-12-08" },
	} {
		event := timed
		change(&event)
		if _, err := normalizeFeedEvents([]FeedEventInput{event}); err != ErrFeedInvalid {
			t.Errorf("%s accepted: %v", name, err)
		}
	}
	if _, err := normalizeFeedEvents([]FeedEventInput{timed, timed}); err != ErrFeedInvalid {
		t.Error("duplicate keys accepted", err)
	}
	if _, err := normalizeFeedEvents(make([]FeedEventInput, MaxFeedEventsPerPush+1)); err != ErrFeedLimit {
		t.Error("oversized snapshot accepted", err)
	}
}

func TestFeedTokens(t *testing.T) {
	a, b := newFeedToken(), newFeedToken()
	if a == b || !strings.HasPrefix(a, FeedTokenPrefix) || len(a) < 40 {
		t.Fatal("tokens", a, b)
	}
	if string(hashFeedToken(a)) == a || len(hashFeedToken(a)) != 32 {
		t.Fatal("hash")
	}
	if feedEventID("f", "k") == feedEventID("f", "k2") || feedEventID("f", "k") != feedEventID("f", "k") {
		t.Fatal("stable distinct event IDs")
	}
}
