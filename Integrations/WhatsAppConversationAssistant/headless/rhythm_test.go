package main

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestRoutinePermit(t *testing.T) {
	for _, scenario := range []string{"ok", "missing", "changed", "sleep", "short", "stale", "epoch", "wrongTarget"} {
		t.Run(scenario, func(t *testing.T) {
			b, calls := fixture(t)
			c, err := loadConfig(b.configPath)
			if err != nil {
				t.Fatal(err)
			}
			b.sampleCaptureContinuity(c)
			epoch := b.captureContinuity(c).Generation
			if len(epoch) != 64 {
				t.Fatal("capture not ready")
			}
			now := time.Now().UTC()
			_, err = b.db.Exec("DELETE FROM messages")
			if err != nil {
				t.Fatal(err)
			}
			for _, m := range []Message{{ID: "in", Direction: "incoming", Kind: "text", Text: "Hi", SourceTime: now.Add(-8 * time.Hour).Format(time.RFC3339)}, {ID: "out", Direction: "outgoing", Kind: "text", Text: "Hello", SourceTime: now.Add(-7 * time.Hour).Format(time.RFC3339)}} {
				if scenario == "short" && m.ID == "out" {
					m.SourceTime = now.Add(-5 * time.Hour).Format(time.RFC3339)
				}
				if err = b.put("fake-a", m); err != nil {
					t.Fatal(err)
				}
			}
			nonce := strings.Repeat("a", 32)
			data := packet(t, b, nonce)
			key := "routine:idle:" + digest("in")
			if scenario == "wrongTarget" {
				key = "routine:idle:" + digest("out")
			}
			window := now.Add(-9*time.Hour).Format("15:04") + "|" + now.Add(6*time.Hour).Format("15:04") + "|UTC"
			if scenario == "sleep" {
				window = now.Add(time.Hour).Format("15:04") + "|" + now.Add(5*time.Hour).Format("15:04") + "|UTC"
			}
			if scenario == "epoch" {
				epoch = strings.Repeat("0", 64)
			}
			data["purpose"] = "routine"
			data["reply_to"] = key
			data["incoming_id"] = "in"
			data["last_message_id"] = "out"
			data["routine_window"] = window
			data["capture_generation"] = epoch
			proof := digest(strings.Join([]string{"routine", "fake-a", nonce, data["context_token"].(string), key, data["body_hash"].(string), strconv.FormatInt(data["expires_at_ms"].(int64), 10), epoch, window}, "\n"))
			if scenario != "missing" {
				if err = os.WriteFile(filepath.Join(filepath.Dir(b.configPath), "routine-"+nonce), []byte(proof), 0600); err != nil {
					t.Fatal(err)
				}
			}
			if scenario == "changed" {
				data["body"] = "different"
				data["body_hash"] = digest("different")
			}
			if scenario == "stale" {
				data["last_message_id"] = "old"
			}
			resp := request(t, b, "POST", "/v1/send", data, nil)
			if scenario == "ok" {
				if resp.Code != 200 || calls.Load() != 1 {
					t.Fatalf("failed %v %s", resp.Code, resp.Body.String())
				}
				request(t, b, "POST", "/v1/send", data, nil)
				if calls.Load() != 1 {
					t.Fatal("replayed")
				}
			} else if calls.Load() != 0 || resp.Code == 200 {
				t.Fatal("invalid routine sent")
			}
		})
	}
}

func TestGreetingAfterReaction(t *testing.T) {
	now := time.Date(2027, 1, 2, 7, 5, 0, 0, time.UTC)
	rows := []Message{
		{ID: "prior", Direction: "outgoing", Kind: "text", SourceTime: now.Add(-10 * time.Hour).Format(time.RFC3339)},
		{ID: "turn", Direction: "incoming", Kind: "text", SourceTime: now.Add(-9 * time.Hour).Format(time.RFC3339)},
		{ID: "ack", Direction: "outgoing", Kind: "reaction", SourceTime: now.Add(-8 * time.Hour).Format(time.RFC3339)},
	}
	window := "07:00|23:00|UTC"
	for _, tc := range []struct {
		key     string
		when    time.Time
		allowed bool
	}{
		{"routine:morning:2027-01-02", now, true},
		{"routine:morning:2027-01-02", now.Add(20 * time.Minute), false},
		{"routine:night:2027-01-02", now.Add(15*time.Hour + 45*time.Minute), true},
		{"routine:idle:" + digest("turn"), now, false},
		{"routine:night:2027-01-02", now.Add(16 * time.Hour), false},
	} {
		if routineDue(rows, tc.key, window, "turn", "ack", tc.when) != tc.allowed {
			t.Fatalf("unexpected eligibility for %s", tc.key)
		}
	}
	if routineDue(rows, "routine:morning:2027-01-02", window, "turn", "prior", now) {
		t.Fatal("accepted stale capture")
	}
}
