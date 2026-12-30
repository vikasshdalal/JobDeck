package main

import (
	"context"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/proto"
)

// Unenrolled chats have no permanent message archive or general sending binding.
// Keep just a short recent turn in RAM. Only a one-shot reply to the exact
// event is possible, and only while the same account-wide rule is active.
type awayWindow struct {
	Since     time.Time `json:"sassy_since"`
	Enabled   bool
	Everyone  bool
	Revision  int
	Period    string
	Start     time.Time
	End       time.Time
	Activated time.Time `json:"activated_at"`
}

func (b *Bridge) window(c Config, now time.Time) (awayWindow, bool) {
	var a awayWindow
	path := filepath.Join(filepath.Dir(b.configPath), "..", "away.json")
	if !c.SendingEnabled || !b.ready(c) || privatePath(path, false) != nil {
		return a, false
	}
	raw, err := os.ReadFile(path)
	if err != nil || len(raw) > 65536 || json.Unmarshal(raw, &a) != nil {
		return a, false
	}
	return a, a.Enabled && a.Everyone && a.Period != "" && a.Revision > 0 && !a.Activated.IsZero() && !a.Start.IsZero() && !now.Before(a.Start) && !now.Before(a.Activated) && now.Before(a.End)
}

type visitorTurn struct {
	contact                          Contact
	account, speaker, period, target string
	stamp                            time.Time
	revision                         int
	texts                            []string
	pending                          bool
}

func (v *visitorTurn) current(c Config, a awayWindow, now time.Time) bool {
	if v.account != c.Account || v.revision != a.Revision || v.period != a.Period || now.Sub(v.stamp) > 15*time.Minute {
		return false
	}
	for _, bound := range c.Contacts {
		if bound.address() == v.contact.address() {
			return false
		}
	}
	return true
}

var groupCall = regexp.MustCompile("(?i)^\\s*(?:(?:hey|hi|hello|ok|okay|yo|dear)[ ,!]+)?@?sassy\\b|[,!?]\\s*@?sassy[?! .]*$|\\bsassy\\s*\\?$")
var stopVisitor = regexp.MustCompile("(?i)^\\s*(?:please\\s+)?(?:stop|unsubscribe)(?:\\s+(?:replying|messaging|texting|sending)(?:\\s+me)?)?[.! ]*$|\\b(?:leave me alone|don['’]?t (?:reply|text|message|contact) me|do not contact me)\\b")

func (b *Bridge) receiveVisitor(c Config, m *events.Message) {
	now := time.Now()
	a, active := b.window(c, now)
	if !active {
		return
	}
	chat := b.pn(context.Background(), m.Info.Chat)
	contact := Contact{}
	switch chat.Server {
	case types.DefaultUserServer:
		contact.Phone = "+" + chat.User
	case types.GroupServer:
		contact.GroupJID = chat.String()
	default:
		return
	}
	if !contact.validAddress() || contact.address() == c.Account {
		return
	}
	contact.ID = "visitor-" + digest(c.Account+"|"+contact.address())
	v := &visitorTurn{contact: contact, account: c.Account, period: a.Period, revision: a.Revision, stamp: m.Info.Timestamp,
		speaker: m.Info.Sender.ToNonAD().String(), target: digest(string(m.Info.ID))}
	if m.Info.ID == "" || !v.current(c, a, now) || v.stamp.Before(a.Start) || v.stamp.Before(a.Since) || v.stamp.Before(a.Activated) || v.stamp.After(now.Add(5*time.Second)) {
		return
	}
	b.visitorsMu.Lock()
	defer b.visitorsMu.Unlock()
	if b.visitors == nil {
		b.visitors = make(map[string]*visitorTurn)
	}
	for id, t := range b.visitors {
		if !t.current(c, a, now) {
			delete(b.visitors, id)
		}
	}
	previous := b.visitors[contact.ID]
	if previous != nil && (previous.stamp.After(v.stamp) || previous.target == v.target) {
		return
	}
	if previous == nil && len(b.visitors) >= 512 {
		return
	}
	// Even an unsupported newer message, revoke or manual reply cancels the turn.
	b.visitors[contact.ID] = v
	if m.SourceWebMsg != nil || m.UnavailableRequestID != "" || m.Info.IsFromMe || m.IsEphemeral || m.IsViewOnce || m.IsViewOnceV2 || m.IsViewOnceV2Extension || privateMessage(m.RawMessage) || privateMessage(m.Message) || m.IsEdit {
		return
	}
	if !contact.validSender(b.pn(context.Background(), m.Info.Sender), m.Info.Sender) {
		return
	}
	body, kind := messageText(m.Message)
	body = strings.TrimSpace(body)
	if kind != "text" || body == "" || len(body) > 4096 || contact.GroupJID != "" && !groupCall.MatchString(body) {
		return
	}
	if stopVisitor.MatchString(body) {
		b.db.Exec("INSERT OR IGNORE INTO away_optouts(contact) VALUES(?)", contact.ID)
		return
	}
	if previous != nil && previous.speaker == v.speaker {
		v.texts = append(v.texts, previous.texts...)
		if len(v.texts) > 3 {
			v.texts = v.texts[len(v.texts)-3:]
		}
	}
	v.texts = append(v.texts, body)
	v.pending = true
}

func (b *Bridge) visitorCount(v *visitorTurn) (int, bool) {
	var count, day, blocked int
	err := b.db.QueryRow("SELECT count(*),coalesce(sum(source_time>=?),0),(SELECT count(*) FROM away_optouts WHERE contact=?) FROM outbox WHERE contact=? AND status IN ('sent','uncertain','reserved')",
		time.Now().Add(-24*time.Hour).UTC().Format(time.RFC3339), v.contact.ID, v.contact.ID).Scan(&count, &day, &blocked)
	if err != nil || blocked != 0 || day >= 30 {
		return 0, false
	}
	var repeated int
	err = b.db.QueryRow("SELECT count(*) FROM outbox WHERE contact=? AND reply_to=? AND status!='not_started'", v.contact.ID, v.target).Scan(&repeated)
	return count, err == nil && repeated == 0
}

func (b *Bridge) awayInbox(w http.ResponseWriter, r *http.Request) {
	c, err := loadConfig(b.configPath)
	now := time.Now()
	a, ok := b.window(c, now)
	b.visitorsMu.Lock()
	defer b.visitorsMu.Unlock()
	if err != nil || !ok {
		b.visitors = nil
		failure(w, 409, "away_inactive")
		return
	}
	rows := []map[string]any{}
	for key, v := range b.visitors {
		if !v.current(c, a, now) {
			delete(b.visitors, key)
			continue
		}
		if !v.pending || now.Sub(v.stamp) < 2*time.Second || len(rows) >= 12 {
			continue
		}
		_, ok := b.visitorCount(v)
		if !ok {
			v.pending = false
			continue
		}
		var prior int
		if b.db.QueryRow("SELECT count(*) FROM outbox WHERE contact=? AND status='sent' AND source_time>=?", key, a.Activated.UTC().Format(time.RFC3339)).Scan(&prior) != nil {
			continue
		}
		rows = append(rows, map[string]any{"key": key, "target": v.target, "texts": v.texts, "group": v.contact.GroupJID != "", "prior": prior, "timestamp": v.stamp.UTC().Format(time.RFC3339)})
	}
	reply(w, 200, map[string]any{"account": c.Account, "revision": a.Revision, "turns": rows})
}

// No address parameter. A permit only claims an existing unhandled inbound event.
func (b *Bridge) awayReply(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Key, Target, Body, Account, Nonce string
		Revision                          int
		Expires                           int64
		OptOut                            bool
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
	dec.DisallowUnknownFields()
	if dec.Decode(&in) != nil || !noncePattern.MatchString(in.Nonce) || utf8.RuneCountInString(in.Body) > 240 || !in.OptOut && strings.TrimSpace(in.Body) == "" {
		failure(w, 400, "invalid_away_permit")
		return
	}
	b.sendMu.Lock()
	defer b.sendMu.Unlock()
	valid := func() (*visitorTurn, Config, bool) {
		c, err := loadConfig(b.configPath)
		now := time.Now()
		a, ok := b.window(c, now)
		v := b.visitors[in.Key]
		return v, c, err == nil && ok && c.Account == in.Account && a.Revision == in.Revision && v != nil && v.current(c, a, now) && v.pending && v.target == in.Target && now.Sub(v.stamp) >= 2*time.Second && in.Expires > now.UnixMilli() && in.Expires <= now.Add(20*time.Second).UnixMilli()
	}
	b.visitorsMu.Lock()
	v, c, ok := valid()
	b.visitorsMu.Unlock()
	if !ok {
		failure(w, 409, "away_context_changed")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	// For DMs both protocol sender and chat were verified as this exact PN on
	// receipt. For groups also verify current membership and posting rights.
	if !in.OptOut && v.contact.GroupJID != "" && !b.verifyRecipient(ctx, c, v.contact) {
		failure(w, 409, "group_unavailable")
		return
	}
	b.visitorsMu.Lock()
	current, _, ok := valid()
	if !ok || v != current || ctx.Err() != nil {
		b.visitorsMu.Unlock()
		failure(w, 409, "away_context_changed")
		return
	}
	v.pending = false
	if in.OptOut {
		_, err := b.db.Exec("INSERT OR IGNORE INTO away_optouts(contact) VALUES(?)", in.Key)
		b.visitorsMu.Unlock()
		if err != nil {
			failure(w, 503, "optout_unavailable")
			return
		}
		reply(w, 200, map[string]string{"status": "held"})
		return
	}
	if _, ok = b.visitorCount(v); !ok {
		b.visitorsMu.Unlock()
		failure(w, 409, "away_limit")
		return
	}
	id := b.generateID()
	_, err := b.db.Exec("INSERT INTO outbox(nonce,contact,reply_to,status,message_id,body_hash,source_time) VALUES(?,?,?,'reserved',?,?,?)", in.Nonce, in.Key, in.Target, string(id), digest(in.Body), time.Now().UTC().Format(time.RFC3339))
	b.visitorsMu.Unlock()
	if err != nil {
		failure(w, 409, "reservation_failed")
		return
	}
	result, err := b.sendText(ctx, v.contact.destination(), &waE2E.Message{Conversation: proto.String(in.Body)}, whatsmeow.SendRequestExtra{ID: id, Timeout: 20 * time.Second})
	status := "uncertain"
	if err == nil && result.ID == id && !result.Timestamp.IsZero() && (result.Chat.IsEmpty() || b.pn(ctx, result.Chat) == v.contact.destination()) {
		status = "sent"
	}
	if _, err = b.db.Exec("UPDATE outbox SET status=? WHERE nonce=?", status, in.Nonce); err != nil {
		status = "uncertain"
	}
	reply(w, 200, map[string]string{"status": status, "nonce": in.Nonce})
}

// Scrub ephemeral context even when there is no traffic or workers are paused.
func (b *Bridge) expireVisitors(c Config) {
	b.visitorsMu.Lock()
	defer b.visitorsMu.Unlock()
	if len(b.visitors) == 0 {
		return
	}
	now := time.Now()
	a, ok := b.window(c, now)
	for key, v := range b.visitors {
		if !ok || !v.current(c, a, now) {
			delete(b.visitors, key)
		}
	}
}
