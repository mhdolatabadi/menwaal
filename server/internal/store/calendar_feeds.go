package store

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"sort"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
)

// Calendar feeds hold read-only events pushed by a bridge the owner runs, for
// calendars the Menval server cannot reach itself (for example a CalDAV server
// on a private network). Each push replaces the feed's whole snapshot.
var (
	ErrFeedNotFound = errors.New("calendar feed not found")
	ErrFeedInvalid  = errors.New("invalid calendar feed input")
	ErrFeedLimit    = errors.New("calendar feed limit reached")
)

const (
	FeedTokenPrefix      = "mvf_"
	MaxFeedsPerOwner     = 5
	MaxFeedEventsPerPush = 5000
	maxFeedEventSpan     = 31 * 24 * time.Hour
	maxFeedListEvents    = 3000
)

type CalendarFeed struct {
	ID         string     `json:"id"`
	Title      string     `json:"title"`
	LastPushAt *time.Time `json:"last_push_at"`
	EventCount int        `json:"event_count"`
	CreatedAt  time.Time  `json:"created_at"`
}

// FeedEventInput is one event of a pushed snapshot. Timed events carry RFC3339
// instants; all-day events carry dates with an exclusive end date.
type FeedEventInput struct {
	Key       string `json:"key"`
	Title     string `json:"title"`
	Start     string `json:"start,omitempty"`
	End       string `json:"end,omitempty"`
	StartDate string `json:"start_date,omitempty"`
	EndDate   string `json:"end_date,omitempty"`
}

type FeedEvent struct {
	ID        string     `json:"id"`
	FeedID    string     `json:"feed_id"`
	Title     string     `json:"title"`
	StartAt   *time.Time `json:"start_at,omitempty"`
	EndAt     *time.Time `json:"end_at,omitempty"`
	StartDate *string    `json:"start_date,omitempty"`
	EndDate   *string    `json:"end_date,omitempty"`
	AllDay    bool       `json:"all_day"`
	ReadOnly  bool       `json:"read_only"`
}

type feedRow struct {
	key        string
	title      string
	start, end *time.Time
	startDate  *time.Time
	endDate    *time.Time
}

func hashFeedToken(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

func newFeedToken() string {
	var raw [32]byte
	if _, err := rand.Read(raw[:]); err != nil {
		panic(err)
	}
	return FeedTokenPrefix + base64.RawURLEncoding.EncodeToString(raw[:])
}

func feedEventID(feed, key string) string {
	sum := sha256.Sum256([]byte(feed + "\x00" + key))
	return hex.EncodeToString(sum[:12])
}

func validFeedTitle(title string) (string, error) {
	title = strings.TrimSpace(title)
	if title == "" || utf8.RuneCountInString(title) > 100 {
		return "", ErrFeedInvalid
	}
	return title, nil
}

// normalizeFeedEvents validates a whole snapshot before anything is written.
func normalizeFeedEvents(in []FeedEventInput) ([]feedRow, error) {
	if len(in) > MaxFeedEventsPerPush {
		return nil, ErrFeedLimit
	}
	seen := make(map[string]bool, len(in))
	rows := make([]feedRow, 0, len(in))
	for _, event := range in {
		if event.Key == "" || utf8.RuneCountInString(event.Key) > 256 || seen[event.Key] {
			return nil, ErrFeedInvalid
		}
		seen[event.Key] = true
		title := strings.TrimSpace(event.Title)
		if utf8.RuneCountInString(title) > 200 || !utf8.ValidString(title) {
			return nil, ErrFeedInvalid
		}
		row := feedRow{key: event.Key, title: title}
		timed := event.Start != "" || event.End != ""
		dated := event.StartDate != "" || event.EndDate != ""
		switch {
		case timed && !dated:
			start, e1 := time.Parse(time.RFC3339, event.Start)
			end, e2 := time.Parse(time.RFC3339, event.End)
			if e1 != nil || e2 != nil || !end.After(start) || end.Sub(start) > maxFeedEventSpan || start.Year() < 2000 || end.Year() > 2200 {
				return nil, ErrFeedInvalid
			}
			start, end = start.UTC(), end.UTC()
			row.start, row.end = &start, &end
		case dated && !timed:
			start, e1 := time.Parse(time.DateOnly, event.StartDate)
			end, e2 := time.Parse(time.DateOnly, event.EndDate)
			if e1 != nil || e2 != nil || !end.After(start) || end.Sub(start) > maxFeedEventSpan || start.Year() < 2000 || end.Year() > 2200 {
				return nil, ErrFeedInvalid
			}
			row.startDate, row.endDate = &start, &end
		default:
			return nil, ErrFeedInvalid
		}
		rows = append(rows, row)
	}
	return rows, nil
}

const feedColumns = `f.id, f.title, f.last_push_at, f.created_at,
 (SELECT count(*) FROM calendar_feed_events e WHERE e.feed_id = f.id)`

func scanFeed(row pgx.Row) (CalendarFeed, error) {
	var feed CalendarFeed
	err := row.Scan(&feed.ID, &feed.Title, &feed.LastPushAt, &feed.CreatedAt, &feed.EventCount)
	if errors.Is(err, pgx.ErrNoRows) {
		err = ErrFeedNotFound
	}
	return feed, err
}

func (s *Store) ListCalendarFeeds(ctx context.Context, owner string) ([]CalendarFeed, error) {
	rows, err := s.pool.Query(ctx, `SELECT `+feedColumns+` FROM calendar_feeds f WHERE f.owner_id=$1 ORDER BY f.created_at, f.id`, owner)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	feeds := []CalendarFeed{}
	for rows.Next() {
		feed, err := scanFeed(rows)
		if err != nil {
			return nil, err
		}
		feeds = append(feeds, feed)
	}
	return feeds, rows.Err()
}

// CreateCalendarFeed returns the feed and its push token. Only the token's
// hash is stored, so the token cannot be shown again.
func (s *Store) CreateCalendarFeed(ctx context.Context, owner, title string) (CalendarFeed, string, error) {
	title, err := validFeedTitle(title)
	if err != nil {
		return CalendarFeed{}, "", err
	}
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return CalendarFeed{}, "", err
	}
	defer tx.Rollback(ctx)
	// Serialize creation per owner so concurrent requests cannot pass the cap.
	if _, err := tx.Exec(ctx, `SELECT id FROM users WHERE id=$1 FOR UPDATE`, owner); err != nil {
		return CalendarFeed{}, "", err
	}
	var count int
	if err := tx.QueryRow(ctx, `SELECT count(*) FROM calendar_feeds WHERE owner_id=$1`, owner).Scan(&count); err != nil {
		return CalendarFeed{}, "", err
	}
	if count >= MaxFeedsPerOwner {
		return CalendarFeed{}, "", ErrFeedLimit
	}
	id, token := newID(), newFeedToken()
	if _, err := tx.Exec(ctx, `INSERT INTO calendar_feeds (id, owner_id, title, token_hash) VALUES ($1,$2,$3,$4)`, id, owner, title, hashFeedToken(token)); err != nil {
		return CalendarFeed{}, "", err
	}
	feed, err := scanFeed(tx.QueryRow(ctx, `SELECT `+feedColumns+` FROM calendar_feeds f WHERE f.id=$1`, id))
	if err != nil {
		return CalendarFeed{}, "", err
	}
	return feed, token, tx.Commit(ctx)
}

// RotateCalendarFeedToken invalidates the previous token immediately.
func (s *Store) RotateCalendarFeedToken(ctx context.Context, owner, id string) (CalendarFeed, string, error) {
	token := newFeedToken()
	tag, err := s.pool.Exec(ctx, `UPDATE calendar_feeds SET token_hash=$3 WHERE id=$1 AND owner_id=$2`, id, owner, hashFeedToken(token))
	if err != nil {
		return CalendarFeed{}, "", err
	}
	if tag.RowsAffected() == 0 {
		return CalendarFeed{}, "", ErrFeedNotFound
	}
	feed, err := scanFeed(s.pool.QueryRow(ctx, `SELECT `+feedColumns+` FROM calendar_feeds f WHERE f.id=$1 AND f.owner_id=$2`, id, owner))
	return feed, token, err
}

// DeleteCalendarFeed removes the feed, its token and every cached event.
func (s *Store) DeleteCalendarFeed(ctx context.Context, owner, id string) error {
	tag, err := s.pool.Exec(ctx, `DELETE FROM calendar_feeds WHERE id=$1 AND owner_id=$2`, id, owner)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrFeedNotFound
	}
	return nil
}

// FeedByToken resolves a push token. Unknown and malformed tokens are equal.
func (s *Store) FeedByToken(ctx context.Context, token string) (string, error) {
	if !strings.HasPrefix(token, FeedTokenPrefix) || len(token) > 128 {
		return "", ErrFeedNotFound
	}
	var id string
	err := s.pool.QueryRow(ctx, `SELECT id FROM calendar_feeds WHERE token_hash=$1`, hashFeedToken(token)).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrFeedNotFound
	}
	return id, err
}

// ReplaceCalendarFeedEvents atomically swaps the feed's snapshot. Invalid
// input changes nothing.
func (s *Store) ReplaceCalendarFeedEvents(ctx context.Context, feed string, events []FeedEventInput) (int, error) {
	rows, err := normalizeFeedEvents(events)
	if err != nil {
		return 0, err
	}
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback(ctx)
	tag, err := tx.Exec(ctx, `UPDATE calendar_feeds SET last_push_at=now() WHERE id=$1`, feed)
	if err != nil {
		return 0, err
	}
	if tag.RowsAffected() == 0 {
		return 0, ErrFeedNotFound
	}
	if _, err := tx.Exec(ctx, `DELETE FROM calendar_feed_events WHERE feed_id=$1`, feed); err != nil {
		return 0, err
	}
	if len(rows) > 0 {
		_, err = tx.CopyFrom(ctx, pgx.Identifier{"calendar_feed_events"},
			[]string{"feed_id", "event_key", "title", "start_at", "end_at", "start_date", "end_date"},
			pgx.CopyFromSlice(len(rows), func(i int) ([]any, error) {
				r := rows[i]
				return []any{feed, r.key, r.title, r.start, r.end, r.startDate, r.endDate}, nil
			}))
		if err != nil {
			return 0, err
		}
	}
	return len(rows), tx.Commit(ctx)
}

// ListCalendarFeedEvents returns the owner's feed events overlapping the
// window. All-day events are matched by date with a day of margin on each side,
// because their day depends on the viewer's time zone; clients place them.
func (s *Store) ListCalendarFeedEvents(ctx context.Context, owner string, from, to time.Time) ([]FeedEvent, error) {
	rows, err := s.pool.Query(ctx, `SELECT e.feed_id, e.event_key, e.title, e.start_at, e.end_at, e.start_date::text, e.end_date::text
 FROM calendar_feed_events e JOIN calendar_feeds f ON f.id = e.feed_id
 WHERE f.owner_id=$1 AND (
  (e.start_at IS NOT NULL AND e.start_at < $3 AND e.end_at > $2)
  OR (e.start_date IS NOT NULL AND e.start_date <= ($3::timestamptz AT TIME ZONE 'UTC')::date + 1
      AND e.end_date >= ($2::timestamptz AT TIME ZONE 'UTC')::date)
 )
 LIMIT $4`, owner, from, to, maxFeedListEvents+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	events := []FeedEvent{}
	for rows.Next() {
		var e FeedEvent
		var key string
		if err := rows.Scan(&e.FeedID, &key, &e.Title, &e.StartAt, &e.EndAt, &e.StartDate, &e.EndDate); err != nil {
			return nil, err
		}
		e.ID, e.AllDay, e.ReadOnly = feedEventID(e.FeedID, key), e.StartDate != nil, true
		events = append(events, e)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(events) > maxFeedListEvents {
		return nil, ErrFeedLimit
	}
	sort.SliceStable(events, func(i, j int) bool {
		a, b := events[i].sortKey(), events[j].sortKey()
		if a == b {
			return events[i].ID < events[j].ID
		}
		return a < b
	})
	return events, nil
}

func (e FeedEvent) sortKey() string {
	if e.StartDate != nil {
		return *e.StartDate
	}
	return e.StartAt.UTC().Format(time.RFC3339)
}
