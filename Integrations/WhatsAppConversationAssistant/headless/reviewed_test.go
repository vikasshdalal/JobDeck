package main

import (
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestOwnerMessageReview(t *testing.T) {
	for _, scenario := range []string{"missing", "edited", "stale", "incoming", "confirmed", "first", "wrong_recipient", "changed_account", "expired", "replay"} {
		t.Run(scenario, func(t *testing.T) {
			b, calls := fixture(t)
			if scenario == "first" {
				if _, err := b.db.Exec("DELETE FROM messages"); err != nil {
					t.Fatal(err)
				}
			} else if scenario != "incoming" {
				if err := b.put("fake-a", Message{ID: "prior", Direction: "outgoing", Text: "Earlier", Kind: "text", SourceTime: time.Now().UTC().Format(time.RFC3339)}); err != nil {
					t.Fatal(err)
				}
			}
			nonce := strings.Repeat("d", 32)
			data := packet(t, b, nonce)
			token := data["context_token"].(string)
			data["purpose"] = "owner_message"
			data["reply_to"] = "owner:" + token
			hash := digest(strings.Join([]string{"owner_message", "fake-a", nonce, token, data["body_hash"].(string), strconv.FormatInt(data["expires_at_ms"].(int64), 10)}, "\n"))
			path := filepath.Join(filepath.Dir(b.configPath), "review-"+nonce)
			if scenario != "missing" {
				if err := os.WriteFile(path, []byte(hash), 0600); err != nil {
					t.Fatal(err)
				}
			}
			switch scenario {
			case "wrong_recipient":
				data["contact_id"] = "fake-b"
			case "changed_account":
				b.accountFn = func() string { return "+12025550123" }
			case "expired":
				data["expires_at_ms"] = int64(1)
			case "edited":
				data["body"] = "changed"
				data["body_hash"] = digest("changed")
			case "stale":
				if err := b.put("fake-a", Message{ID: "next", Direction: "incoming", Text: "Later", Kind: "text", SourceTime: time.Now().UTC().Format(time.RFC3339)}); err != nil {
					t.Fatal(err)
				}
			}
			resp := request(t, b, http.MethodPost, "/v1/send", data, nil)
			if scenario == "confirmed" || scenario == "first" || scenario == "replay" {
				if resp.Code != 200 || calls.Load() != 1 {
					t.Fatalf("Expected one send, got %d, status %d", calls.Load(), resp.Code)
				}
				if _, err := os.Stat(path); !os.IsNotExist(err) {
					t.Fatal("proof not consumed")
				}
				if scenario == "replay" {
					request(t, b, http.MethodPost, "/v1/send", data, nil)
					if calls.Load() != 1 {
						t.Fatal("replayed")
					}
				}
			} else if calls.Load() != 0 || resp.Code == 200 {
				t.Fatal("unapproved delivery")
			}
		})
	}
}
