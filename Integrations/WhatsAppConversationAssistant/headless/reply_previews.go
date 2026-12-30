package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"strings"
	"time"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
)

const maxMediaBytes = 8 << 20
const maxPreviewBytes = 320 << 10

func visualKind(kind string) bool {
	return kind == "image" || kind == "sticker" || kind == "gif" || kind == "video"
}

func replyable(m Message) bool {
	return m.Kind == "text" || (visualKind(m.Kind) && m.Meta != nil && m.Meta.ReplyVisual && m.Meta.CaptureReason == "")
}

// Cap encrypted downloads even if the declared file length is inaccurate.
type limitedMediaTransport struct{}

func (limitedMediaTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	resp, err := http.DefaultTransport.RoundTrip(req)
	if err != nil {
		return nil, err
	}
	resp.Body = struct {
		io.Reader
		io.Closer
	}{io.LimitReader(resp.Body, maxMediaBytes+64), resp.Body}
	return resp, nil
}

type visualKey struct{ contact, id string }
type visualSource struct {
	account, address, sender, kind string
	expires                        time.Time
	thumbnail                      []byte
	path                           string
	key, encryptedHash, plainHash  []byte
	mediaType                      whatsmeow.MediaType
	seconds                        uint32
	animated                       bool
}

// Called under b.mu. Only keep the minimum needed for a later WhatsApp SDK
// download. Never retain the original protobuf, which can include quoted chats.
func (b *Bridge) rememberVisual(c Config, v Contact, m Message, content *waE2E.Message) {
	k := visualKey{v.ID, m.ID}
	delete(b.visuals, k)
	if !visualKind(m.Kind) || !replyable(m) || m.Direction != "incoming" {
		return
	}
	source := visualSource{account: c.Account, address: v.address(), sender: m.Meta.SenderJID, kind: m.Kind, expires: b.captureClock().Add(20 * time.Minute)}
	var media interface {
		whatsmeow.DownloadableMessage
		GetFileLength() uint64
	}
	var thumb []byte
	switch m.Kind {
	case "image":
		image := content.GetImageMessage()
		media, thumb = image, image.GetJPEGThumbnail()
	case "gif", "video":
		video := content.GetVideoMessage()
		media, thumb = video, video.GetJPEGThumbnail()
		source.animated, source.seconds = true, video.GetSeconds()
	case "sticker":
		sticker := content.GetStickerMessage()
		media, thumb = sticker, sticker.GetPngThumbnail()
		source.animated = sticker.GetIsAnimated()
	}
	if len(thumb) <= 128<<10 {
		source.thumbnail = bytes.Clone(thumb)
	}
	path := media.GetDirectPath()
	if media.GetFileLength() <= maxMediaBytes && strings.HasPrefix(path, "/") && len(path) <= 4096 &&
		len(media.GetMediaKey()) == 32 && len(media.GetFileSHA256()) == 32 && len(media.GetFileEncSHA256()) == 32 {
		source.path = path
		source.mediaType = whatsmeow.GetMediaType(media)
		source.key = bytes.Clone(media.GetMediaKey())
		source.encryptedHash = bytes.Clone(media.GetFileEncSHA256())
		source.plainHash = bytes.Clone(media.GetFileSHA256())
	}
	if source.path == "" && len(source.thumbnail) == 0 {
		return
	}
	if b.visuals == nil {
		b.visuals = make(map[visualKey]visualSource)
	}
	if len(b.visuals) >= 64 {
		var oldest visualKey
		for key, entry := range b.visuals {
			if oldest.id == "" || entry.expires.Before(b.visuals[oldest].expires) {
				oldest = key
			}
		}
		delete(b.visuals, oldest)
	}
	b.visuals[k] = source
}

func (b *Bridge) expireVisuals() {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := b.captureClock()
	for key, source := range b.visuals {
		if !now.Before(source.expires) {
			delete(b.visuals, key)
		}
	}
}

// Use a fixed decoder with local descriptor-only inputs. Re-encode just the visual
// stream, stripping metadata and sound. Motion is sampled left to right.
func renderPreview(ctx context.Context, raw []byte, animated bool, seconds uint32) []byte {
	if len(raw) < 12 || len(raw) > maxMediaBytes {
		return nil
	}
	var format string
	switch {
	case bytes.HasPrefix(raw, []byte{0xff, 0xd8, 0xff}):
		format = "jpeg_pipe"
	case bytes.HasPrefix(raw, []byte("\x89PNG\r\n\x1a\n")):
		format = "png_pipe"
	case string(raw[:4]) == "RIFF" && string(raw[8:12]) == "WEBP":
		format = "webp_pipe"
		if bytes.Contains(raw[:min(len(raw), 128)], []byte("ANIM")) {
			format = "webp_anim"
			animated = true
		}
	case string(raw[:4]) == "GIF8":
		format = "gif"
		animated = true
	case string(raw[4:8]) == "ftyp":
		format = "mov"
		animated = true
	default:
		return nil
	}
	filter := "scale='min(896,iw)':'min(896,ih)':force_original_aspect_ratio=decrease"
	if animated {
		interval := 0.35
		if seconds > 0 {
			interval = min(2.0, float64(seconds)/3)
		}
		filter = fmt.Sprintf("select='isnan(prev_selected_t)+gte(t-prev_selected_t,%.3f)',scale=384:384:force_original_aspect_ratio=decrease,pad=384:384:(ow-iw)/2:(oh-ih)/2,tile=3x1", interval)
	}
	bounded, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	// WhatsApp GIFs often use MP4 with a trailing index. Give the decoder
	// seekable input for this case. Unlink the empty file before writing.
	var input io.Reader = bytes.NewReader(raw)
	protocol, url := "pipe", "pipe:0"
	if format == "mov" {
		file, err := os.CreateTemp("", "reply-preview-*")
		if err != nil {
			return nil
		}
		defer file.Close()
		if os.Remove(file.Name()) != nil {
			return nil
		}
		if _, err = file.Write(raw); err != nil {
			return nil
		}
		if _, err = file.Seek(0, io.SeekStart); err != nil {
			return nil
		}
		input, protocol, url = file, "fd", "fd:"
	}
	cmd := exec.CommandContext(bounded, "/opt/homebrew/bin/ffmpeg", "-nostdin", "-v", "error",
		"-max_alloc", "67108864", "-protocol_whitelist", protocol, "-threads", "1", "-max_pixels", "20000000",
		"-f", format, "-i", url, "-map", "0:v:0", "-an", "-sn", "-dn", "-map_metadata", "-1",
		"-filter_threads", "1", "-vf", filter, "-frames:v", "1", "-threads", "1", "-q:v", "5", "-c:v", "mjpeg", "-f", "image2pipe", "pipe:1")
	cmd.Stdin = input
	jpeg, err := cmd.Output()
	if err != nil || len(jpeg) > maxPreviewBytes || !bytes.HasPrefix(jpeg, []byte{0xff, 0xd8, 0xff}) {
		return nil
	}
	return jpeg
}

func (b *Bridge) renderSource(ctx context.Context, source visualSource) []byte {
	if source.path != "" && b.client != nil {
		download, cancel := context.WithTimeout(ctx, 5*time.Second)
		raw, err := b.client.DownloadMediaWithPath(download, source.path, source.encryptedHash, source.plainHash, source.key, source.mediaType, "", false)
		cancel()
		if err == nil {
			if image := renderPreview(ctx, raw, source.animated, source.seconds); len(image) > 0 {
				return image
			}
		}
	}
	return renderPreview(ctx, source.thumbnail, false, 0)
}

type previewRequest struct {
	Contact string   `json:"contact_id"`
	Target  string   `json:"reply_to"`
	Token   string   `json:"context_token"`
	IDs     []string `json:"ids"`
}

// Only the verified, current unanswered turn can supply previews. The caller
// chooses IDs from that turn, never a file path, URL, or arbitrary chat.
func (b *Bridge) previewSources(in previewRequest) (map[string]visualSource, bool) {
	c, v, err := b.contact(in.Contact)
	if err != nil || !b.ready(c) || !c.SendingEnabled {
		return nil, false
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.verified[v.ID] != c.Account+"|"+v.address() {
		return nil, false
	}
	list, token, err := b.messages(v.ID)
	latest := lastSubstantive(list)
	if err != nil || token != in.Token || latest == nil || latest.ID != in.Target || latest.Direction != "incoming" || !replyable(*latest) || ownerAcknowledged(list, in.Target) {
		return nil, false
	}
	eligible := map[string]Message{}
	for i := len(list) - 1; i >= 0; i-- {
		m := list[i]
		if m.Kind == "reaction" {
			continue
		}
		if m.Direction != "incoming" {
			break
		}
		if visualKind(m.Kind) && replyable(m) {
			eligible[m.ID] = m
		}
	}
	sources := map[string]visualSource{}
	for _, id := range in.IDs {
		m, ok := eligible[id]
		if !ok {
			return nil, false
		}
		if ownerAcknowledged(list, id) {
			continue
		}
		entry, exists := b.visuals[visualKey{v.ID, id}]
		if exists && entry.account == c.Account && entry.address == v.address() && entry.kind == m.Kind &&
			entry.sender == m.Meta.SenderJID && b.captureClock().Before(entry.expires) {
			sources[id] = entry
		}
	}
	return sources, true
}

func (b *Bridge) replyPreviews(w http.ResponseWriter, r *http.Request) {
	var in previewRequest
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&in) != nil || len(in.IDs) < 1 || len(in.IDs) > 4 {
		failure(w, 400, "invalid_request")
		return
	}
	if !b.previewBusy.CompareAndSwap(false, true) {
		failure(w, 503, "preview_busy")
		return
	}
	defer b.previewBusy.Store(false)
	sources, valid := b.previewSources(in)
	if !valid {
		failure(w, 409, "context_changed")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	previews := map[string][]byte{}
	for _, id := range in.IDs {
		if source, ok := sources[id]; ok && ctx.Err() == nil {
			if jpeg := b.renderSource(ctx, source); len(jpeg) > 0 {
				previews[id] = jpeg
			}
		}
	}
	if _, valid = b.previewSources(in); !valid {
		failure(w, 409, "context_changed")
		return
	}
	reply(w, 200, map[string]any{"contact_id": in.Contact, "reply_to": in.Target, "context_token": in.Token, "previews": previews})
}
