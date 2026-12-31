package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
)

func fixture(t *testing.T) (*Bridge, *atomic.Int32) {
	t.Helper()
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	config := Config{Account: "+12025550199", SendingEnabled: true, Contacts: []Contact{{ID: "fake-a", Label: "Fictional A", Phone: "+12025550101"}, {ID: "fake-b", Label: "Fictional B", Phone: "+12025550102"}}}
	data, _ := json.Marshal(config)
	path := filepath.Join(root, "config.json")
	if err = os.WriteFile(path, data, 0600); err != nil {
		t.Fatal(err)
	}
	db, err := sql.Open("sqlite3", ":memory:")
	if err != nil {
		t.Fatal(err)
	}
	db.SetMaxOpenConns(1)
	if _, err = db.Exec(schemaSQL); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	calls := &atomic.Int32{}
	bridge := &Bridge{db: db, token: strings.Repeat("x", 43), configPath: path, verified: map[string]string{"fake-a": config.Account + "|" + config.Contacts[0].Phone, "fake-b": config.Account + "|" + config.Contacts[1].Phone}, accountFn: func() string { return config.Account }, connectedFn: func() bool { return true }, generateIDFn: func() types.MessageID { return types.MessageID("generated-fixture-id") }}
	bridge.sendFn = func(ctx context.Context, to types.JID, m *waE2E.Message, extra whatsmeow.SendRequestExtra) (whatsmeow.SendResponse, error) {
		calls.Add(1)
		return whatsmeow.SendResponse{ID: extra.ID, Timestamp: time.Now().UTC(), Chat: to}, nil
	}
	if err = bridge.put("fake-a", Message{ID: "incoming-a", Direction: "incoming", Text: "How was your day?", Kind: "text", SourceTime: time.Now().Add(-time.Minute).UTC().Format(time.RFC3339)}); err != nil {
		t.Fatal(err)
	}
	return bridge, calls
}
func request(t *testing.T, b *Bridge, method, path string, data interface{}, mutate func(*http.Request)) *httptest.ResponseRecorder {
	t.Helper()
	var buffer bytes.Buffer
	if data != nil {
		if err := json.NewEncoder(&buffer).Encode(data); err != nil {
			t.Fatal(err)
		}
	}
	r := httptest.NewRequest(method, "http://"+listenAddress+path, &buffer)
	r.RemoteAddr = "127.0.0.1:31000"
	r.Header.Set("Authorization", "Bearer "+b.token)
	if mutate != nil {
		mutate(r)
	}
	w := httptest.NewRecorder()
	b.handlers().ServeHTTP(w, r)
	return w
}
func packet(t *testing.T, b *Bridge, nonce string) map[string]interface{} {
	t.Helper()
	_, token, err := b.messages("fake-a")
	if err != nil {
		t.Fatal(err)
	}
	body := "A fictional reply :)"
	return map[string]interface{}{"contact_id": "fake-a", "reply_to": "incoming-a", "context_token": token, "nonce": nonce, "body": body, "body_hash": digest(body), "expires_at_ms": time.Now().Add(10 * time.Second).UnixMilli()}
}
