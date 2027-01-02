// Headless linked-device bridge. Not built, installed, run or paired by default.
// Only selected chats are stored. There is no generic JID/media/file API.
package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
	"unicode/utf8"

	_ "github.com/mattn/go-sqlite3"
	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waCommon"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/store/sqlstore"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	waLog "go.mau.fi/whatsmeow/util/log"
	"google.golang.org/protobuf/proto"
	"rsc.io/qr"
)

const listenAddress = "127.0.0.1:8769"

var phonePattern = regexp.MustCompile(`^\+[1-9][0-9]{7,14}$`)
var idPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,79}$`)
var noncePattern = regexp.MustCompile(`^[a-f0-9]{32}$`)

type Contact struct {
	ID       string `json:"id"`
	Label    string `json:"label"`
	Phone    string `json:"phone,omitempty"`
	GroupJID string `json:"group_jid,omitempty"`
}
type Checkins struct {
	TimingMode   string   `json:"timing_mode,omitempty"`
	Enabled      bool     `json:"enabled"`
	ContactIDs   []string `json:"contact_ids"`
	ActivatedAt  string   `json:"activated_at"`
	AfterSeconds int      `json:"after_seconds"`
	Timezone     string   `json:"timezone"`
	QuietStart   int      `json:"quiet_start_hour"`
	QuietEnd     int      `json:"quiet_end_hour"`
}
type Config struct {
	ReadReceiptsEnabled       bool             `json:"read_receipts_enabled"`
	ReadReceiptsActivatedAt   string           `json:"read_receipts_activated_at"`
	RetainDisappearingSince   string           `json:"retain_disappearing_since"`
	RetainDisappearingLocally bool             `json:"retain_disappearing_locally"`
	Scheduled                 *ScheduledConfig `json:"scheduled,omitempty"`
	Checkins                  *Checkins        `json:"checkins,omitempty"`
	ReactionsEnabled          bool             `json:"reactions_enabled"`
	ReactionsActivatedAt      string           `json:"reactions_activated_at"`
	Account                   string           `json:"account"`
	SendingEnabled            bool             `json:"sending_enabled"`
	Contacts                  []Contact        `json:"contacts"`
}
type MessageMeta struct {
	ChatJID        string `json:"chat_jid,omitempty"`
	SenderJID      string `json:"sender_jid,omitempty"`
	ReactionTarget string `json:"reaction_target,omitempty"`
	ReactionAtMS   int64  `json:"reaction_at_ms,omitempty"`
	CaptureReason  string `json:"capture_reason,omitempty"`
	ReplyVisual    bool   `json:"reply_visual,omitempty"`
}
type Message struct {
	Meta       *MessageMeta `json:"meta,omitempty"`
	ID         string       `json:"id"`
	Direction  string       `json:"direction"`
	Text       string       `json:"text"`
	SourceTime string       `json:"source_time"`
	Kind       string       `json:"kind"`
	QuotedText *string      `json:"quoted_text"`
}

// CaptureContinuity is evidence from the independent bridge watchdog, not a
// promise that message history is complete. A reader never renews its heartbeat.
type CaptureContinuity struct {
	Version                  int    `json:"version"`
	Verified                 bool   `json:"verified"`
	Generation               string `json:"generation,omitempty"`
	Since                    string `json:"since,omitempty"`
	ObservedAt               string `json:"observed_at"`
	LastInvalidationReason   string `json:"last_invalidation_reason,omitempty"`
	LastInvalidatedAt        string `json:"last_invalidated_at,omitempty"`
	LastInvalidationSequence uint64 `json:"last_invalidation_sequence,omitempty"`
}

// Only fixed local codes, timing and booleans may enter these diagnostics.
// Never include protocol events, error strings, account data or message bodies.
type captureDiagnostic struct {
	Event                   string `json:"event"`
	Reason                  string `json:"reason"`
	At                      string `json:"at"`
	Sequence                uint64 `json:"sequence"`
	InvalidationSequence    uint64 `json:"invalidation_sequence,omitempty"`
	HeartbeatWallGapMS      *int64 `json:"heartbeat_wall_gap_ms,omitempty"`
	HeartbeatMonotonicGapMS *int64 `json:"heartbeat_monotonic_gap_ms,omitempty"`
	SinceCheckWallGapMS     *int64 `json:"since_check_wall_gap_ms,omitempty"`
	Disconnected            bool   `json:"disconnected"`
	KeepAliveFailed         bool   `json:"keepalive_failed"`
	Syncing                 bool   `json:"syncing"`
	CaptureFault            bool   `json:"capture_fault"`
}

var captureDiagnosticLogger = log.New(os.Stderr, "capture_continuity ", 0)

const captureHeartbeatInterval = 5 * time.Second
const captureHeartbeatMaxGap = 15 * time.Second

type Bridge struct {
	visitorsMu                         sync.Mutex
	visitors                           map[string]*visitorTurn
	joinedGroups                       func(context.Context) ([]*types.GroupInfo, error)
	groupInfo                          func(context.Context, types.JID) (*types.GroupInfo, error)
	client                             *whatsmeow.Client
	db                                 *sql.DB
	token                              string
	configPath                         string
	mu                                 sync.Mutex
	sendMu                             sync.Mutex
	qrMu                               sync.RWMutex
	qrPNG                              []byte
	pairRevision                       uint64
	pairState                          string
	verified                           map[string]string
	visuals                            map[visualKey]visualSource
	previewBusy                        atomic.Bool
	captureFault                       atomic.Bool
	continuityMu                       sync.Mutex
	continuityGeneration               string
	continuitySince                    time.Time
	continuityHeartbeat                time.Time
	continuityChecked                  time.Time
	continuityScope                    string
	continuityDisconnected             bool
	continuityKeepAliveFailed          bool
	continuitySyncing                  bool
	continuityDiagnosticSequence       uint64
	continuityLastInvalidationReason   string
	continuityLastInvalidatedAt        time.Time
	continuityLastInvalidationSequence uint64
	continuityLogFn                    func(captureDiagnostic)
	clockFn                            func() time.Time
	accountFn                          func() string
	connectedFn                        func() bool
	generateIDFn                       func() types.MessageID
	scheduledLookupFn                  func(context.Context, []string) ([]types.IsOnWhatsAppResponse, error)
	sendFn                             func(context.Context, types.JID, *waE2E.Message, whatsmeow.SendRequestExtra) (whatsmeow.SendResponse, error)
	chatPresence                       func(context.Context, types.JID, types.ChatPresence, types.ChatPresenceMedia) error
	markReadFn                         func(context.Context, []types.MessageID, time.Time, types.JID, types.JID) error
	privacyFn                          func(context.Context) (types.PrivacySettings, error)
}

func (b *Bridge) captureClock() time.Time {
	if b.clockFn != nil {
		return b.clockFn()
	}
	return time.Now()
}

func captureScope(c Config) string {
	// Sending switches and labels do not change what the bridge captures.
	type binding struct{ ID, Phone string }
	bindings := make([]binding, 0, len(c.Contacts))
	for _, v := range c.Contacts {
		bindings = append(bindings, binding{v.ID, v.address()})
	}
	raw, _ := json.Marshal(struct {
		Account  string
		Contacts []binding
	}{c.Account, bindings})
	return digest(string(raw))
}

func (b *Bridge) diagnosticLocked(event, reason string, now time.Time) *captureDiagnostic {
	b.continuityDiagnosticSequence++
	diagnostic := &captureDiagnostic{Event: event, Reason: reason, At: now.UTC().Format(time.RFC3339Nano),
		Sequence: b.continuityDiagnosticSequence, InvalidationSequence: b.continuityLastInvalidationSequence,
		Disconnected: b.continuityDisconnected, KeepAliveFailed: b.continuityKeepAliveFailed,
		Syncing: b.continuitySyncing, CaptureFault: b.captureFault.Load()}
	if !b.continuityHeartbeat.IsZero() {
		wall, monotonic := now.UTC().Sub(b.continuityHeartbeat.UTC()).Milliseconds(), now.Sub(b.continuityHeartbeat).Milliseconds()
		diagnostic.HeartbeatWallGapMS, diagnostic.HeartbeatMonotonicGapMS = &wall, &monotonic
	}
	if !b.continuityChecked.IsZero() {
		gap := now.UTC().Sub(b.continuityChecked.UTC()).Milliseconds()
		diagnostic.SinceCheckWallGapMS = &gap
	}
	return diagnostic
}

func (b *Bridge) logCaptureDiagnostic(diagnostic *captureDiagnostic) {
	if diagnostic == nil {
		return
	}
	if b.continuityLogFn != nil {
		b.continuityLogFn(*diagnostic)
		return
	}
	raw, _ := json.Marshal(diagnostic)
	captureDiagnosticLogger.Print(string(raw))
}

func (b *Bridge) noteCaptureFault(reason string) {
	b.captureFault.Store(true)
	b.continuityMu.Lock()
	diagnostic := b.diagnosticLocked("capture_fault", reason, b.captureClock())
	b.continuityMu.Unlock()
	b.logCaptureDiagnostic(diagnostic)
}

func (b *Bridge) invalidateContinuityLocked(reason string, now time.Time) *captureDiagnostic {
	var diagnostic *captureDiagnostic
	if b.continuityGeneration != "" || b.continuityLastInvalidationReason == "" {
		diagnostic = b.diagnosticLocked("invalidated", reason, now)
		b.continuityLastInvalidationReason = reason
		b.continuityLastInvalidatedAt = now
		b.continuityLastInvalidationSequence = diagnostic.Sequence
		diagnostic.InvalidationSequence = diagnostic.Sequence
	}
	b.continuityGeneration = ""
	b.continuitySince = time.Time{}
	return diagnostic
}

func (b *Bridge) interruptContinuity(reason string) {
	b.continuityMu.Lock()
	diagnostic := b.invalidateContinuityLocked(reason, b.captureClock())
	b.continuityMu.Unlock()
	b.logCaptureDiagnostic(diagnostic)
}

func (b *Bridge) captureEventLocked(reason string) *captureDiagnostic {
	now := b.captureClock()
	if diagnostic := b.invalidateContinuityLocked(reason, now); diagnostic != nil {
		return diagnostic
	}
	// Retain the initiating invalidation on the proof, while recording later
	// protocol event ordering without flooding logs with repeated unhealthy polls.
	return b.diagnosticLocked("event_while_unverified", reason, now)
}

func (b *Bridge) continuityHealthyLocked(c Config, now time.Time) (bool, *captureDiagnostic) {
	// UTC strips the monotonic component: on some systems it stops during sleep.
	wall := now.UTC()
	healthy := b.ready(c) && !b.continuityDisconnected && !b.continuityKeepAliveFailed && !b.continuitySyncing
	var diagnostic *captureDiagnostic
	reason := ""
	switch {
	case !b.continuityHeartbeat.IsZero() && wall.Before(b.continuityHeartbeat.UTC()):
		reason = "clock_regressed_since_heartbeat"
	case !b.continuityHeartbeat.IsZero() && wall.Sub(b.continuityHeartbeat.UTC()) > captureHeartbeatMaxGap:
		reason = "heartbeat_wall_gap"
	case !b.continuityHeartbeat.IsZero() && now.Sub(b.continuityHeartbeat) > captureHeartbeatMaxGap:
		reason = "heartbeat_monotonic_gap"
	case !b.continuityChecked.IsZero() && wall.Before(b.continuityChecked.UTC()):
		reason = "clock_regressed_since_check"
	case b.continuityScope != "" && b.continuityScope != captureScope(c):
		reason = "capture_scope_changed"
	}
	if reason != "" {
		diagnostic = b.invalidateContinuityLocked(reason, now)
	}
	if !healthy {
		reason = "transport_or_account_unverified"
		switch {
		case b.captureFault.Load():
			reason = "capture_fault"
		case b.continuityDisconnected:
			reason = "connection_interrupted"
		case b.continuityKeepAliveFailed:
			reason = "keepalive_unhealthy"
		case b.continuitySyncing:
			reason = "offline_sync_active"
		}
		if next := b.invalidateContinuityLocked(reason, now); diagnostic == nil {
			diagnostic = next
		}
	}
	b.continuityChecked = now
	return healthy, diagnostic
}

func (b *Bridge) sampleCaptureContinuity(c Config) {
	b.continuityMu.Lock()
	var invalidated, recovered *captureDiagnostic
	defer func() {
		b.continuityMu.Unlock()
		b.logCaptureDiagnostic(invalidated)
		b.logCaptureDiagnostic(recovered)
	}()
	now := b.captureClock()
	healthy, diagnostic := b.continuityHealthyLocked(c, now)
	invalidated = diagnostic
	b.continuityHeartbeat = now
	b.continuityScope = captureScope(c)
	if healthy && b.continuityGeneration == "" {
		var random [32]byte
		if _, err := rand.Read(random[:]); err != nil {
			return
		}
		b.continuityGeneration = hex.EncodeToString(random[:])
		b.continuitySince = now
		reason := b.continuityLastInvalidationReason
		if reason == "" {
			reason = "initial_sample"
		}
		recovered = b.diagnosticLocked("verified", reason, now)
	}
}

func (b *Bridge) captureContinuity(c Config) CaptureContinuity {
	b.continuityMu.Lock()
	var diagnostic *captureDiagnostic
	defer func() { b.continuityMu.Unlock(); b.logCaptureDiagnostic(diagnostic) }()
	now := b.captureClock()
	healthy, invalidated := b.continuityHealthyLocked(c, now)
	diagnostic = invalidated
	result := CaptureContinuity{Version: 1, ObservedAt: now.UTC().Format(time.RFC3339Nano)}
	if b.continuityLastInvalidationReason != "" {
		result.LastInvalidationReason = b.continuityLastInvalidationReason
		result.LastInvalidatedAt = b.continuityLastInvalidatedAt.UTC().Format(time.RFC3339Nano)
		result.LastInvalidationSequence = b.continuityLastInvalidationSequence
	}
	if !b.continuityHeartbeat.IsZero() {
		result.ObservedAt = b.continuityHeartbeat.UTC().Format(time.RFC3339Nano)
	}
	if healthy && b.continuityGeneration != "" {
		result.Verified = true
		result.Generation = b.continuityGeneration
		result.Since = b.continuitySince.UTC().Format(time.RFC3339Nano)
	}
	return result
}

func (b *Bridge) watchCaptureContinuity(ctx context.Context) {
	b.continuityMu.Lock()
	diagnostic := b.diagnosticLocked("watchdog_started", "process_runtime", b.captureClock())
	b.continuityMu.Unlock()
	b.logCaptureDiagnostic(diagnostic)
	sample := func() {
		c, err := loadConfig(b.configPath)
		if err != nil {
			b.interruptContinuity("watchdog_config_unavailable")
			return
		}
		b.sampleCaptureContinuity(c)
		b.expireVisuals()
		b.expireVisitors(c)
	}
	sample()
	ticker := time.NewTicker(captureHeartbeatInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			b.interruptContinuity("watchdog_stopped")
			return
		case <-ticker.C:
			// Read the actual clock, not a possibly queued pre-sleep tick value.
			sample()
		}
	}
}

func (b *Bridge) captureGenerationMatches(c Config, expected json.RawMessage) bool {
	if expected == nil {
		return true // Older clients retain existing safeguards only when omitted.
	}
	var generation string
	if json.Unmarshal(expected, &generation) != nil || len(generation) != 64 {
		return false
	}
	proof := b.captureContinuity(c)
	return proof.Verified && proof.Generation == generation
}

const schemaSQL = `CREATE TABLE IF NOT EXISTS away_optouts(contact TEXT PRIMARY KEY); CREATE TABLE IF NOT EXISTS messages(seq INTEGER PRIMARY KEY AUTOINCREMENT,contact TEXT NOT NULL,id TEXT NOT NULL,direction TEXT NOT NULL,body TEXT NOT NULL,source_time TEXT NOT NULL,kind TEXT NOT NULL,UNIQUE(contact,id)); CREATE INDEX IF NOT EXISTS capture_order ON messages(contact,source_time,seq); CREATE TABLE IF NOT EXISTS outbox(nonce TEXT PRIMARY KEY,contact TEXT NOT NULL,reply_to TEXT NOT NULL,status TEXT NOT NULL,message_id TEXT NOT NULL,body_hash TEXT NOT NULL,source_time TEXT NOT NULL); CREATE TABLE IF NOT EXISTS message_meta(contact TEXT NOT NULL,id TEXT NOT NULL,data TEXT NOT NULL,PRIMARY KEY(contact,id)); CREATE UNIQUE INDEX IF NOT EXISTS outbox_target_once ON outbox(contact,reply_to) WHERE status IN ('reserved','sent','uncertain');`

func privatePath(path string, directory bool) error {
	absolute, err := filepath.Abs(path)
	if err != nil {
		return err
	}
	for current := absolute; current != string(filepath.Separator); current = filepath.Dir(current) {
		info, e := os.Lstat(current)
		if os.IsNotExist(e) {
			continue
		}
		if e != nil {
			return e
		}
		if info.Mode()&os.ModeSymlink != 0 {
			return errors.New("symlink_refused")
		}
	}
	info, err := os.Stat(absolute)
	if err != nil {
		return err
	}
	if info.IsDir() != directory || (!directory && !info.Mode().IsRegular()) || info.Mode().Perm()&0077 != 0 {
		return errors.New("private_permissions_required")
	}
	stat, ok := info.Sys().(*syscall.Stat_t)
	if !ok || int(stat.Uid) != os.Geteuid() || (!directory && stat.Nlink != 1) {
		return errors.New("private_owner_or_link_required")
	}
	return nil
}
func loadConfig(path string) (Config, error) {
	var c Config
	if err := privatePath(path, false); err != nil {
		return c, err
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return c, err
	}
	if len(raw) > 65536 {
		return c, errors.New("config_too_large")
	}
	if err = json.Unmarshal(raw, &c); err != nil {
		return c, err
	}
	if !phonePattern.MatchString(c.Account) || len(c.Contacts) > 100 {
		return c, errors.New("invalid_config")
	}
	if c.RetainDisappearingLocally {
		if _, err := time.Parse(time.RFC3339Nano, c.RetainDisappearingSince); err != nil {
			return c, errors.New("invalid_retention_activation")
		}
	}
	ids, phones := map[string]bool{}, map[string]bool{}
	for _, v := range c.Contacts {
		if !idPattern.MatchString(v.ID) || !v.validAddress() || v.address() == c.Account || v.Label == "" || ids[v.ID] || phones[v.address()] {
			return c, errors.New("invalid_contact")
		}
		ids[v.ID] = true
		phones[v.address()] = true
	}
	if c.Checkins != nil && c.Checkins.TimingMode != "" && c.Checkins.TimingMode != "last_activity_hourly" {
		return c, errors.New("invalid_checkins")
	}
	if c.Checkins != nil && c.Checkins.Enabled {
		q := c.Checkins
		_, stampErr := time.Parse(time.RFC3339Nano, q.ActivatedAt)
		_, zoneErr := time.LoadLocation(q.Timezone)
		quietEnd := 9
		if q.TimingMode == "last_activity_hourly" {
			quietEnd = 8
		}
		if stampErr != nil || zoneErr != nil || q.AfterSeconds != 10800 || q.QuietStart != 21 || q.QuietEnd != quietEnd || len(q.ContactIDs) == 0 {
			return c, errors.New("invalid_checkins")
		}
		seen := map[string]bool{}
		for _, id := range q.ContactIDs {
			if !ids[id] || seen[id] {
				return c, errors.New("invalid_checkin_scope")
			}
			seen[id] = true
		}
	}
	if c.ReactionsEnabled {
		if _, err := time.Parse(time.RFC3339Nano, c.ReactionsActivatedAt); err != nil {
			return c, errors.New("invalid_reaction_activation")
		}
	}
	if c.ReadReceiptsEnabled {
		if _, err := time.Parse(time.RFC3339Nano, c.ReadReceiptsActivatedAt); err != nil {
			return c, errors.New("invalid_read_receipt_activation")
		}
	}
	return c, nil
}
func digest(value string) string {
	sum := sha256.Sum256([]byte(value))
	return hex.EncodeToString(sum[:])
}
func (b *Bridge) account() string {
	if b.accountFn != nil {
		return b.accountFn()
	}
	if b.client.Store.ID == nil {
		return ""
	}
	return "+" + b.client.Store.ID.User
}
func (b *Bridge) ready(c Config) bool {
	connected := false
	if b.connectedFn != nil {
		connected = b.connectedFn()
	} else {
		connected = b.client.IsConnected()
	}
	return !b.captureFault.Load() && connected && b.account() == c.Account
}
func (b *Bridge) generateID() types.MessageID {
	if b.generateIDFn != nil {
		return b.generateIDFn()
	}
	return b.client.GenerateMessageID()
}
func (b *Bridge) sendText(ctx context.Context, to types.JID, msg *waE2E.Message, extra whatsmeow.SendRequestExtra) (whatsmeow.SendResponse, error) {
	if b.sendFn != nil {
		return b.sendFn(ctx, to, msg, extra)
	}
	return b.client.SendMessage(ctx, to, msg, extra)
}
func (b *Bridge) pn(ctx context.Context, jid types.JID) types.JID {
	jid = jid.ToNonAD()
	if jid.Server == types.HiddenUserServer {
		value, err := b.client.Store.LIDs.GetPNForLID(ctx, jid)
		if err == nil {
			return value.ToNonAD()
		}
		return types.EmptyJID
	}
	return jid
}
func (b *Bridge) contactForChat(jid types.JID) (Config, Contact, bool) {
	c, err := loadConfig(b.configPath)
	if err != nil || !b.ready(c) {
		reason := "capture_transport_unavailable"
		if err != nil {
			reason = "capture_config_unavailable"
		}
		b.interruptContinuity(reason)
		return c, Contact{}, false
	}
	jid = b.pn(context.Background(), jid)
	if jid.Server != types.DefaultUserServer && jid.Server != types.GroupServer {
		return c, Contact{}, false
	}
	for _, v := range c.Contacts {
		if v.destination() == jid {
			return c, v, true
		}
	}
	return c, Contact{}, false
}
func (b *Bridge) contact(id string) (Config, Contact, error) {
	c, err := loadConfig(b.configPath)
	if err != nil {
		return c, Contact{}, errors.New("config_unavailable")
	}
	for _, v := range c.Contacts {
		if v.ID == id {
			return c, v, nil
		}
	}
	return c, Contact{}, errors.New("contact_not_allowlisted")
}

// Privacy classification is explicit so the dashboard can distinguish deliberate
// omissions from missing or unsupported content. A historical timer-setting
// timestamp alone does not mean this message expires.
func privateMessage(m *waE2E.Message) bool { return privacyReason(m, 0) != "" }
func privacyReason(m *waE2E.Message, depth int) string {
	if m == nil {
		return ""
	}
	if depth >= 16 {
		return "privacy_metadata_unavailable"
	}
	if m.GetViewOnceMessage() != nil || m.GetViewOnceMessageV2() != nil || m.GetViewOnceMessageV2Extension() != nil || m.GetImageMessage().GetViewOnce() || m.GetVideoMessage().GetViewOnce() || m.GetAudioMessage().GetViewOnce() || m.GetExtendedTextMessage().GetViewOnce() {
		return "view_once_message"
	}
	reason := ""
	if m.GetEphemeralMessage() != nil {
		reason = "disappearing_message"
	}
	contexts := []*waE2E.ContextInfo{m.GetImageMessage().GetContextInfo(), m.GetVideoMessage().GetContextInfo(), m.GetAudioMessage().GetContextInfo(), m.GetStickerMessage().GetContextInfo(), m.GetDocumentMessage().GetContextInfo(), m.GetExtendedTextMessage().GetContextInfo()}
	for _, c := range contexts {
		if c.GetExpiration() != 0 {
			reason = "disappearing_message"
		} else if len(c.GetEphemeralSharedSecret()) != 0 {
			return "privacy_metadata_unavailable"
		}
	}
	for _, nested := range []*waE2E.Message{m.GetEphemeralMessage().GetMessage(), m.GetDeviceSentMessage().GetMessage(), m.GetDocumentWithCaptionMessage().GetMessage(), m.GetLottieStickerMessage().GetMessage(), m.GetEditedMessage().GetMessage(), m.GetBotInvokeMessage().GetMessage(), m.GetProtocolMessage().GetEditedMessage()} {
		nestedReason := privacyReason(nested, depth+1)
		if nestedReason == "view_once_message" || nestedReason == "privacy_metadata_unavailable" {
			return nestedReason
		}
		if nestedReason != "" {
			reason = nestedReason
		}
	}
	return reason
}

// Follow only ordinary containers already supported by the pinned SDK. Never
// unwrap ephemeral/view-once envelopes here or traverse quoted messages.
func ordinaryContent(m *waE2E.Message) *waE2E.Message { return unwrappedContent(m, false) }
func unwrappedContent(m *waE2E.Message, retainEphemeral bool) *waE2E.Message {
	for depth := 0; m != nil && depth < 16; depth++ {
		var nested *waE2E.Message
		switch {
		case retainEphemeral && m.GetEphemeralMessage() != nil:
			nested = m.GetEphemeralMessage().GetMessage()
		case m.GetDeviceSentMessage() != nil:
			nested = m.GetDeviceSentMessage().GetMessage()
		case m.GetDocumentWithCaptionMessage() != nil:
			nested = m.GetDocumentWithCaptionMessage().GetMessage()
		case m.GetLottieStickerMessage() != nil:
			nested = m.GetLottieStickerMessage().GetMessage()
		case m.GetEditedMessage() != nil:
			nested = m.GetEditedMessage().GetMessage()
		case m.GetBotInvokeMessage() != nil:
			nested = m.GetBotInvokeMessage().GetMessage()
		default:
			return m
		}
		m = nested
	}
	return nil
}
func messageText(m *waE2E.Message) (string, string) {
	if m == nil || privateMessage(m) {
		return "", "unsupported"
	}
	return readableMessageText(ordinaryContent(m))
}
func readableMessageText(m *waE2E.Message) (string, string) {
	if m.GetConversation() != "" {
		return m.GetConversation(), "text"
	}
	if x := m.GetExtendedTextMessage(); x != nil {
		return x.GetText(), "text"
	}
	if reaction := m.GetReactionMessage(); reaction != nil {
		return reaction.GetText(), "reaction"
	}
	// Archive captions only. Preview sources stay in memory for a short time.
	if x := m.GetImageMessage(); x != nil {
		return x.GetCaption(), "image"
	}
	if x := m.GetVideoMessage(); x != nil {
		if x.GetGifPlayback() {
			return x.GetCaption(), "gif"
		}
		return x.GetCaption(), "video"
	}
	if m.GetStickerMessage() != nil {
		return "", "sticker"
	}
	if m.GetAudioMessage() != nil {
		return "", "audio"
	}
	if x := m.GetDocumentMessage(); x != nil {
		return x.GetCaption(), "document"
	}
	return "", "unsupported"
}
func (b *Bridge) put(contact string, m Message) error {
	if m.ID == "" || len(m.ID) > 200 || len(m.Text) > 32000 {
		return errors.New("invalid_message")
	}
	tx, err := b.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var priorKind, priorMeta string
	queryErr := tx.QueryRow(`SELECT m.kind,COALESCE(mm.data,'{}') FROM messages m LEFT JOIN message_meta mm ON mm.contact=m.contact AND mm.id=m.id WHERE m.contact=? AND m.id=?`, contact, m.ID).Scan(&priorKind, &priorMeta)
	if queryErr != nil && !errors.Is(queryErr, sql.ErrNoRows) {
		return queryErr
	}
	if queryErr == nil && m.Kind != "deleted" {
		previous := MessageMeta{}
		if err := json.Unmarshal([]byte(priorMeta), &previous); err != nil {
			return err
		}
		if m.Meta != nil && groupPattern.MatchString(previous.ChatJID) && previous.SenderJID != "" && m.Meta.SenderJID != "" && previous.SenderJID != m.Meta.SenderJID {
			return nil
		}
		if priorKind == "deleted" {
			return nil
		}
		switch previous.CaptureReason {
		case "view_once_message", "privacy_metadata_unavailable", "disappearing_message":
			m.Text, m.Kind = "", "unsupported"
			if m.Meta == nil {
				m.Meta = &MessageMeta{}
			}
			m.Meta.CaptureReason = previous.CaptureReason
			m.Meta.ReplyVisual = false
		case "disappearing_retained":
			if m.Meta == nil {
				m.Meta = &MessageMeta{}
			}
			if m.Meta.CaptureReason == "" {
				m.Meta.CaptureReason = previous.CaptureReason
			}
		}
	}
	_, err = tx.Exec(`INSERT INTO messages(contact,id,direction,body,source_time,kind) VALUES(?,?,?,?,?,?)
 ON CONFLICT(contact,id) DO UPDATE SET direction=excluded.direction,body=excluded.body,kind=excluded.kind`, contact, m.ID, m.Direction, m.Text, m.SourceTime, m.Kind)
	if err != nil {
		return err
	}
	if m.Meta != nil {
		raw, e := json.Marshal(m.Meta)
		if e != nil {
			return e
		}
		_, err = tx.Exec(`INSERT INTO message_meta(contact,id,data) VALUES(?,?,?) ON CONFLICT(contact,id) DO UPDATE SET data=excluded.data`, contact, m.ID, string(raw))
		if err != nil {
			return err
		}
	}
	return tx.Commit()
}
func (b *Bridge) receive(evt interface{}) {
	switch v := evt.(type) {
	case *events.Message:
		config, contact, ok := b.contactForChat(v.Info.Chat)
		if !ok {
			b.receiveVisitor(config, v)
			return
		}
		if b.scheduledEcho(config, v.Info) {
			return
		}
		reason := privacyReason(v.RawMessage, 0)
		messageReason := privacyReason(v.Message, 0)
		if reason == "" || messageReason == "view_once_message" || messageReason == "privacy_metadata_unavailable" {
			reason = messageReason
		}
		if v.IsEphemeral && reason == "" {
			reason = "disappearing_message"
		}
		if v.IsViewOnce || v.IsViewOnceV2 || v.IsViewOnceV2Extension {
			reason = "view_once_message"
		}
		private := reason != ""
		activated, _ := time.Parse(time.RFC3339Nano, config.RetainDisappearingSince)
		retain := config.RetainDisappearingLocally && !v.Info.Timestamp.Before(activated) && reason == "disappearing_message"
		content := unwrappedContent(v.Message, retain)
		if v.Message == nil && v.RawMessage != nil {
			content = unwrappedContent(v.RawMessage, retain)
		}
		body, kind := "", "unsupported"
		if !private {
			// Album envelopes contain counts only. The actual items arrive separately.
			if content.GetAlbumMessage() != nil {
				return
			}
			body, kind = messageText(content)
			if kind == "unsupported" {
				reason = "unsupported_message_type"
			}
			if content == nil {
				reason = "content_not_captured"
			}
			if kind == "text" && body == "" {
				kind = "unsupported"
				reason = "empty_text"
			}
		} else if retain {
			if text, textKind := readableMessageText(content); textKind == "text" && text != "" || textKind == "reaction" {
				body, kind, reason = text, textKind, "disappearing_retained"
			}
		}
		id := string(v.Info.ID)
		direction := "incoming"
		if v.Info.IsFromMe {
			direction = "outgoing"
		}
		// Read only protocol metadata across privacy wrappers, even when content
		// retention is disabled, so an edit cannot leave stale original text.
		protocolContent := unwrappedContent(v.Message, true)
		if v.Message == nil {
			protocolContent = unwrappedContent(v.RawMessage, true)
		}
		if p := protocolContent.GetProtocolMessage(); p != nil {
			if p.GetType() != waE2E.ProtocolMessage_MESSAGE_EDIT && p.GetType() != waE2E.ProtocolMessage_REVOKE {
				return
			}
			key := p.GetKey()
			if key == nil || key.GetID() == "" || !key.GetFromMe() {
				return
			}
			// fromMe is relative to the sender, not this linked device. Only
			// the captured original's sender may edit/revoke its content.
			var targetDirection string
			targetErr := b.db.QueryRow(`SELECT direction FROM messages WHERE contact=? AND id=?`, contact.ID, key.GetID()).Scan(&targetDirection)
			if targetErr != nil && !(errors.Is(targetErr, sql.ErrNoRows) && p.GetType() == waE2E.ProtocolMessage_REVOKE) {
				return
			}
			if contact.GroupJID != "" {
				var raw string
				var meta MessageMeta
				err := b.db.QueryRow("SELECT data FROM message_meta WHERE contact=? AND id=?", contact.ID, key.GetID()).Scan(&raw)
				if err != nil || json.Unmarshal([]byte(raw), &meta) != nil || meta.SenderJID != v.Info.Sender.ToNonAD().String() {
					return
				}
			}
			if targetErr == nil && targetDirection != direction {
				return
			}
			if remote := key.GetRemoteJID(); remote != "" {
				jid, err := types.ParseJID(remote)
				if err != nil {
					return
				}
				pn := b.pn(context.Background(), jid)
				if pn != contact.destination() && (contact.GroupJID != "" || pn.Server != types.DefaultUserServer || "+"+pn.User != config.Account) {
					return
				}
			}
			id = key.GetID()
			if p.GetType() == waE2E.ProtocolMessage_REVOKE {
				body, kind, reason = "[Message deleted]", "deleted", ""
			} else if private {
				body, kind = "", "unsupported"
				if retain {
					text, textKind := readableMessageText(unwrappedContent(p.GetEditedMessage(), true))
					if textKind == "text" && text != "" || textKind == "reaction" {
						body, kind, reason = text, textKind, "disappearing_retained"
					}
				}
			} else {
				content = ordinaryContent(p.GetEditedMessage())
				body, kind = messageText(p.GetEditedMessage())
				reason = ""
				if kind == "unsupported" {
					reason = "unsupported_message_type"
				}
				if kind == "text" && body == "" {
					kind = "unsupported"
					reason = "empty_text"
				}
			}
		}
		meta := &MessageMeta{ChatJID: v.Info.Chat.ToNonAD().String(), SenderJID: v.Info.Sender.ToNonAD().String(), CaptureReason: reason}
		if reaction := content.GetReactionMessage(); reaction != nil && (!private || retain) {
			key := reaction.GetKey()
			if key == nil || key.GetID() == "" {
				return
			}
			if remote := key.GetRemoteJID(); remote != "" {
				jid, e := types.ParseJID(remote)
				if e != nil {
					return
				}
				pn := b.pn(context.Background(), jid)
				if pn != contact.destination() && (contact.GroupJID != "" || pn.Server != types.DefaultUserServer || "+"+pn.User != config.Account) {
					return
				}
			}
			meta.ReactionTarget = key.GetID()
			meta.ReactionAtMS = reaction.GetSenderTimestampMS()
		}
		b.mu.Lock()
		meta.ReplyVisual = direction == "incoming" && !private && reason == "" && visualKind(kind)
		message := Message{ID: id, Direction: direction, Text: body, SourceTime: v.Info.Timestamp.UTC().Format(time.RFC3339), Kind: kind, Meta: meta}
		err := b.put(contact.ID, message)
		if err == nil {
			b.rememberVisual(config, contact, message, content)
		}
		b.mu.Unlock()
		if err != nil {
			b.noteCaptureFault("incoming_persistence_failed")
			if b.client != nil {
				go b.client.Disconnect()
			}
		}
	case *events.UndecryptableMessage:
		if v.DecryptFailMode == events.DecryptFailHide {
			return
		}
		config, contact, ok := b.contactForChat(v.Info.Chat)
		if !ok || b.scheduledEcho(config, v.Info) {
			return
		}
		reason := "decrypt_failed"
		if v.IsUnavailable {
			reason = "not_delivered_to_linked_device"
		}
		if v.UnavailableType == events.UnavailableTypeViewOnce {
			reason = "view_once_message"
		}
		direction := "incoming"
		if v.Info.IsFromMe {
			direction = "outgoing"
		}
		id := string(v.Info.ID)
		b.mu.Lock()
		var count int
		err := b.db.QueryRow(`SELECT COUNT(*) FROM messages WHERE contact=? AND id=?`, contact.ID, id).Scan(&count)
		if err == nil && count == 0 {
			err = b.put(contact.ID, Message{ID: id, Direction: direction, Kind: "unsupported", SourceTime: v.Info.Timestamp.UTC().Format(time.RFC3339), Meta: &MessageMeta{CaptureReason: reason}})
		}
		b.mu.Unlock()
		if err != nil {
			b.noteCaptureFault("incoming_persistence_failed")
		}

	case *events.Connected:
		b.continuityMu.Lock()
		b.continuityDisconnected = false
		b.continuityKeepAliveFailed = false
		b.continuitySyncing = false
		diagnostic := b.captureEventLocked("connected_event")
		b.continuityMu.Unlock()
		b.logCaptureDiagnostic(diagnostic)
		c, err := loadConfig(b.configPath)
		if err != nil || b.account() != c.Account {
			if b.client != nil {
				b.client.Disconnect()
			}
			return
		}
		b.qrMu.Lock()
		b.qrPNG = nil
		b.qrMu.Unlock()
	case *events.LoggedOut:
		b.continuityMu.Lock()
		b.continuityDisconnected = true
		diagnostic := b.captureEventLocked("logged_out_event")
		b.continuityMu.Unlock()
		b.logCaptureDiagnostic(diagnostic)
		b.qrMu.Lock()
		b.qrPNG = nil
		b.qrMu.Unlock()
	case *events.Disconnected, *events.StreamError, events.PermanentDisconnect:
		reason := "permanent_disconnect_event"
		switch evt.(type) {
		case *events.Disconnected:
			reason = "disconnected_event"
		case *events.StreamError:
			reason = "stream_error_event"
		}
		b.continuityMu.Lock()
		b.continuityDisconnected = true
		diagnostic := b.captureEventLocked(reason)
		b.continuityMu.Unlock()
		b.logCaptureDiagnostic(diagnostic)
	case *events.KeepAliveTimeout:
		b.continuityMu.Lock()
		b.continuityKeepAliveFailed = true
		diagnostic := b.captureEventLocked("keepalive_timeout_event")
		b.continuityMu.Unlock()
		b.logCaptureDiagnostic(diagnostic)
	case *events.KeepAliveRestored:
		b.continuityMu.Lock()
		b.continuityKeepAliveFailed = false
		diagnostic := b.captureEventLocked("keepalive_restored_event")
		b.continuityMu.Unlock()
		b.logCaptureDiagnostic(diagnostic)
	case *events.OfflineSyncPreview:
		b.continuityMu.Lock()
		b.continuitySyncing = true
		diagnostic := b.captureEventLocked("offline_sync_preview_event")
		b.continuityMu.Unlock()
		b.logCaptureDiagnostic(diagnostic)
	case *events.OfflineSyncCompleted:
		b.continuityMu.Lock()
		b.continuitySyncing = false
		diagnostic := b.captureEventLocked("offline_sync_completed_event")
		b.continuityMu.Unlock()
		b.logCaptureDiagnostic(diagnostic)
	}
	// HistorySync and unselected chat contents are deliberately not persisted.
	// Existing per-contact archives remain; a capture-gap marker is required on activation.
}

// These are per-response budgets, never limits on the lifetime of a chat.
// Allow room for the identity and continuity envelope under the client's 2 MB cap.
const maxCaptureRows = 5000
const maxCaptureText = 1000000
const maxCaptureJSON = 1750000

type captureWindow struct {
	List       []Message
	PreviousID string
	Token      string
}

// Every reader, including preview and all pre-send rechecks, sees the same
// contiguous suffix. Read one extra row to prove overlap with the local archive.
func (b *Bridge) latestWindow(account string, v Contact) (captureWindow, error) {
	rows, err := b.db.Query(`SELECT m.id,m.direction,m.body,m.source_time,m.kind,COALESCE(x.data,'')
        FROM messages m LEFT JOIN message_meta x ON x.contact=m.contact AND x.id=m.id
        WHERE m.contact=? ORDER BY m.source_time DESC,m.seq DESC LIMIT ?`, v.ID, maxCaptureRows+1)
	if err != nil {
		return captureWindow{}, err
	}
	defer rows.Close()
	window := captureWindow{List: []Message{}}
	size, wire := 0, 2
	for rows.Next() {
		var m Message
		var meta string
		if err = rows.Scan(&m.ID, &m.Direction, &m.Text, &m.SourceTime, &m.Kind, &meta); err != nil {
			return captureWindow{}, err
		}
		if meta != "" && json.Unmarshal([]byte(meta), &m.Meta) != nil {
			return captureWindow{}, errors.New("metadata_unavailable")
		}
		encoded, err := json.Marshal(m)
		if err != nil {
			return captureWindow{}, err
		}
		size += len(m.Text)
		wire += len(encoded) + 1
		if len(window.List) == maxCaptureRows || size > maxCaptureText || wire > maxCaptureJSON {
			if len(window.List) == 0 || m.ID == "" {
				return captureWindow{}, errors.New("message_window_limit")
			}
			window.PreviousID = m.ID
			break
		}
		window.List = append(window.List, m)
	}
	if err = rows.Err(); err != nil {
		return captureWindow{}, err
	}
	slices.Reverse(window.List)
	raw, err := json.Marshal([]any{account, v.ID, v.address(), v.Label, window.PreviousID, window.List})
	if err != nil {
		return captureWindow{}, err
	}
	window.Token = digest(string(raw))
	return window, nil
}

func (b *Bridge) messages(contact string) ([]Message, string, error) {
	c, v, err := b.contact(contact)
	if err != nil {
		return nil, "", err
	}
	window, err := b.latestWindow(c.Account, v)
	return window.List, window.Token, err
}
func reply(w http.ResponseWriter, status int, data interface{}) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}
func failure(w http.ResponseWriter, status int, code string) {
	reply(w, status, map[string]interface{}{"status": "not_started", "code": code})
}
func (b *Bridge) authorized(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if recover() != nil {
				b.noteCaptureFault("http_handler_failed")
				if r.URL.Path == "/v1/away-reply" || r.URL.Path == "/v1/send" || r.URL.Path == "/v1/scheduled-send" {
					reply(w, 202, map[string]interface{}{"status": "uncertain", "code": "handler_failed"})
				} else {
					failure(w, 503, "handler_failed")
				}
			}
		}()
		host, _, err := net.SplitHostPort(r.RemoteAddr)
		if err != nil || host != "127.0.0.1" {
			failure(w, 403, "loopback_required")
			return
		}
		if r.Host != listenAddress || r.Header.Get("Origin") != "" {
			failure(w, 403, "local_backend_only")
			return
		}
		supplied, validPrefix := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !validPrefix {
			failure(w, 403, "authentication_required")
			return
		}
		if len(supplied) != len(b.token) || subtle.ConstantTimeCompare([]byte(supplied), []byte(b.token)) != 1 {
			failure(w, 403, "authentication_required")
			return
		}
		next.ServeHTTP(w, r)
	})
}
func (b *Bridge) handlers() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/contacts", b.syncContacts)
	mux.HandleFunc("GET /v1/away-inbox", b.awayInbox)
	mux.HandleFunc("POST /v1/away-reply", b.awayReply)
	mux.HandleFunc("GET /v1/status", func(w http.ResponseWriter, r *http.Request) {
		c, err := loadConfig(b.configPath)
		if err != nil {
			b.interruptContinuity("status_config_unavailable")
			failure(w, 503, "config_unavailable")
			return
		}
		b.qrMu.RLock()
		qrAvailable, revision, pairState := len(b.qrPNG) > 0, b.pairRevision, b.pairState
		b.qrMu.RUnlock()
		reply(w, 200, map[string]interface{}{"capabilities": []string{"scheduled_messages_v1", "idle_checkins_v1", "message_reactions_v1", "capture_continuity_v1", "capture_classification_v1", "read_receipts_v1", "group_replies_v1", "typing_indicator_v1", "reply_previews_v1", "linked_contacts_v1", "away_inbox_v1", "rolling_capture_v1"}, "schema_version": 1, "paired": b.account() != "", "connected": b.ready(c), "account": b.account(), "sending_enabled": c.SendingEnabled, "capture_healthy": !b.captureFault.Load(), "capture": "live_allowlisted_events_only", "capture_continuity": b.captureContinuity(c), "history_coverage": "partial", "pairing_qr_available": qrAvailable, "pairing_revision": revision, "pairing_state": pairState})
	})
	mux.HandleFunc("GET /v1/pair-qr", func(w http.ResponseWriter, r *http.Request) {
		b.qrMu.RLock()
		defer b.qrMu.RUnlock()
		if len(b.qrPNG) == 0 {
			failure(w, 404, "no_pairing_qr")
			return
		}
		w.Header().Set("Content-Type", "image/png")
		w.Header().Set("Cache-Control", "no-store")
		_, _ = w.Write(b.qrPNG)
	})
	mux.HandleFunc("POST /v1/verify", func(w http.ResponseWriter, r *http.Request) {
		var in struct {
			ContactID string `json:"contact_id"`
		}
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&in) != nil {
			failure(w, 400, "invalid_request")
			return
		}
		c, v, err := b.contact(in.ContactID)
		if err != nil || !b.ready(c) {
			failure(w, 409, "identity_or_connection_unverified")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
		defer cancel()
		if !b.verifyRecipient(ctx, c, v) {
			failure(w, 409, "recipient_unverified")
			return
		}
		b.mu.Lock()
		fresh, current, err := b.contact(v.ID)
		if err != nil || fresh.Account != c.Account || current != v || !b.ready(fresh) {
			b.mu.Unlock()
			failure(w, 409, "identity_or_connection_unverified")
			return
		}
		b.verified[v.ID] = c.Account + "|" + v.address()
		b.mu.Unlock()
		reply(w, 200, map[string]interface{}{"verified": true, "contact_id": v.ID, "address": v.address(), "account": c.Account, "label": v.Label})
	})
	mux.HandleFunc("GET /v1/groups", b.groups)
	mux.HandleFunc("GET /v1/messages", func(w http.ResponseWriter, r *http.Request) {
		c, v, err := b.contact(r.URL.Query().Get("contact_id"))
		if err != nil || !b.ready(c) {
			failure(w, 409, "identity_or_connection_unverified")
			return
		}
		b.mu.Lock()
		defer b.mu.Unlock()
		if b.verified[v.ID] != c.Account+"|"+v.address() {
			failure(w, 409, "recipient_unverified")
			return
		}
		window, err := b.latestWindow(c.Account, v)
		if err != nil {
			failure(w, 409, "history_window_unavailable")
			return
		}
		fresh, current, err := b.contact(v.ID)
		if err != nil || fresh.Account != c.Account || current != v || !b.ready(fresh) {
			failure(w, 409, "identity_or_connection_unverified")
			return
		}
		reply(w, 200, map[string]interface{}{"contact_id": v.ID, "account": c.Account, "address": v.address(), "label": v.Label, "messages": window.List, "previous_id": window.PreviousID, "context_token": window.Token, "capture_continuity": b.captureContinuity(c), "history_coverage": "partial"})
	})
	mux.HandleFunc("POST /v1/reply-previews", b.replyPreviews)
	mux.HandleFunc("POST /v1/send", b.send)
	mux.HandleFunc("POST /v1/scheduled-verify", b.scheduledVerify)
	mux.HandleFunc("POST /v1/scheduled-send", b.scheduledSend)
	mux.HandleFunc("GET /v1/outbox", func(w http.ResponseWriter, r *http.Request) {
		nonce := r.URL.Query().Get("nonce")
		if !noncePattern.MatchString(nonce) {
			failure(w, 400, "invalid_nonce")
			return
		}
		var contact, status, id, hash, stamp string
		err := b.db.QueryRow(`SELECT contact,status,message_id,body_hash,source_time FROM outbox WHERE nonce=?`, nonce).Scan(&contact, &status, &id, &hash, &stamp)
		if err != nil {
			failure(w, 404, "unknown_attempt")
			return
		}
		reply(w, 200, map[string]interface{}{"contact_id": contact, "status": status, "message_id": id, "body_hash": hash, "source_time": stamp})
	})
	return b.authorized(mux)
}
func lastSubstantive(list []Message) *Message {
	for i := len(list) - 1; i >= 0; i-- {
		if list[i].Kind != "reaction" {
			return &list[i]
		}
	}
	return nil
}
func ownerAcknowledged(list []Message, target string) bool {
	for _, m := range list {
		if m.Kind == "reaction" && m.Direction == "outgoing" && m.Meta != nil && m.Meta.ReactionTarget == target {
			return true
		}
	}
	return false
}
func checkinAllowed(c Config, cid string, list []Message, target, incomingID, lastID string, now time.Time) bool {
	q := c.Checkins
	if q != nil && q.TimingMode == "last_activity_hourly" {
		return hourlyCheckinAllowed(c, cid, list, target, incomingID, lastID, now)
	}
	if q != nil && q.TimingMode != "" {
		return false
	}
	if q == nil || !q.Enabled || len(list) == 0 {
		return false
	}
	allowed := false
	for _, id := range q.ContactIDs {
		if id == cid {
			allowed = true
		}
	}
	start, e := time.Parse(time.RFC3339Nano, q.ActivatedAt)
	zone, z := time.LoadLocation(q.Timezone)
	if !allowed || e != nil || z != nil || now.Sub(start) < 3*time.Hour {
		return false
	}
	hour := now.In(zone).Hour()
	if hour >= 21 || hour < 9 {
		return false
	}
	latest := lastSubstantive(list)
	if latest == nil || latest.Direction != "outgoing" || latest.Kind != "text" || list[len(list)-1].ID != lastID {
		return false
	}
	var incoming *Message
	for i := len(list) - 1; i >= 0; i-- {
		if list[i].Direction == "incoming" && list[i].Kind != "reaction" {
			incoming = &list[i]
			break
		}
	}
	if incoming == nil || incoming.Kind != "text" || incoming.ID != incomingID || target != "checkin:"+digest(incomingID) {
		return false
	}
	activity, a := time.Parse(time.RFC3339Nano, list[len(list)-1].SourceTime)
	inTime, b := time.Parse(time.RFC3339Nano, incoming.SourceTime)
	return a == nil && b == nil && now.Sub(activity) >= 3*time.Hour && now.Sub(activity) <= 24*time.Hour && now.Sub(inTime) <= 24*time.Hour && !inTime.After(activity)
}

// Hourly scheduling belongs to the caller. This gate independently validates
// actual conversation inactivity, local sending hours and the same incoming turn.
// Activation time does not restart the user's three-hour inactivity clock.
func hourlyCheckinAllowed(c Config, cid string, list []Message, target, incomingID, lastID string, now time.Time) bool {
	q := c.Checkins
	if q == nil || !q.Enabled || q.TimingMode != "last_activity_hourly" || q.AfterSeconds != 10800 || q.QuietStart != 21 || q.QuietEnd != 8 || len(list) == 0 || list[len(list)-1].ID != lastID {
		return false
	}
	allowed := false
	for _, id := range q.ContactIDs {
		if id == cid {
			allowed = true
		}
	}
	activation, activationErr := time.Parse(time.RFC3339Nano, q.ActivatedAt)
	zone, zoneErr := time.LoadLocation(q.Timezone)
	if !allowed || activationErr != nil || zoneErr != nil || activation.After(now) {
		return false
	}
	if hour := now.In(zone).Hour(); hour < 8 || hour >= 21 {
		return false
	}
	var latest, incoming *Message
	var activity, latestAt, incomingAt time.Time
	for i := range list {
		m := &list[i]
		stamp, err := time.Parse(time.RFC3339Nano, m.SourceTime)
		if err != nil || stamp.After(now) || (m.Direction != "incoming" && m.Direction != "outgoing") {
			return false
		}
		if activity.IsZero() || stamp.After(activity) {
			activity = stamp
		}
		if m.Kind == "reaction" {
			continue
		}
		if latest == nil || !stamp.Before(latestAt) {
			latest, latestAt = m, stamp
		}
		if m.Direction == "incoming" && (incoming == nil || !stamp.Before(incomingAt)) {
			incoming, incomingAt = m, stamp
		}
	}
	return latest != nil && latest.Direction == "outgoing" && latest.Kind == "text" && incoming != nil && incoming.Kind == "text" && incoming.ID == incomingID && target == "checkin:"+digest(incomingID) && !incomingAt.After(latestAt) && now.Sub(activity) >= 3*time.Hour
}
func reactionAllowed(c Config, target *Message, emoji string, now time.Time) bool {
	if !c.ReactionsEnabled || target == nil || target.Kind != "text" || target.Direction != "incoming" || target.Meta == nil || target.Meta.ChatJID == "" || target.Meta.SenderJID == "" {
		return false
	}
	allowed := map[string]bool{"👍": true, "❤️": true, "😂": true, "😮": true, "😢": true, "🙏": true}
	stamp, e := time.Parse(time.RFC3339Nano, target.SourceTime)
	start, a := time.Parse(time.RFC3339Nano, c.ReactionsActivatedAt)
	return allowed[emoji] && e == nil && a == nil && !stamp.Before(start) && now.Sub(stamp) >= 0 && now.Sub(stamp) <= 24*time.Hour
}
func (b *Bridge) send(w http.ResponseWriter, r *http.Request) {
	b.sendMu.Lock()
	defer b.sendMu.Unlock()
	var in struct {
		RoutineWindow     string          `json:"routine_window"`
		AwayRevision      int             `json:"away_revision"`
		Purpose           string          `json:"purpose"`
		IncomingID        string          `json:"incoming_id"`
		LastMessageID     string          `json:"last_message_id"`
		CaptureGeneration json.RawMessage `json:"capture_generation"`
		ContactID         string          `json:"contact_id"`
		ReplyTo           string          `json:"reply_to"`
		ContextToken      string          `json:"context_token"`
		Nonce             string          `json:"nonce"`
		Body              string          `json:"body"`
		BodyHash          string          `json:"body_hash"`
		ExpiresAt         int64           `json:"expires_at_ms"`
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&in) != nil {
		failure(w, 400, "invalid_request")
		return
	}
	c, v, err := b.contact(in.ContactID)
	if err != nil || !b.ready(c) || !c.SendingEnabled {
		failure(w, 409, "sending_disabled_or_identity_unverified")
		return
	}
	if v.GroupJID != "" {
		ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
		allowed := b.verifyRecipient(ctx, c, v)
		cancel()
		if !allowed {
			failure(w, 409, "group_posting_unavailable")
			return
		}
	}
	if in.Purpose == "checkin" && !b.captureGenerationMatches(c, in.CaptureGeneration) {
		failure(w, 409, "capture_continuity_changed")
		return
	}
	now := time.Now().UnixMilli()
	if !noncePattern.MatchString(in.Nonce) || in.ExpiresAt <= now || in.ExpiresAt > now+15000 || utf8.RuneCountInString(in.Body) < 1 || utf8.RuneCountInString(in.Body) > 240 || digest(in.Body) != in.BodyHash {
		failure(w, 400, "invalid_or_expired_permit")
		return
	}
	b.mu.Lock()
	locked := true
	defer func() {
		if locked {
			b.mu.Unlock()
		}
	}()
	if b.verified[v.ID] != c.Account+"|"+v.address() {
		failure(w, 409, "recipient_unverified")
		return
	}
	var previous string
	err = b.db.QueryRow(`SELECT status FROM outbox WHERE nonce=?`, in.Nonce).Scan(&previous)
	if err == nil {
		failure(w, 409, "nonce_already_reserved_never_replay")
		return
	}
	if err != sql.ErrNoRows {
		failure(w, 503, "outbox_unavailable")
		return
	}
	list, token, err := b.messages(v.ID)
	if err != nil || token != in.ContextToken || (len(list) == 0 && in.Purpose != "owner_message") {
		failure(w, 409, "context_changed")
		return
	}
	latest := lastSubstantive(list)
	if in.Purpose == "owner_message" {
		// Unanswered incoming messages retain the stricter reply-only route.
		if (len(list) != 0 && (latest == nil || latest.Direction != "outgoing")) ||
			in.ReplyTo != "owner:"+token || in.AwayRevision != 0 ||
			!b.consumeOwnerReview(v.ID, in.Nonce, token, in.BodyHash, in.ExpiresAt) {
			failure(w, 409, "invalid_or_expired_permit")
			return
		}
	} else if in.Purpose == "routine" {
		if v.GroupJID != "" || in.AwayRevision != 0 || !routineDue(list, in.ReplyTo, in.RoutineWindow, in.IncomingID, in.LastMessageID, time.Now()) ||
			!b.captureGenerationMatches(c, in.CaptureGeneration) || !b.consumeRoutine(v.ID, in.Nonce, token, in.ReplyTo, in.BodyHash, in.RoutineWindow, in.ExpiresAt, in.CaptureGeneration) {
			failure(w, 409, "invalid_or_expired_permit")
			return
		}
	} else if in.Purpose == "checkin" {
		if !checkinAllowed(c, v.ID, list, in.ReplyTo, in.IncomingID, in.LastMessageID, time.Now()) {
			failure(w, 409, "checkin_not_allowed")
			return
		}
	} else {
		if latest == nil || latest.ID != in.ReplyTo || latest.Direction != "incoming" || !replyable(*latest) || ownerAcknowledged(list, in.ReplyTo) {
			failure(w, 409, "context_changed")
			return
		}
		if in.Purpose != "" && in.Purpose != "reply" && in.Purpose != "reaction" {
			failure(w, 400, "invalid_or_expired_permit")
			return
		}
	}
	var reactionMeta *MessageMeta
	var reactionParticipant string
	if in.Purpose == "reaction" {
		if !reactionAllowed(c, latest, in.Body, time.Now()) {
			failure(w, 409, "reaction_not_allowed")
			return
		}
		chat, e := types.ParseJID(latest.Meta.ChatJID)
		if e != nil {
			failure(w, 409, "reaction_not_allowed")
			return
		}
		_, bound, ok := b.contactForChat(chat)
		if !ok || bound.ID != v.ID {
			failure(w, 409, "reaction_not_allowed")
			return
		}
		sender, e := types.ParseJID(latest.Meta.SenderJID)
		if e != nil || !v.validSender(b.pn(r.Context(), sender), sender) {
			failure(w, 409, "reaction_not_allowed")
			return
		}
		reactionParticipant = sender.ToNonAD().String()
		reactionMeta = &MessageMeta{ChatJID: latest.Meta.ChatJID, ReactionTarget: latest.ID, ReactionAtMS: time.Now().UnixMilli()}
	}
	id := b.generateID()
	_, err = b.db.Exec(`INSERT INTO outbox(nonce,contact,reply_to,status,message_id,body_hash,source_time) VALUES(?,?,?,'reserved',?,?,?)`, in.Nonce, v.ID, in.ReplyTo, string(id), in.BodyHash, "")
	if err != nil {
		failure(w, 503, "reservation_failed")
		return
	}
	// Do not block the incoming-event handler while waiting for a network ack.
	b.mu.Unlock()
	locked = false
	if in.Purpose != "reaction" {
		b.showTyping(r.Context(), v.destination(), in.Body, in.ExpiresAt)
	}
	fresh, configErr := loadConfig(b.configPath)
	stillAllowlisted := false
	for _, current := range fresh.Contacts {
		if current.ID == v.ID && current.address() == v.address() {
			stillAllowlisted = true
		}
	}
	if configErr != nil || fresh.Account != c.Account || !fresh.SendingEnabled || !stillAllowlisted || !b.ready(fresh) || r.Context().Err() != nil || time.Now().UnixMilli() >= in.ExpiresAt {
		_, _ = b.db.Exec(`UPDATE outbox SET status='not_started' WHERE nonce=?`, in.Nonce)
		failure(w, 409, "invalid_or_expired_permit")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	// Recheck context after the durable reservation and configuration read.
	b.mu.Lock()
	freshList, freshToken, freshErr := b.messages(v.ID)
	b.mu.Unlock()
	allowed := freshErr == nil && freshToken == in.ContextToken
	if in.Purpose == "checkin" {
		allowed = allowed && checkinAllowed(fresh, v.ID, freshList, in.ReplyTo, in.IncomingID, in.LastMessageID, time.Now())
	}
	if in.Purpose == "reaction" {
		allowed = allowed && reactionAllowed(fresh, lastSubstantive(freshList), in.Body, time.Now())
	}
	if !allowed {
		_, _ = b.db.Exec(`UPDATE outbox SET status='not_started' WHERE nonce=?`, in.Nonce)
		failure(w, 409, "context_changed")
		return
	}
	message := &waE2E.Message{Conversation: proto.String(in.Body)}
	if reactionMeta != nil {
		message = &waE2E.Message{ReactionMessage: &waE2E.ReactionMessage{Key: &waCommon.MessageKey{ID: proto.String(in.ReplyTo), FromMe: proto.Bool(false), RemoteJID: proto.String(reactionMeta.ChatJID)}, Text: proto.String(in.Body), SenderTimestampMS: proto.Int64(reactionMeta.ReactionAtMS)}}
		if v.GroupJID != "" {
			message.ReactionMessage.Key.Participant = proto.String(reactionParticipant)
		}
	}
	if in.Purpose == "checkin" && !b.captureGenerationMatches(fresh, in.CaptureGeneration) {
		_, _ = b.db.Exec(`UPDATE outbox SET status='not_started' WHERE nonce=?`, in.Nonce)
		failure(w, 409, "capture_continuity_changed")
		return
	}
	readReceiptStatus := b.markReplyRead(ctx, fresh, v, freshList, in.ReplyTo, in.Purpose)
	// Receipt I/O must not extend a send permit or bypass a new owner pause.
	finalConfig, finalErr := loadConfig(b.configPath)
	finalAllowed := finalErr == nil && finalConfig.Account == c.Account && finalConfig.SendingEnabled && b.ready(finalConfig) && ctx.Err() == nil && time.Now().UnixMilli() < in.ExpiresAt
	bindingExists := false
	for _, contact := range finalConfig.Contacts {
		if contact.ID == v.ID && contact.address() == v.address() {
			bindingExists = true
		}
	}
	b.mu.Lock()
	_, finalToken, finalCaptureErr := b.messages(v.ID)
	b.mu.Unlock()
	if in.AwayRevision != 0 {
		a, active := b.window(finalConfig, time.Now())
		finalAllowed = finalAllowed && active && a.Revision == in.AwayRevision
	}
	if in.Purpose == "routine" {
		finalAllowed = finalAllowed && b.captureGenerationMatches(finalConfig, in.CaptureGeneration) && routineDue(freshList, in.ReplyTo, in.RoutineWindow, in.IncomingID, in.LastMessageID, time.Now())
	}
	if !finalAllowed || !bindingExists || finalCaptureErr != nil || finalToken != in.ContextToken {
		_, _ = b.db.Exec(`UPDATE outbox SET status='not_started' WHERE nonce=?`, in.Nonce)
		failure(w, 409, "context_changed")
		return
	}
	result, err := b.sendText(ctx, v.destination(), message, whatsmeow.SendRequestExtra{ID: id, Timeout: 20 * time.Second})
	wrongChat := !result.Chat.IsEmpty() && b.pn(ctx, result.Chat) != v.destination()
	if err != nil || result.ID != id || result.Timestamp.IsZero() || wrongChat {
		_, _ = b.db.Exec(`UPDATE outbox SET status='uncertain' WHERE nonce=?`, in.Nonce)
		reply(w, 202, map[string]interface{}{"status": "uncertain", "contact_id": v.ID, "nonce": in.Nonce})
		return
	}
	stamp := result.Timestamp.UTC().Format(time.RFC3339)
	_, err = b.db.Exec(`UPDATE outbox SET status='sent',source_time=? WHERE nonce=?`, stamp, in.Nonce)
	if err != nil {
		reply(w, 202, map[string]interface{}{"status": "uncertain", "contact_id": v.ID, "nonce": in.Nonce})
		return
	}
	kind := "text"
	if reactionMeta != nil {
		kind = "reaction"
	}
	if b.put(v.ID, Message{ID: string(id), Direction: "outgoing", Text: in.Body, SourceTime: stamp, Kind: kind, Meta: reactionMeta}) != nil {
		b.noteCaptureFault("outgoing_persistence_failed")
	}
	reply(w, 200, map[string]interface{}{"status": "sent", "contact_id": v.ID, "nonce": in.Nonce, "message_id": string(id), "body_hash": in.BodyHash, "source_time": stamp, "evidence": "server_acknowledged", "delivery_or_read_confirmed": false, "read_receipt_status": readReceiptStatus, "purpose": in.Purpose, "kind": kind, "meta": reactionMeta})
}
func run() error {
	data := flag.String("data", "", "owner-only data directory")
	config := flag.String("config", "", "owner-only allowlist configuration")
	tokenFile := flag.String("token-file", "", "owner-only bearer token file")
	pair := flag.Bool("pair", false, "explicitly approved new linked-device pairing")
	flag.Parse()
	if *data == "" || *config == "" || *tokenFile == "" {
		return errors.New("explicit_paths_required")
	}
	syscall.Umask(0077)
	if err := privatePath(*data, true); err != nil {
		return err
	}
	lock, err := bridgeLease(*data)
	if err != nil {
		return err
	}
	defer lock.Close()
	if _, err := loadConfig(*config); err != nil {
		return err
	}
	if err := privatePath(*tokenFile, false); err != nil {
		return err
	}
	raw, err := os.ReadFile(*tokenFile)
	if err != nil {
		return err
	}
	token := strings.TrimSpace(string(raw))
	if !regexp.MustCompile(`^[A-Za-z0-9_-]{43,128}$`).MatchString(token) {
		return errors.New("invalid_authentication_token")
	}
	sessionPath := filepath.Join(*data, "device.db")
	if _, err = os.Stat(sessionPath); os.IsNotExist(err) && !*pair {
		return errors.New("pairing_not_approved_or_completed")
	}
	for _, path := range []string{sessionPath, filepath.Join(*data, "messages.db")} {
		if _, err := os.Lstat(path); err == nil {
			if err = privatePath(path, false); err != nil {
				return err
			}
		}
	}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	listener, err := net.Listen("tcp", listenAddress)
	if err != nil {
		return errors.New("loopback_port_unavailable")
	}
	defer listener.Close()
	container, err := sqlstore.New(ctx, "sqlite3", "file:"+sessionPath+"?_foreign_keys=on", waLog.Noop)
	if err != nil {
		return errors.New("session_store_unavailable")
	}
	defer container.Close()
	devices, err := container.GetAllDevices(ctx)
	if err != nil {
		return errors.New("session_unavailable")
	}
	if len(devices) == 0 {
		if !*pair {
			return errors.New("pairing_required")
		}
		devices = append(devices, container.NewDevice())
	}
	device := devices[0]
	if device.ID == nil && !*pair {
		return errors.New("pairing_required")
	}
	db, err := sql.Open("sqlite3", "file:"+filepath.Join(*data, "messages.db")+"?_foreign_keys=on&_busy_timeout=5000")
	if err != nil {
		return errors.New("message_store_unavailable")
	}
	defer db.Close()
	db.SetMaxOpenConns(1)
	_, err = db.Exec(`PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA secure_delete=ON;` + schemaSQL)
	if err != nil {
		return errors.New("schema_unavailable")
	}
	bridge := &Bridge{client: whatsmeow.NewClient(device, waLog.Noop), db: db, token: token, configPath: *config, verified: map[string]string{}}
	bridge.joinedGroups = bridge.client.GetJoinedGroups
	bridge.groupInfo = bridge.client.GetGroupInfo
	bridge.chatPresence = bridge.client.SendChatPresence
	bridge.client.SetMediaHTTPClient(&http.Client{Transport: limitedMediaTransport{}, Timeout: 5 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }})
	bridge.client.AddEventHandler(bridge.receive)
	go bridge.watchCaptureContinuity(ctx)
	if device.ID == nil {
		channel, err := bridge.client.GetQRChannel(ctx)
		if err != nil {
			return errors.New("pairing_channel_unavailable")
		}
		go func() {
			for evt := range channel {
				if evt.Event == "code" {
					image, e := pairImage(evt.Code)
					if e == nil {
						bridge.qrMu.Lock()
						bridge.qrPNG = image
						bridge.pairRevision++
						bridge.pairState = "waiting_for_scan"
						bridge.qrMu.Unlock()
					}
				} else {
					bridge.qrMu.Lock()
					bridge.qrPNG = nil
					if evt.Event == "success" {
						bridge.pairState = "paired"
					} else {
						bridge.pairState = "expired_or_unavailable"
					}
					bridge.qrMu.Unlock()
				}
			}
		}()
	}
	defer bridge.client.Disconnect()
	go func() {
		if bridge.client.Connect() != nil {
			bridge.qrMu.Lock()
			bridge.pairState = "connection_unavailable"
			bridge.qrPNG = nil
			bridge.qrMu.Unlock()
		}
	}()
	server := &http.Server{Handler: bridge.handlers(), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second, WriteTimeout: 40 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192, ErrorLog: log.New(io.Discard, "", 0)}
	go func() {
		<-ctx.Done()
		stop, c := context.WithTimeout(context.Background(), 5*time.Second)
		defer c()
		_ = server.Shutdown(stop)
	}()
	if err = server.Serve(listener); err != nil && err != http.ErrServerClosed {
		return errors.New("local_server_failed")
	}
	return nil
}
func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "headless_bridge_stopped_safely")
		os.Exit(2)
	}
}
func pairImage(value string) ([]byte, error) {
	code, err := qr.Encode(value, qr.M)
	if err != nil {
		return nil, err
	}
	const scale = 8
	size := (code.Size + 8) * scale
	picture := image.NewGray(image.Rect(0, 0, size, size))
	for y := 0; y < size; y++ {
		for x := 0; x < size; x++ {
			shade := uint8(255)
			if code.Black(x/scale-4, y/scale-4) {
				shade = 0
			}
			picture.SetGray(x, y, color.Gray{Y: shade})
		}
	}
	var buffer bytes.Buffer
	err = png.Encode(&buffer, picture)
	return buffer.Bytes(), err
}
func bridgeLease(data string) (*os.File, error) {
	path := filepath.Join(data, "bridge.lock")
	file, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return nil, errors.New("bridge_lock_unavailable")
	}
	if privatePath(path, false) != nil {
		file.Close()
		return nil, errors.New("bridge_lock_invalid")
	}
	if syscall.Flock(int(file.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
		file.Close()
		return nil, errors.New("another_bridge_is_running")
	}
	return file, nil
}
