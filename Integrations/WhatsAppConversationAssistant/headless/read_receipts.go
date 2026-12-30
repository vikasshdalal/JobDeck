package main

import (
	"context"
	"time"

	"go.mau.fi/whatsmeow/types"
)

// Acknowledge only the new text batch actually processed for an ordinary reply.
// No presence, typing simulation, played receipts, backlog sweep or privacy edits.
func (b *Bridge) markReplyRead(ctx context.Context, c Config, contact Contact, list []Message, targetID, purpose string) string {
	if !c.ReadReceiptsEnabled || !c.SendingEnabled || !b.ready(c) {
		return "disabled"
	}
	if purpose == "checkin" {
		return "not_applicable"
	}
	now := b.captureClock()
	since, err := time.Parse(time.RFC3339Nano, c.ReadReceiptsActivatedAt)
	if err != nil || since.After(now) {
		return "activation_pending"
	}
	target := lastSubstantive(list)
	if target == nil || target.ID != targetID || target.Direction != "incoming" || target.Kind != "text" {
		return "not_applicable"
	}
	chat := contact.destination()
	var sender types.JID
	if contact.GroupJID != "" {
		if target.Meta == nil || target.Meta.ChatJID != contact.GroupJID {
			return "recipient_unverified"
		}
		var err error
		sender, err = types.ParseJID(target.Meta.SenderJID)
		if err != nil || !contact.validSender(types.EmptyJID, sender) {
			return "recipient_unverified"
		}
	}
	if target.Meta != nil && target.Meta.ChatJID != "" {
		parsed, parseErr := types.ParseJID(target.Meta.ChatJID)
		if parseErr != nil || b.pn(ctx, parsed) != chat {
			return "recipient_unverified"
		}
		chat = parsed.ToNonAD()
	}
	ids := []types.MessageID{}
	for index := len(list) - 1; index >= 0 && len(ids) < 50; index-- {
		message := list[index]
		if message.Kind == "reaction" {
			continue
		}
		if message.Direction == "outgoing" {
			break
		}
		if message.Direction != "incoming" || message.Kind != "text" {
			continue
		}
		stamp, parseErr := time.Parse(time.RFC3339Nano, message.SourceTime)
		if parseErr != nil || stamp.Before(since) || stamp.Before(now.Add(-24*time.Hour)) || stamp.After(now.Add(2*time.Minute)) {
			continue
		}
		if contact.GroupJID != "" && (message.Meta == nil || message.Meta.SenderJID != sender.String() || message.Meta.ChatJID != contact.GroupJID) {
			continue
		}
		ids = append(ids, types.MessageID(message.ID))
	}
	if len(ids) == 0 {
		return "before_activation"
	}
	receiptCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	var privacy types.PrivacySettings
	if b.privacyFn != nil {
		privacy, err = b.privacyFn(receiptCtx)
	} else {
		settings, fetchErr := b.client.TryFetchPrivacySettings(receiptCtx, false)
		err = fetchErr
		if settings != nil {
			privacy = *settings
		}
	}
	if err != nil || (privacy.ReadReceipts != types.PrivacySettingAll && privacy.ReadReceipts != types.PrivacySettingNone) {
		return "privacy_unavailable"
	}
	fresh, configErr := loadConfig(b.configPath)
	if configErr != nil || !fresh.ReadReceiptsEnabled || !fresh.SendingEnabled || !b.ready(fresh) || fresh.Account != c.Account || fresh.ReadReceiptsActivatedAt != c.ReadReceiptsActivatedAt {
		return "disabled"
	}
	bound := false
	for _, current := range fresh.Contacts {
		if current.ID == contact.ID && current.address() == contact.address() {
			bound = true
		}
	}
	if !bound {
		return "recipient_unverified"
	}
	if b.markReadFn != nil {
		err = b.markReadFn(receiptCtx, ids, now, chat, sender)
	} else {
		// The SDK converts read to read-self when phone privacy is disabled.
		err = b.client.MarkRead(receiptCtx, ids, now, chat, sender)
	}
	if err != nil {
		return "unavailable"
	}
	if privacy.ReadReceipts == types.PrivacySettingNone {
		return "self_only"
	}
	return "sent"
}
