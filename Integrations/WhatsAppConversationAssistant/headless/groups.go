package main

import (
	"context"
	"net/http"
	"regexp"
	"sort"
	"strings"
	"time"
	"unicode"

	"go.mau.fi/whatsmeow/types"
)

var groupPattern = regexp.MustCompile("^[0-9]{1,20}(-[0-9]{1,20})?@g[.]us$")

func (v Contact) validAddress() bool {
	if v.GroupJID != "" {
		return v.Phone == "" && groupPattern.MatchString(v.GroupJID)
	}
	return phonePattern.MatchString(v.Phone)
}
func (v Contact) address() string {
	if v.GroupJID != "" {
		return v.GroupJID
	}
	return v.Phone
}
func (v Contact) destination() types.JID {
	if v.GroupJID != "" {
		return types.NewJID(strings.TrimSuffix(v.GroupJID, "@g.us"), types.GroupServer)
	}
	return types.NewJID(strings.TrimPrefix(v.Phone, "+"), types.DefaultUserServer)
}
func (v Contact) validSender(pn, sender types.JID) bool {
	if v.GroupJID == "" {
		return pn == v.destination()
	}
	return sender.User != "" && (sender.Server == types.DefaultUserServer || sender.Server == types.HiddenUserServer)
}

// Membership and posting rights are checked for the linked account. Group names
// are display labels only; every binding and reply uses the exact group JID.
func (b *Bridge) canPost(c Config, g *types.GroupInfo) bool {
	if g == nil || !groupPattern.MatchString(g.JID.String()) || g.IsParent || g.Suspended {
		return false
	}
	own := types.NewJID(strings.TrimPrefix(c.Account, "+"), types.DefaultUserServer)
	var lid types.JID
	if b.client != nil {
		lid = b.client.Store.GetLID().ToNonAD()
	}
	for _, p := range g.Participants {
		if p.PhoneNumber.ToNonAD() == own || p.JID.ToNonAD() == own || (!lid.IsEmpty() && (p.LID.ToNonAD() == lid || p.JID.ToNonAD() == lid)) {
			return !g.IsAnnounce || p.IsAdmin || p.IsSuperAdmin
		}
	}
	return false
}

func (b *Bridge) groups(w http.ResponseWriter, r *http.Request) {
	c, err := loadConfig(b.configPath)
	if err != nil || !b.ready(c) {
		failure(w, 409, "linked_account_unavailable")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	joined, err := b.joinedGroups(ctx)
	if err != nil || !b.ready(c) {
		failure(w, 503, "group_directory_unavailable")
		return
	}
	groups := []map[string]string{}
	for _, g := range joined {
		if !b.canPost(c, g) {
			continue
		}
		label := strings.TrimSpace(strings.Map(func(r rune) rune {
			if unicode.IsControl(r) {
				return ' '
			}
			return r
		}, g.Name))
		if label == "" {
			label = "WhatsApp group"
		}
		groups = append(groups, map[string]string{"address": g.JID.String(), "label": label})
	}
	sort.Slice(groups, func(i, j int) bool {
		if groups[i]["label"] == groups[j]["label"] {
			return groups[i]["address"] < groups[j]["address"]
		}
		return groups[i]["label"] < groups[j]["label"]
	})
	reply(w, 200, map[string]interface{}{"account": c.Account, "groups": groups})
}
func (b *Bridge) verifyRecipient(ctx context.Context, c Config, v Contact) bool {
	if v.GroupJID != "" {
		group, err := b.groupInfo(ctx, v.destination())
		return err == nil && b.canPost(c, group) && group.JID == v.destination() && b.ready(c)
	}
	found, err := b.client.IsOnWhatsApp(ctx, []string{v.Phone})
	matched := false
	for _, entry := range found {
		pn := entry.PhoneNumber
		if pn.IsEmpty() {
			pn = b.pn(ctx, entry.JID)
		}
		if entry.IsIn && "+"+pn.User == v.Phone {
			matched = true
		}
	}
	return err == nil && matched
}
