package store

import (
	"archive/zip"
	"bytes"
	"errors"
	"testing"
	"time"
)

func loopZip(t *testing.T, files map[string]string) []byte {
	t.Helper()
	var output bytes.Buffer
	writer := zip.NewWriter(&output)
	for name, body := range files {
		file, err := writer.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = file.Write([]byte(body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	return output.Bytes()
}

func TestParseLoopArchive(t *testing.T) {
	data := loopZip(t, map[string]string{
		"Habits.csv":          "Position,Name,Type,FrequencyNumerator,FrequencyDenominator,Unit,Target Type,Target Value,Archived?\n001,مطالعه,YES_NO,1,1,,,,false\n002,آب,NUMERICAL,1,1,L,AT_LEAST,2.0,true\n",
		"001 /Checkmarks.csv": "Date,Value,Notes\n2026-11-03,YES_MANUAL,\n2026-11-02,YES_AUTO,\n2026-11-01,SKIP,\n",
		"002 /Checkmarks.csv": "Date,Value,Notes\n2026-11-03,1250,\n2026-11-02,NO,\n2026-11-01,YES_AUTO,\n",
	})
	habits, err := parseLoopArchive(data, time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC))
	if err != nil {
		t.Fatal(err)
	}
	if len(habits) != 2 || len(habits[0].Entries) != 2 || habits[0].Entries[0].Value != 1 || !habits[0].Entries[1].Skip {
		t.Fatalf("unexpected boolean history: %+v", habits)
	}
	numeric := habits[1]
	if numeric.TargetValue != 2 || !numeric.Archived || len(numeric.Entries) != 3 || numeric.Entries[0].Value != 1.25 || numeric.Entries[1].Value != 0 || numeric.Entries[2].Value != .001 {
		t.Fatalf("unexpected numeric history: %+v", numeric)
	}
}

func TestParseLoopArchiveRejectsMissingHistory(t *testing.T) {
	data := loopZip(t, map[string]string{"Habits.csv": "Position,Name,Type,FrequencyNumerator,FrequencyDenominator\n001,Read,YES_NO,1,1\n"})
	if _, err := parseLoopArchive(data, time.Now()); !errors.Is(err, ErrInvalidLoopArchive) {
		t.Fatalf("got %v", err)
	}
}
