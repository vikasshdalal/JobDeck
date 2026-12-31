package main

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

// A loopback request alone cannot initiate a new conversation. Jobdeck creates
// this one-use, owner-only proof after the native review. No text is stored.
func (b *Bridge) consumeOwnerReview(contact, nonce, token, bodyHash string, expiry int64) bool {
	if !noncePattern.MatchString(nonce) {
		return false
	}
	path := filepath.Join(filepath.Dir(b.configPath), "review-"+nonce)
	if privatePath(path, false) != nil {
		return false
	}
	info, err := os.Stat(path)
	if err != nil || info.Size() != 64 {
		return false
	}
	value, err := os.ReadFile(path)
	// The bridge token binds account, address, contact label and full message window.
	expected := digest(strings.Join([]string{"owner_message", contact, nonce, token, bodyHash, strconv.FormatInt(expiry, 10)}, "\n"))
	return err == nil && string(value) == expected && os.Remove(path) == nil
}
