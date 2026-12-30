package main

import (
	"context"
	"time"
	"unicode/utf8"

	"go.mau.fi/whatsmeow/types"
)

// Show chat-scoped composing only for an authorized text send. The caller
// rechecks the send permit after this window, including on cancellation.
func (b *Bridge) showTyping(ctx context.Context, chat types.JID, body string, expiresAt int64) {
	duration := min(2*time.Second, time.Second+time.Duration(utf8.RuneCountInString(body))*15*time.Millisecond)
	if b.chatPresence == nil || ctx.Err() != nil || time.Until(time.UnixMilli(expiresAt)) < duration+2*time.Second {
		return
	}
	startCtx, cancel := context.WithTimeout(ctx, 500*time.Millisecond)
	if chat.Server == types.DefaultUserServer && b.client != nil {
		// Use the same linked identity as text delivery when the mapping is cached.
		if lid, err := b.client.Store.LIDs.GetLIDForPN(startCtx, chat); err == nil && !lid.IsEmpty() {
			chat = lid
		}
	}
	err := b.chatPresence(startCtx, chat, types.ChatPresenceComposing, types.ChatPresenceMediaText)
	cancel()
	if err != nil {
		return
	}
	timer := time.NewTimer(duration)
	defer timer.Stop()
	select {
	case <-timer.C:
	case <-ctx.Done():
	}
	stopCtx, stop := context.WithTimeout(context.WithoutCancel(ctx), 500*time.Millisecond)
	defer stop()
	_ = b.chatPresence(stopCtx, chat, types.ChatPresencePaused, types.ChatPresenceMediaText)
}
