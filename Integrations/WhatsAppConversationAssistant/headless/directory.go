package main

import (
	"context"
	"net/http"
	"strings"
	"time"
	"unicode"

	"go.mau.fi/whatsmeow/appstate"
	"go.mau.fi/whatsmeow/types"
)

// A sync only reads this linked device. Never infer a number from a LID.
func (b *Bridge) directory(ctx context.Context, account string, rows map[types.JID]types.ContactInfo) map[string]string {
	people := map[string]string{}
	rank := map[string]int{}
	for jid, info := range rows {
		pn := b.pn(ctx, jid)
		number := "+" + pn.User
		if pn.Server != types.DefaultUserServer || !phonePattern.MatchString(number) || number == account {
			continue
		}
		for i, raw := range []string{info.FullName, info.FirstName, info.BusinessName, info.PushName, number} {
			label := strings.TrimSpace(strings.Map(func(r rune) rune {
				if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) {
					return ' '
				}
				return r
			}, raw))
			if label == "" {
				continue
			}
			if len([]rune(label)) > 80 {
				label = string([]rune(label)[:80])
			}
			if prev, ok := rank[number]; !ok || i < prev || i == prev && label < people[number] {
				rank[number] = i
				people[number] = label
			}
			break
		}
	}
	return people
}

func (b *Bridge) syncContacts(w http.ResponseWriter, r *http.Request) {
	c, err := loadConfig(b.configPath)
	if err != nil || !b.ready(c) || b.client == nil {
		failure(w, 409, "linked_contacts_unavailable")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	// Incremental fetch keeps the existing phone book intact on a connection error.
	fresh := b.client.FetchAppState(ctx, appstate.WAPatchCriticalUnblockLow, false, false) == nil
	rows, err := b.client.Store.Contacts.GetAllContacts(ctx)
	if err != nil {
		failure(w, 503, "linked_contacts_unavailable")
		return
	}
	people := b.directory(ctx, c.Account, rows)
	if !b.ready(c) || ctx.Err() != nil {
		failure(w, 409, "linked_contacts_unavailable")
		return
	}
	reply(w, 200, map[string]any{"account": c.Account, "contacts": people, "fresh": fresh})
}
