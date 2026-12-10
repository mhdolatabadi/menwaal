package store

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

const MaxLoopArchiveBytes = 512 * 1024

var ErrInvalidLoopArchive = errors.New("invalid Loop Habit Tracker CSV export")

type LoopImportResult struct {
	Habits  int   `json:"habits"`
	Entries int64 `json:"entries"`
}

func parseLoopArchive(data []byte, now time.Time) ([]Habit, error) {
	if len(data) > MaxLoopArchiveBytes {
		return nil, ErrInvalidLoopArchive
	}
	z, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil || len(z.File) > MaxHabits*2+3 {
		return nil, ErrInvalidLoopArchive
	}
	var metadata *zip.File
	histories := map[int]*zip.File{}
	for _, f := range z.File {
		if f.Name == "Habits.csv" {
			if metadata != nil {
				return nil, ErrInvalidLoopArchive
			}
			metadata = f
			continue
		}
		dir, name := path.Split(f.Name)
		if dir == "" || name != "Checkmarks.csv" {
			continue
		}
		before, _, _ := strings.Cut(strings.TrimSuffix(dir, "/"), " ")
		n, err := strconv.Atoi(before)
		if err != nil || n < 1 || n > MaxHabits || histories[n] != nil {
			return nil, ErrInvalidLoopArchive
		}
		histories[n] = f
	}
	if metadata == nil || len(histories) == 0 {
		return nil, ErrInvalidLoopArchive
	}
	remaining := int64(16 * 1024 * 1024)
	read := func(f *zip.File) ([][]string, error) {
		if f.UncompressedSize64 > uint64(remaining) {
			return nil, ErrInvalidLoopArchive
		}
		src, err := f.Open()
		if err != nil {
			return nil, ErrInvalidLoopArchive
		}
		defer src.Close()
		encoded, err := io.ReadAll(io.LimitReader(src, remaining+1))
		if err != nil || int64(len(encoded)) > remaining {
			return nil, ErrInvalidLoopArchive
		}
		remaining -= int64(len(encoded))
		out, err := csv.NewReader(bytes.NewReader(bytes.TrimPrefix(encoded, []byte{0xef, 0xbb, 0xbf}))).ReadAll()
		if err != nil || len(out) == 0 {
			return nil, ErrInvalidLoopArchive
		}
		return out, nil
	}
	rows, err := read(metadata)
	if err != nil {
		return nil, err
	}
	if len(rows) > MaxHabits+1 {
		return nil, ErrInvalidLoopArchive
	}
	columns := map[string]int{}
	for i, col := range rows[0] {
		columns[col] = i
	}
	for _, col := range []string{"Position", "Name", "Type", "FrequencyNumerator", "FrequencyDenominator"} {
		if _, ok := columns[col]; !ok {
			return nil, ErrInvalidLoopArchive
		}
	}
	list := make([]Habit, 0, len(histories))
	seen := map[[2]string]bool{}
	for _, row := range rows[1:] {
		field := func(name string) string {
			if i, ok := columns[name]; ok {
				return strings.TrimSpace(row[i])
			}
			return ""
		}
		number, err := strconv.Atoi(field("Position"))
		if err != nil {
			return nil, ErrInvalidLoopArchive
		}
		f := histories[number]
		if f == nil {
			continue
		}
		delete(histories, number)
		h := Habit{Name: field("Name"), Question: field("Question"), Notes: field("Description"), Color: 8, Kind: "boolean", TargetType: "at_least", ReminderDays: 127, Archived: field("Archived?") == "true"}
		h.FreqNum, _ = strconv.Atoi(field("FrequencyNumerator"))
		h.FreqDen, _ = strconv.Atoi(field("FrequencyDenominator"))
		switch field("Type") {
		case "YES_NO":
		case "NUMERICAL":
			h.Kind, h.Unit = "numeric", field("Unit")
			h.TargetValue, err = strconv.ParseFloat(field("Target Value"), 64)
			if err != nil {
				return nil, ErrInvalidLoopArchive
			}
			switch field("Target Type") {
			case "AT_LEAST":
			case "AT_MOST":
				h.TargetType = "at_most"
			default:
				return nil, ErrInvalidLoopArchive
			}
		default:
			return nil, ErrInvalidLoopArchive
		}
		key := [2]string{h.Name, h.Kind}
		if seen[key] || (HabitInput{}).apply(&h) != nil {
			return nil, ErrInvalidLoopArchive
		}
		seen[key] = true
		entries, err := read(f)
		if err != nil {
			return nil, err
		}
		if len(entries[0]) < 2 || entries[0][0] != "Date" || entries[0][1] != "Value" {
			return nil, ErrInvalidLoopArchive
		}
		seenDay := map[string]bool{}
		for _, row := range entries[1:] {
			day, value := row[0], row[1]
			if _, err := ParseHabitDay(day, now); err != nil || seenDay[day] {
				return nil, ErrInvalidLoopArchive
			}
			seenDay[day] = true
			entry := HabitEntry{Day: day}
			if value == "UNKNOWN" || (value == "YES_AUTO" && h.Kind == "boolean") {
				continue
			}
			switch {
			case value == "SKIP" && h.Kind == "boolean":
				entry.Skip = true
			case value == "NO": // Explicit zero, including zero-valued numeric entries.
			case value == "YES_MANUAL" && h.Kind == "boolean":
				entry.Value = 1
			case h.Kind == "numeric":
				// Loop stores thousandths. Small numeric values share its named CSV encodings.
				switch value {
				case "YES_AUTO":
					entry.Value = 0.001
				case "YES_MANUAL":
					entry.Value = 0.002
				case "SKIP":
					entry.Value = 0.003
				default:
					n, err := strconv.ParseUint(value, 10, 31)
					if err != nil {
						return nil, ErrInvalidLoopArchive
					}
					entry.Value = float64(n) / 1000
				}
			default:
				return nil, ErrInvalidLoopArchive
			}
			h.Entries = append(h.Entries, entry)
		}
		list = append(list, h)
	}
	if len(histories) != 0 || len(list) == 0 {
		return nil, ErrInvalidLoopArchive
	}
	return list, nil
}

// ImportLoopHabits reuses an unambiguous habit with the same name and kind and
// fills missing dates. Existing entries win, including when another device saves.
func (s *Store) ImportLoopHabits(ctx context.Context, owner string, archive []byte) (LoopImportResult, error) {
	habits, err := parseLoopArchive(archive, time.Now())
	if err != nil {
		return LoopImportResult{}, err
	}
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return LoopImportResult{}, err
	}
	defer tx.Rollback(ctx)
	if _, err = tx.Exec(ctx, `SELECT id FROM users WHERE id=$1 FOR UPDATE`, owner); err != nil {
		return LoopImportResult{}, err
	}
	var count, next int
	if err = tx.QueryRow(ctx, `SELECT count(*), COALESCE(max(sort_order)+1,0) FROM habits WHERE owner_id=$1`, owner).Scan(&count, &next); err != nil {
		return LoopImportResult{}, err
	}
	result := LoopImportResult{Habits: len(habits)}
	for _, h := range habits {
		var duplicates int
		if err = tx.QueryRow(ctx, `SELECT count(*) FROM habits WHERE owner_id=$1 AND name=$2 AND kind=$3`, owner, h.Name, h.Kind).Scan(&duplicates); err != nil {
			return LoopImportResult{}, err
		}
		if duplicates > 1 {
			return LoopImportResult{}, ErrInvalidLoopArchive
		}
		if duplicates == 1 {
			if err = tx.QueryRow(ctx, `SELECT id FROM habits WHERE owner_id=$1 AND name=$2 AND kind=$3 FOR UPDATE`, owner, h.Name, h.Kind).Scan(&h.ID); err != nil {
				return LoopImportResult{}, err
			}
		} else {
			if count >= MaxHabits {
				return LoopImportResult{}, ErrHabitLimit
			}
			h.ID = newID()
			if _, err = tx.Exec(ctx, `INSERT INTO habits(id,owner_id,name,question,notes,color,kind,freq_num,freq_den,target_type,target_value,unit,sort_order,archived_at,reminder_days)
       VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,CASE WHEN $14 THEN now() END,$15)`,
				h.ID, owner, h.Name, h.Question, h.Notes, h.Color, h.Kind, h.FreqNum, h.FreqDen, h.TargetType, h.TargetValue, h.Unit, next, h.Archived, h.ReminderDays); err != nil {
				return LoopImportResult{}, err
			}
			count++
			next++
		}
		for offset := 0; offset < len(h.Entries); offset += 256 {
			batch := &pgx.Batch{}
			for _, e := range h.Entries[offset:min(offset+256, len(h.Entries))] {
				batch.Queue(`INSERT INTO habit_entries(habit_id,owner_id,day,value,skip) VALUES($1,$2,$3::text::date,$4,$5) ON CONFLICT (habit_id,day) DO NOTHING`, h.ID, owner, e.Day, e.Value, e.Skip)
			}
			results := tx.SendBatch(ctx, batch)
			for i := 0; i < batch.Len(); i++ {
				tag, err := results.Exec()
				if err != nil {
					_ = results.Close()
					return LoopImportResult{}, fmt.Errorf("import habit entries: %w", err)
				}
				result.Entries += tag.RowsAffected()
			}
			if err := results.Close(); err != nil {
				return LoopImportResult{}, err
			}
		}
	}
	if err := tx.Commit(ctx); err != nil {
		return LoopImportResult{}, err
	}
	return result, nil
}
