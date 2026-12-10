package calendar

import (
	"context"
	"testing"
	"time"
)

type memoryGoogleSync struct {
	remote           GoogleSyncEvent
	inserts, patches int
}

func (m *memoryGoogleSync) FetchSyncEvent(context.Context, Token, string, string, string) (GoogleSyncEvent, error) {
	if m.remote.ETag == "" {
		return GoogleSyncEvent{}, ErrRemoteGone
	}
	return m.remote, nil
}

func (m *memoryGoogleSync) InsertSyncEvent(_ context.Context, _ Token, _, id string, fields SyncFields) (GoogleSyncEvent, error) {
	m.inserts++
	m.remote = GoogleSyncEvent{SyncFields: fields, ETag: "one", Marker: id}
	return m.remote, nil
}

func (m *memoryGoogleSync) PatchSyncEvent(_ context.Context, _ Token, _, _, etag string, fields SyncFields) (GoogleSyncEvent, error) {
	if etag != m.remote.ETag {
		return GoogleSyncEvent{}, ErrSyncConflict
	}
	m.patches++
	m.remote.SyncFields, m.remote.ETag = fields, "two"
	return m.remote, nil
}

func TestEventSyncRetriesAndReconcilesOneSideAtATime(t *testing.T) {
	now := time.Date(2026, 12, 4, 10, 0, 0, 0, time.UTC)
	local := SyncEvent{SyncFields: SyncFields{Title: "جلسه", TimeZone: "UTC", Start: now, End: now.Add(time.Hour)}, Version: 1}
	google := &memoryGoogleSync{}
	sync := func(baseline SyncBaseline) (SyncFields, string, error) {
		return reconcileNativeEvent(context.Background(), google, Token{}, "calendar", "knownid", local, baseline)
	}
	for i := 0; i < 2; i++ {
		fields, tag, err := sync(SyncBaseline{})
		if err != nil || tag != "one" || fields.Title != local.Title || google.inserts != 1 {
			t.Fatal("idempotent first sync", tag, err, google.inserts)
		}
	}
	local.Version, local.Title = 2, "منوال"
	if _, tag, err := sync(SyncBaseline{Version: 1, ETag: "one"}); err != nil || tag != "two" || google.remote.Title != local.Title {
		t.Fatal("push local edit", tag, err)
	}
	google.remote.Title, google.remote.ETag = "گوگل", "three"
	if fields, _, err := sync(SyncBaseline{Version: 2, ETag: "two"}); err != nil || fields.Title != "گوگل" {
		t.Fatal("pull Google edit", fields.Title, err)
	}
	local.Version, local.Title = 3, "نسخهٔ دیگر"
	if _, _, err := sync(SyncBaseline{Version: 2, ETag: "two"}); err != ErrSyncConflict || google.patches != 1 {
		t.Fatal("conflicting changes must not overwrite Google", err, google.patches)
	}
	google.remote = GoogleSyncEvent{}
	if _, _, err := sync(SyncBaseline{Version: 2, ETag: "two"}); err != ErrRemoteGone || google.inserts != 1 {
		t.Fatal("deleted Google event must not be recreated", err, google.inserts)
	}
}
