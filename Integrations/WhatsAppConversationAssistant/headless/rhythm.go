package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// Each routine needs a fresh worker permit bound to this exact capture and body.
// It cannot be used for owner-reviewed drafts or ordinary replies.
func (b *Bridge) consumeRoutine(cid, nonce, token, key, hash, window string, expiry int64, raw json.RawMessage) bool {
	var epoch string
	if !noncePattern.MatchString(nonce) || json.Unmarshal(raw, &epoch) != nil || len(epoch) != 64 {
		return false
	}
	path := filepath.Join(filepath.Dir(b.configPath), "routine-"+nonce)
	if privatePath(path, false) != nil {
		return false
	}
	info, err := os.Stat(path)
	if err != nil || info.Size() != 64 {
		return false
	}
	data, err := os.ReadFile(path)
	expected := digest(strings.Join([]string{"routine", cid, nonce, token, key, hash, strconv.FormatInt(expiry, 10), epoch, window}, "\n"))
	return err == nil && string(data) == expected && os.Remove(path) == nil
}

func routineDue(list []Message, key, window, incoming, last string, now time.Time) bool {
	parts := strings.Split(window, "|")
	if len(parts) != 3 || len(list) < 2 || list[len(list)-1].ID != last {
		return false
	}
	zone, e := time.LoadLocation(parts[2])
	wake, ew := time.Parse("15:04", parts[0])
	sleep, es := time.Parse("15:04", parts[1])
	if e != nil || ew != nil || es != nil || parts[2] == "" {
		return false
	}
	local := now.In(zone)
	mins := func(t time.Time) int { return t.Hour()*60 + t.Minute() }
	span := (mins(sleep) - mins(wake) + 1440) % 1440
	elapsed := (mins(local) - mins(wake) + 1440) % 1440
	if span < 60 || elapsed >= span {
		return false
	}
	latest := lastSubstantive(list)
	if latest == nil || (latest.Direction != "outgoing" && latest.Direction != "incoming") || latest.Kind != "text" {
		return false
	}
	var activity, received time.Time
	for i := len(list) - 1; i >= 0; i-- {
		m := list[i]
		at, err := time.Parse(time.RFC3339Nano, m.SourceTime)
		if err != nil || at.After(now) {
			return false
		}
		if at.After(activity) {
			activity = at
		}
		if m.Direction == "incoming" && m.Kind != "reaction" && received.IsZero() {
			if m.ID != incoming || m.Kind != "text" {
				return false
			}
			received = at
		}
	}
	if received.IsZero() || now.Sub(received) > 48*time.Hour || now.Sub(activity) < 5*time.Minute {
		return false
	}
	switch key {
	case "routine:morning:" + local.Format(time.DateOnly):
		return elapsed < 20
	case "routine:night:" + local.AddDate(0, 0, (mins(local)+span-elapsed)/1440).Format(time.DateOnly):
		return span-elapsed <= 15
	case "routine:idle:" + digest(incoming):
		// An idle follow-up still requires an answered exchange. Scheduled
		// greetings have a separate permit and never target an incoming ID.
		return latest.Direction == "outgoing" && span-elapsed > 45 && now.Sub(activity) >= 6*time.Hour
	}
	return false
}
