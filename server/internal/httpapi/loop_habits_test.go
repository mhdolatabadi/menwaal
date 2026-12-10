package httpapi

import (
	"archive/zip"
	"bytes"
	"testing"

	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

func TestLoopImportKeepsExistingCheckInsAndIsOwnerScoped(t *testing.T) {
	api := newDBAPI(t)
	token := api.register("loop-owner@example.com")
	other := api.register("loop-other@example.com")
	var habit struct{ Habit store.Habit }
	if code := api.do("POST", "/api/v1/habits", token, map[string]any{"name": "Read"}, &habit); code != 201 {
		t.Fatal(code)
	}
	if code := api.do("PUT", "/api/v1/habits/"+habit.Habit.ID+"/entries/2025-11-03", token, map[string]any{"value": 0}, nil); code != 200 {
		t.Fatal(code)
	}
	var data bytes.Buffer
	writer := zip.NewWriter(&data)
	for path, body := range map[string]string{
		"Habits.csv":              "Position,Name,Type,FrequencyNumerator,FrequencyDenominator\n001,Read,YES_NO,1,1\n",
		"001 Read/Checkmarks.csv": "Date,Value,Notes\n2025-11-03,YES_MANUAL,\n2025-11-04,YES_MANUAL,\n",
	} {
		f, err := writer.Create(path)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = f.Write([]byte(body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	route := "/api/v1/habits/import/loop"
	payload := map[string]any{"archive": data.Bytes()}
	var result store.LoopImportResult
	if code := api.do("POST", route, "", payload, nil); code != 401 {
		t.Fatal(code)
	}
	if code := api.do("POST", route, token, map[string]any{"archive": []byte("bad ZIP")}, nil); code != 400 {
		t.Fatal(code)
	}
	if code := api.do("POST", route, token, payload, &result); code != 200 || result.Entries != 1 || result.Habits != 1 {
		t.Fatal(code, result)
	}
	if code := api.do("POST", route, token, payload, &result); code != 200 || result.Entries != 0 {
		t.Fatal(code, result)
	}
	var listed struct{ Habits []store.Habit }
	api.do("GET", "/api/v1/habits", token, nil, &listed)
	if len(listed.Habits) != 1 || len(listed.Habits[0].Entries) != 2 || listed.Habits[0].Entries[0].Value != 0 {
		t.Fatal(listed)
	}
	api.do("GET", "/api/v1/habits", other, nil, &listed)
	if len(listed.Habits) != 0 {
		t.Fatal(listed)
	}
}
