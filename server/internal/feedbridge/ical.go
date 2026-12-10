// Package feedbridge reads a CalDAV calendar and pushes it to a Menval
// calendar feed. It runs on the owner's machine, next to a calendar server the
// Menval API cannot reach, and keeps the calendar password there.
package feedbridge

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// Event is one occurrence ready to push. Timed events use Start/End; all-day
// events use StartDate/EndDate with an exclusive end.
type Event struct {
	Key       string `json:"key"`
	Title     string `json:"title"`
	Start     string `json:"start,omitempty"`
	End       string `json:"end,omitempty"`
	StartDate string `json:"start_date,omitempty"`
	EndDate   string `json:"end_date,omitempty"`
}

type property struct {
	name   string
	params map[string]string
	value  string
}

// unfold joins RFC 5545 continuation lines and splits content lines.
func unfold(data string) []string {
	data = strings.ReplaceAll(data, "\r\n", "\n")
	var lines []string
	for _, line := range strings.Split(data, "\n") {
		if (strings.HasPrefix(line, " ") || strings.HasPrefix(line, "\t")) && len(lines) > 0 {
			lines[len(lines)-1] += line[1:]
			continue
		}
		if line != "" {
			lines = append(lines, line)
		}
	}
	return lines
}

func parseProperty(line string) (property, bool) {
	// The value starts at the first colon outside a quoted parameter value.
	quoted, split := false, -1
	for i, r := range line {
		if r == '"' {
			quoted = !quoted
		} else if r == ':' && !quoted {
			split = i
			break
		}
	}
	if split < 0 {
		return property{}, false
	}
	parts := strings.Split(line[:split], ";")
	p := property{name: strings.ToUpper(parts[0]), params: map[string]string{}, value: line[split+1:]}
	for _, param := range parts[1:] {
		if key, value, ok := strings.Cut(param, "="); ok {
			p.params[strings.ToUpper(key)] = strings.Trim(value, `"`)
		}
	}
	return p, true
}

func unescapeText(s string) string {
	replacer := strings.NewReplacer(`\n`, " ", `\N`, " ", `\,`, ",", `\;`, ";", `\\`, `\`)
	return strings.Join(strings.Fields(replacer.Replace(s)), " ")
}

type moment struct {
	at     time.Time
	date   bool
	exists bool
}

var errUnsupported = errors.New("unsupported calendar value")

// parseMoment reads DATE-TIME (UTC, TZID or floating) and DATE values.
// Floating times and unknown zones use the fallback zone.
func parseMoment(p property, fallback *time.Location) (moment, error) {
	value := strings.TrimSpace(p.value)
	if p.params["VALUE"] == "DATE" || len(value) == 8 {
		t, err := time.Parse("20060102", value)
		return moment{at: t, date: true, exists: true}, err
	}
	if strings.HasSuffix(value, "Z") {
		t, err := time.Parse("20060102T150405Z", value)
		return moment{at: t, exists: true}, err
	}
	zone := fallback
	if name := p.params["TZID"]; name != "" {
		if loaded, err := time.LoadLocation(strings.TrimPrefix(name, "/")); err == nil {
			zone = loaded
		}
	}
	t, err := time.ParseInLocation("20060102T150405", value, zone)
	return moment{at: t, exists: true}, err
}

// parseDuration handles the RFC 5545 forms calendar servers emit: PnW and
// PnDTnHnMnS, optionally negative.
func parseDuration(s string) (time.Duration, error) {
	sign := time.Duration(1)
	if strings.HasPrefix(s, "-") {
		sign, s = -1, s[1:]
	}
	s = strings.TrimPrefix(s, "+")
	if !strings.HasPrefix(s, "P") {
		return 0, errUnsupported
	}
	s = s[1:]
	var total time.Duration
	inTime := false
	number := ""
	for _, r := range s {
		switch {
		case r >= '0' && r <= '9':
			number += string(r)
		case r == 'T':
			inTime = true
		default:
			n, err := strconv.Atoi(number)
			if err != nil {
				return 0, errUnsupported
			}
			number = ""
			unit := map[rune]time.Duration{'W': 7 * 24 * time.Hour, 'D': 24 * time.Hour}
			if inTime {
				unit = map[rune]time.Duration{'H': time.Hour, 'M': time.Minute, 'S': time.Second}
			}
			step, ok := unit[r]
			if !ok {
				return 0, errUnsupported
			}
			total += time.Duration(n) * step
		}
	}
	if number != "" {
		return 0, errUnsupported
	}
	return sign * total, nil
}

// Options controls how events are mapped before they leave this machine.
type Options struct {
	// BusyOnly drops every title, sending only busy time ranges.
	BusyOnly bool
	// Zone interprets floating times and unknown TZIDs.
	Zone *time.Location
}

// ParseEvents extracts pushable occurrences from iCalendar text. Cancelled
// and transparent (free) occurrences are skipped, and titles of private or
// confidential events are removed. Unsupported events are counted, not fatal.
func ParseEvents(data string, options Options) (events []Event, skipped int) {
	zone := options.Zone
	if zone == nil {
		zone = time.UTC
	}
	var current []property
	inEvent, depth := false, 0
	for _, line := range unfold(data) {
		p, ok := parseProperty(line)
		if !ok {
			continue
		}
		switch {
		case p.name == "BEGIN" && strings.EqualFold(p.value, "VEVENT") && !inEvent:
			inEvent, depth, current = true, 0, nil
		case inEvent && p.name == "BEGIN":
			depth++ // VALARM and other nested components are ignored.
		case inEvent && p.name == "END" && depth > 0:
			depth--
		case inEvent && p.name == "END" && strings.EqualFold(p.value, "VEVENT"):
			inEvent = false
			event, keep, err := toEvent(current, options.BusyOnly, zone)
			if err != nil {
				skipped++
			} else if keep {
				events = append(events, event)
			}
		case inEvent && depth == 0:
			current = append(current, p)
		}
	}
	return events, skipped
}

func toEvent(props []property, busyOnly bool, zone *time.Location) (Event, bool, error) {
	get := func(name string) (property, bool) {
		for _, p := range props {
			if p.name == name {
				return p, true
			}
		}
		return property{}, false
	}
	value := func(name string) string {
		p, _ := get(name)
		return strings.ToUpper(strings.TrimSpace(p.value))
	}
	if value("STATUS") == "CANCELLED" || value("TRANSP") == "TRANSPARENT" {
		return Event{}, false, nil
	}
	uid, ok := get("UID")
	startProp, hasStart := get("DTSTART")
	if !ok || strings.TrimSpace(uid.value) == "" || !hasStart {
		return Event{}, false, errUnsupported
	}
	start, err := parseMoment(startProp, zone)
	if err != nil {
		return Event{}, false, err
	}
	var end moment
	if endProp, ok := get("DTEND"); ok {
		if end, err = parseMoment(endProp, zone); err != nil {
			return Event{}, false, err
		}
	} else if durationProp, ok := get("DURATION"); ok {
		d, err := parseDuration(strings.TrimSpace(durationProp.value))
		if err != nil {
			return Event{}, false, err
		}
		end = moment{at: start.at.Add(d), date: start.date, exists: true}
	} else if start.date {
		end = moment{at: start.at.AddDate(0, 0, 1), date: true, exists: true}
	} else {
		end = moment{at: start.at, exists: true}
	}
	if start.date != end.date {
		return Event{}, false, errUnsupported
	}
	if !start.date && !end.at.After(start.at) {
		// Zero-length reminders are shown as a 15-minute block.
		end.at = start.at.Add(15 * time.Minute)
	}
	if !end.at.After(start.at) {
		return Event{}, false, errUnsupported
	}

	// UID identifies the series; RECURRENCE-ID (or the start) the occurrence.
	occurrence := startProp.value
	if rid, ok := get("RECURRENCE-ID"); ok {
		if m, err := parseMoment(rid, zone); err == nil {
			occurrence = m.at.UTC().Format("20060102T150405Z")
			if m.date {
				occurrence = m.at.Format("20060102")
			}
		}
	}
	key := strings.TrimSpace(uid.value) + "|" + occurrence
	if utf8.RuneCountInString(key) > 256 {
		sum := sha256.Sum256([]byte(key))
		key = "sha256:" + hex.EncodeToString(sum[:])
	}

	title := ""
	if summary, ok := get("SUMMARY"); ok && !busyOnly {
		class := value("CLASS")
		if class != "PRIVATE" && class != "CONFIDENTIAL" {
			title = truncateRunes(unescapeText(summary.value), 200)
		}
	}
	event := Event{Key: key, Title: title}
	if start.date {
		event.StartDate, event.EndDate = start.at.Format(time.DateOnly), end.at.Format(time.DateOnly)
	} else {
		event.Start, event.End = start.at.Format(time.RFC3339), end.at.Format(time.RFC3339)
	}
	return event, true, nil
}

func truncateRunes(s string, max int) string {
	if utf8.RuneCountInString(s) <= max {
		return s
	}
	runes := []rune(s)
	return strings.TrimSpace(string(runes[:max]))
}
