# Calendar feeds (CalDAV bridge)

Some calendars are only reachable inside a private network, for example a
Zimbra server whose name resolves to a private address. The Menval API cannot
poll them. A calendar feed lets a small program that the owner runs on a
machine inside that network, `calendar-bridge`, push the calendar into Menval.

The calendar password stays on the owner's machine. Menval stores only a hash
of the feed token and a read-only copy of the pushed occurrences. Feed events
never become tasks, are not exported with the account and are never written
back to the source calendar.

## API

Management routes use the account's bearer token. The push route accepts only
a feed token (`mvf_…`); an account token cannot push and a feed token cannot
call any other route.

| Route | Behavior |
| --- | --- |
| `GET /api/v1/calendar-feeds` | `{feeds:[{id,title,last_push_at,event_count,created_at}]}` |
| `POST /api/v1/calendar-feeds` | `{title}` (1–100 characters) → `201 {feed, token}`. The token is shown only here. At most 5 feeds per account (`409 calendar_feed_limit`). |
| `POST /api/v1/calendar-feeds/{id}/token` | Rotate: returns a new token; the previous one stops working immediately. |
| `DELETE /api/v1/calendar-feeds/{id}` | `204`; deletes the feed, its token and all of its events. |
| `GET /api/v1/calendar-feeds/events?from=&to=` | RFC3339 window, at most 93 days → `{events:[{id,feed_id,title,start_at,end_at,start_date,end_date,all_day,read_only:true}]}`. |
| `PUT /api/v1/calendar-feeds/push` | Feed token. `{events:[{key,title,start,end}` or `{key,title,start_date,end_date}]}` → `{events:n}`. |

A push replaces the feed's whole snapshot in one transaction. Invalid input
(`400 invalid_calendar_feed`) changes nothing. `key` (1–256 characters) is
unique per push and identifies an occurrence. Timed events need RFC3339 instants
with an offset; all-day events use dates with an exclusive end. Spans are at
most 31 days, titles at most 200 characters, and one push holds at most 5000
events in at most 4 MiB. An empty title means busy and the app shows «مشغول».
Pushes are limited to 6 per minute per feed and 30 per minute per client
address; management changes to 20 per minute per account.

Foreign and missing feed IDs answer `404`. Account deletion cascades to feeds
and their events.

## Bridge

`server/cmd/calendar-bridge` reads one CalDAV collection with a
`calendar-query` REPORT. It asks the server to expand recurring events
(RFC 4791 `expand`), so Menval's own recurrence engine is not involved.
Cancelled and free (`TRANSP:TRANSPARENT`) occurrences are skipped. Titles of
`PRIVATE` and `CONFIDENTIAL` events are removed. `-busy-only` removes every
title. Descriptions, locations, attendees and organizers are never sent.

```bash
cd server
go build -o calendar-bridge ./cmd/calendar-bridge
# Store secrets in files readable only by you.
install -m 600 /dev/null ~/.config/menval-bridge/password
install -m 600 /dev/null ~/.config/menval-bridge/token
./calendar-bridge \
  -calendar-url 'https://mail.example.org/dav/user@example.org/Calendar/' \
  -username user@example.org \
  -password-file ~/.config/menval-bridge/password \
  -menval-url https://menval.example \
  -token-file ~/.config/menval-bridge/token
```

The secrets can also come from `BRIDGE_PASSWORD` and `BRIDGE_FEED_TOKEN`.
`-interval` (default `10m`, `0` runs once) sets how often it syncs, and
`-past-days`/`-future-days` (default 14/60, together at most 180) set the
window. Both URLs must use HTTPS except on loopback. Redirects are not
followed, so credentials are never sent to another host. Logs contain counts
only, never event content, URLs or secrets.

For Zimbra the collection URL is `https://<host>/dav/<account>/Calendar/`.

## App

Calendar settings («اتصال تقویم‌ها») has a «پل تقویم» section to create,
rotate and delete feeds and to copy a new token once. The week grid shows
timed feed events in the secondary container color. Tapping one explains that
it is read-only instead of opening the editor. If the feed request fails, the
account's own events still load.

## Not in this slice

- All-day feed events are stored and returned by the API, but the week grid
  does not show them yet.
- No background polling by the server and no two-way sync.
