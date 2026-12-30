package main

// Scheduled sends are a finite, immutable grant, separate from conversational scope.
import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"math"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"time"
	"unicode/utf8"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"google.golang.org/protobuf/proto"
)

type ScheduledConfig struct {
	Enabled      bool   `json:"enabled"`
	QueuePath    string `json:"queue_path"`
	ManifestPath string `json:"manifest_path"`
}
type ScheduledEntry struct {
	ID           string  `json:"id"`
	Revision     int64   `json:"revision"`
	ContactID    string  `json:"contact_id"`
	Body         string  `json:"body"`
	Due          float64 `json:"due"`
	LocalTime    string  `json:"local_time"`
	Account      string  `json:"account"`
	IdentityHash string  `json:"identity_hash"`
	ApprovalHash string  `json:"approval_hash"`
}
type ScheduledManifest struct {
	SchemaVersion         int              `json:"schema_version"`
	MigrationID           string           `json:"migration_id"`
	Account               string           `json:"account"`
	Contact               Contact          `json:"contact"`
	ConversationContactID string           `json:"conversation_contact_id,omitempty"`
	Entries               []ScheduledEntry `json:"entries"`
}
type scheduledRequest struct {
	ScheduleID  string `json:"schedule_id"`
	Nonce       string `json:"nonce"`
	Body        string `json:"body"`
	BodyHash    string `json:"body_hash"`
	ExpiresAt   int64  `json:"expires_at_ms"`
	MigrationID string `json:"migration_id"`
}

var scheduleIDPattern = regexp.MustCompile(`^[a-f0-9]{32}$`)
var conversationPinPattern = regexp.MustCompile(`^contact-[a-f0-9]{12}$`)
var scheduleHashPattern = regexp.MustCompile(`^[a-f0-9]{64}$`)

const scheduledSchema = `CREATE TABLE IF NOT EXISTS scheduled_outbox(schedule_id TEXT PRIMARY KEY,migration_id TEXT NOT NULL,nonce TEXT NOT NULL UNIQUE,contact TEXT NOT NULL,status TEXT NOT NULL,message_id TEXT NOT NULL,body_hash TEXT NOT NULL,source_time TEXT NOT NULL);`

func strictScheduledJSON(r io.Reader, value interface{}) error {
	d := json.NewDecoder(r)
	d.DisallowUnknownFields()
	if err := d.Decode(value); err != nil {
		return err
	}
	var extra interface{}
	if d.Decode(&extra) != io.EOF {
		return errors.New("trailing_json")
	}
	return nil
}
func loadScheduled(c Config) (ScheduledManifest, error) {
	var m ScheduledManifest
	if c.Scheduled == nil || !filepath.IsAbs(c.Scheduled.QueuePath) || !filepath.IsAbs(c.Scheduled.ManifestPath) {
		return m, errors.New("scheduled_not_configured")
	}
	for _, p := range []string{c.Scheduled.QueuePath, c.Scheduled.ManifestPath} {
		if err := privatePath(p, false); err != nil {
			return m, err
		}
	}
	f, e := os.Open(c.Scheduled.ManifestPath)
	if e != nil {
		return m, e
	}
	defer f.Close()
	if e = strictScheduledJSON(io.LimitReader(f, 8*1024*1024), &m); e != nil {
		return m, e
	}
	if m.SchemaVersion != 1 || !scheduleIDPattern.MatchString(m.MigrationID) || m.Account != c.Account || !scheduleIDPattern.MatchString(m.Contact.ID) || !phonePattern.MatchString(m.Contact.Phone) || m.Contact.Phone == m.Account || m.Contact.GroupJID != "" || m.Contact.Label != "Scheduled recipient" || m.Entries == nil || len(m.Entries) > 10000 {
		return m, errors.New("invalid_scheduled_manifest")
	}
	// A shared destination requires a private pin to a separately enrolled
	// direct chat. Never accept a shared ID, an alias, or a stale pin.
	pin := m.ConversationContactID
	matched := false
	for _, v := range c.Contacts {
		if v.ID == m.Contact.ID {
			return m, errors.New("scheduled_contact_has_conversation_scope")
		}
		if v.Phone != m.Contact.Phone && v.ID != pin {
			continue
		}
		if matched || !conversationPinPattern.MatchString(pin) || v.ID != pin ||
			v.Phone != m.Contact.Phone || v.GroupJID != "" || v.Label != m.Contact.Label {
			return m, errors.New("scheduled_conversation_binding_mismatch")
		}
		matched = true
	}
	if pin != "" && !matched {
		return m, errors.New("scheduled_conversation_binding_missing")
	}
	seen := map[string]bool{}
	for _, v := range m.Entries {
		if !scheduleIDPattern.MatchString(v.ID) || seen[v.ID] || v.Revision < 1 || v.ContactID != m.Contact.ID || v.Account != m.Account || v.IdentityHash == "" || !scheduleHashPattern.MatchString(v.ApprovalHash) || v.LocalTime == "" || !utf8.ValidString(v.Body) || len(v.Body) == 0 || len(v.Body) > 65536 || math.IsNaN(v.Due) || math.IsInf(v.Due, 0) || v.Due <= 0 {
			return m, errors.New("invalid_scheduled_entry")
		}
		seen[v.ID] = true
	}
	return m, nil
}
func scheduledBinding(m ScheduledManifest) string {
	raw, _ := json.Marshal(m)
	return m.Account + "|" + m.Contact.Phone + "|" + digest(string(raw))
}
func scheduledKey(m ScheduledManifest) string {
	return "scheduled:" + m.MigrationID + ":" + m.Contact.ID
}
func (b *Bridge) scheduledVerified(m ScheduledManifest) bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.verified[scheduledKey(m)] == scheduledBinding(m)
}
func (b *Bridge) scheduledVerify(w http.ResponseWriter, r *http.Request) {
	b.sendMu.Lock()
	defer b.sendMu.Unlock()
	// Empty object is deliberate: neither endpoint accepts an arbitrary recipient/path.
	var in struct{}
	if strictScheduledJSON(http.MaxBytesReader(w, r.Body, 1024), &in) != nil {
		failure(w, 400, "invalid_request")
		return
	}
	c, e := loadConfig(b.configPath)
	if e != nil || !b.ready(c) {
		failure(w, 409, "identity_or_connection_unverified")
		return
	}
	m, e := loadScheduled(c)
	if e != nil {
		failure(w, 409, "scheduled_configuration_invalid")
		return
	}
	// A failed lookup must not leave an earlier success usable.
	b.mu.Lock()
	delete(b.verified, scheduledKey(m))
	b.mu.Unlock()
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	lookup := b.scheduledLookupFn
	if lookup == nil {
		lookup = b.client.IsOnWhatsApp
	}
	found, e := lookup(ctx, []string{m.Contact.Phone})
	matched := false
	if e == nil && len(found) == 1 {
		v := found[0]
		pn := v.PhoneNumber
		if pn.IsEmpty() {
			pn = b.pn(ctx, v.JID)
		}
		matched = v.IsIn && pn.ToNonAD() == m.Contact.destination()
	}
	fresh, e2 := loadConfig(b.configPath)
	fm, e3 := loadScheduled(fresh)
	if e != nil || !matched || e2 != nil || e3 != nil || !b.ready(fresh) || scheduledBinding(fm) != scheduledBinding(m) {
		failure(w, 409, "recipient_unverified")
		return
	}
	b.mu.Lock()
	b.verified[scheduledKey(m)] = scheduledBinding(m)
	b.mu.Unlock()
	reply(w, 200, map[string]interface{}{"verified": true, "account": m.Account, "contact_id": m.Contact.ID, "address": m.Contact.Phone, "label": m.Contact.Label, "migration_id": m.MigrationID})
}

// Linked-device echoes of scheduled sends must not become writing examples
// or count as manual replies. The bridge reserves the exact ID before sending.
func (b *Bridge) scheduledEcho(c Config, info types.MessageInfo) bool {
	if c.Scheduled == nil || !info.IsFromMe {
		return false
	}
	var exists bool
	err := b.db.QueryRow(`SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='scheduled_outbox')`).Scan(&exists)
	if err == nil && exists {
		err = b.db.QueryRow(`SELECT EXISTS(SELECT 1 FROM scheduled_outbox WHERE message_id=?)`, string(info.ID)).Scan(&exists)
	}
	if err != nil {
		b.noteCaptureFault("scheduled_echo_lookup_failed")
		return true
	}
	return exists
}
func readScheduledRow(path string, in scheduledRequest, expected ScheduledEntry, expectedPhone string, now time.Time) error {
	u := url.URL{Scheme: "file", Path: path}
	q := u.Query()
	q.Set("mode", "ro")
	q.Set("_query_only", "1")
	q.Set("_busy_timeout", "1000")
	u.RawQuery = q.Encode()
	db, e := sql.Open("sqlite3", u.String())
	if e != nil {
		return e
	}
	defer db.Close()
	db.SetMaxOpenConns(1)
	tx, e := db.BeginTx(context.Background(), &sql.TxOptions{ReadOnly: true})
	if e != nil {
		return e
	}
	defer tx.Rollback()
	var row ScheduledEntry
	var state string
	var attempt sql.NullString
	e = tx.QueryRow(`SELECT id,revision,contact_id,body,due,local_time,account,identity_hash,approval_hash,state,attempt FROM messages WHERE id=?`, in.ScheduleID).Scan(&row.ID, &row.Revision, &row.ContactID, &row.Body, &row.Due, &row.LocalTime, &row.Account, &row.IdentityHash, &row.ApprovalHash, &state, &attempt)
	if e != nil {
		return e
	}
	if row != expected || state != "sending" || !attempt.Valid || attempt.String != in.Nonce {
		return errors.New("canonical_schedule_changed")
	}
	var phone, account, identity string
	if e = tx.QueryRow(`SELECT phone,account,identity_hash FROM contacts WHERE id=?`, row.ContactID).Scan(&phone, &account, &identity); e != nil {
		return e
	}
	if phone != expectedPhone || account != row.Account || identity != row.IdentityHash {
		return errors.New("canonical_contact_changed")
	}
	values := map[string]string{}
	rs, e := tx.Query(`SELECT key,value FROM settings WHERE key IN ('execution_backend','headless_enabled','paused')`)
	if e != nil {
		return e
	}
	for rs.Next() {
		var k, v string
		if e = rs.Scan(&k, &v); e != nil {
			rs.Close()
			return e
		}
		values[k] = v
	}
	e = rs.Err()
	rs.Close()
	if e != nil {
		return e
	}
	var backend string
	var enabled, paused bool
	if json.Unmarshal([]byte(values["execution_backend"]), &backend) != nil || json.Unmarshal([]byte(values["headless_enabled"]), &enabled) != nil || json.Unmarshal([]byte(values["paused"]), &paused) != nil || backend != "headless" || !enabled || paused {
		return errors.New("scheduler_paused_or_disabled")
	}
	current := float64(now.UnixNano()) / 1e9
	if current < row.Due || current > row.Due+45 {
		return errors.New("outside_approved_send_window")
	}
	return nil
}
func (b *Bridge) checkScheduled(in scheduledRequest) (Config, ScheduledManifest, ScheduledEntry, error) {
	c, e := loadConfig(b.configPath)
	var m ScheduledManifest
	var entry ScheduledEntry
	if e != nil || c.Scheduled == nil || !c.Scheduled.Enabled || !b.ready(c) {
		return c, m, entry, errors.New("scheduled_disabled_or_identity_unverified")
	}
	m, e = loadScheduled(c)
	if e != nil {
		return c, m, entry, e
	}
	if m.MigrationID != in.MigrationID || !b.scheduledVerified(m) {
		return c, m, entry, errors.New("scheduled_recipient_unverified")
	}
	for _, v := range m.Entries {
		if v.ID == in.ScheduleID {
			entry = v
			break
		}
	}
	now := time.Now()
	if entry.ID == "" || entry.Body != in.Body || digest(in.Body) != in.BodyHash || !noncePattern.MatchString(in.Nonce) || in.ExpiresAt <= now.UnixMilli() || in.ExpiresAt > now.Add(15*time.Second).UnixMilli() {
		return c, m, entry, errors.New("invalid_scheduled_permit")
	}
	if e = readScheduledRow(c.Scheduled.QueuePath, in, entry, m.Contact.Phone, now); e != nil {
		return c, m, entry, e
	}
	return c, m, entry, nil
}
func (b *Bridge) scheduledSend(w http.ResponseWriter, r *http.Request) {
	b.sendMu.Lock()
	defer b.sendMu.Unlock()
	var in scheduledRequest
	if strictScheduledJSON(http.MaxBytesReader(w, r.Body, 128*1024), &in) != nil {
		failure(w, 400, "invalid_request")
		return
	}
	c, m, entry, e := b.checkScheduled(in)
	if e != nil {
		failure(w, 409, "scheduled_permit_rejected")
		return
	}
	if _, e = b.db.Exec(scheduledSchema); e != nil {
		failure(w, 503, "scheduled_outbox_unavailable")
		return
	}
	id := b.generateID()
	_, e = b.db.Exec(`INSERT INTO scheduled_outbox(schedule_id,migration_id,nonce,contact,status,message_id,body_hash,source_time) VALUES(?,?,?,?,'reserved',?,?,'')`, entry.ID, m.MigrationID, in.Nonce, m.Contact.ID, string(id), in.BodyHash)
	if e != nil {
		failure(w, 409, "schedule_already_reserved_or_outbox_unavailable")
		return
	}
	chat := m.Contact.destination()
	b.showTyping(r.Context(), chat, in.Body, in.ExpiresAt)
	fresh, fm, fe, e := b.checkScheduled(in)
	if e != nil || time.Now().UnixMilli() >= in.ExpiresAt || float64(time.Now().UnixNano())/1e9 < entry.Due || float64(time.Now().UnixNano())/1e9 > entry.Due+45 || !reflect.DeepEqual(c.Scheduled, fresh.Scheduled) || scheduledBinding(m) != scheduledBinding(fm) || entry != fe || r.Context().Err() != nil {
		_, _ = b.db.Exec(`UPDATE scheduled_outbox SET status='not_started' WHERE schedule_id=?`, entry.ID)
		failure(w, 409, "scheduled_permit_changed")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	result, e := b.sendText(ctx, chat, &waE2E.Message{Conversation: proto.String(in.Body)}, whatsmeow.SendRequestExtra{ID: id, Timeout: 20 * time.Second})
	wrongChat := !result.Chat.IsEmpty() && "+"+b.pn(ctx, result.Chat).User != m.Contact.Phone
	if e != nil || result.ID != id || result.Timestamp.IsZero() || wrongChat {
		_, _ = b.db.Exec(`UPDATE scheduled_outbox SET status='uncertain' WHERE schedule_id=?`, entry.ID)
		reply(w, 202, map[string]interface{}{"status": "uncertain", "schedule_id": entry.ID, "nonce": in.Nonce})
		return
	}
	stamp := result.Timestamp.UTC().Format(time.RFC3339)
	if _, e = b.db.Exec(`UPDATE scheduled_outbox SET status='sent',source_time=? WHERE schedule_id=?`, stamp, entry.ID); e != nil {
		reply(w, 202, map[string]interface{}{"status": "uncertain", "schedule_id": entry.ID, "nonce": in.Nonce})
		return
	}
	// Stored separately from conversation observations; never enters model context.
	reply(w, 200, map[string]interface{}{"status": "sent", "schedule_id": entry.ID, "migration_id": m.MigrationID, "contact_id": m.Contact.ID, "nonce": in.Nonce, "message_id": string(id), "body_hash": in.BodyHash, "source_time": stamp, "evidence": "server_acknowledged", "delivery_or_read_confirmed": false, "purpose": "scheduled", "kind": "text"})
}
