// Package events writes the machine-readable event stream that amusic.app reads
// from amusic-dl's stdout: one JSON object per line, each with a "type" field.
package events

import (
	"encoding/json"
	"io"
	"sync"
	"time"
)

// Emitter serializes events from concurrent workers onto one writer.
type Emitter struct {
	mu  sync.Mutex
	enc *json.Encoder
}

// New returns an Emitter writing JSON lines to w.
func New(w io.Writer) *Emitter {
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(false)
	return &Emitter{enc: enc}
}

// Emit writes one event. Encoding errors are ignored: a closed stdout means the
// parent has gone away and the process is about to be cancelled anyway.
func (e *Emitter) Emit(ev any) {
	if e == nil {
		return
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	_ = e.enc.Encode(ev)
}

// Track describes one track as seen by the app before and during a download.
type Track struct {
	ID         string   `json:"id"`
	Index      int      `json:"index"`
	Title      string   `json:"title"`
	Artist     string   `json:"artist"`
	Album      string   `json:"album,omitempty"`
	AlbumID    string   `json:"album_id,omitempty"`
	DurationMS int      `json:"duration_ms,omitempty"`
	Disc       int      `json:"disc,omitempty"`
	Number     int      `json:"number,omitempty"`
	Video      bool     `json:"video,omitempty"`
	Qualities  []string `json:"qualities,omitempty"`
	PreviewURL string   `json:"preview_url,omitempty"` // Apple's 30–90 s public preview
}

// Resolved is the result of `amusic-dl resolve`.
type Resolved struct {
	Type       string  `json:"type"` // "resolved"
	Kind       string  `json:"kind"` // song | album | playlist | music-video
	ID         string  `json:"id"`
	Storefront string  `json:"storefront"`
	Title      string  `json:"title"`
	Artist     string  `json:"artist,omitempty"`
	ArtworkURL string  `json:"artwork_url,omitempty"`
	Tracks     []Track `json:"tracks"`
}

type JobStart struct {
	Type        string `json:"type"` // "job_start"
	Kind        string `json:"kind"`
	Title       string `json:"title"`
	TotalTracks int    `json:"total_tracks"`
	OutDir      string `json:"out_dir"`
}

type TrackStart struct {
	Type    string `json:"type"` // "track_start"
	TrackID string `json:"track_id"`
	Index   int    `json:"index"`
	Title   string `json:"title"`
}

type Progress struct {
	Type    string `json:"type"` // "progress"
	TrackID string `json:"track_id"`
	Bytes   int64  `json:"bytes"`
	Total   int64  `json:"total"`
}

type TrackDone struct {
	Type       string `json:"type"` // "track_done"
	TrackID    string `json:"track_id"`
	Path       string `json:"path"`
	Size       int64  `json:"size"`
	Quality    string `json:"quality,omitempty"`
	Codec      string `json:"codec,omitempty"`
	SampleRate int    `json:"sample_rate,omitempty"`
	BitDepth   int    `json:"bit_depth,omitempty"`
	Fallback   string `json:"fallback,omitempty"`
}

type TrackSkip struct {
	Type    string `json:"type"` // "track_skip"
	TrackID string `json:"track_id"`
	Path    string `json:"path,omitempty"`
	Reason  string `json:"reason"`
}

type TrackError struct {
	Type      string `json:"type"` // "track_error"
	TrackID   string `json:"track_id"`
	Code      string `json:"code"`
	Message   string `json:"message"`
	Retryable bool   `json:"retryable,omitempty"`
}

type JobDone struct {
	Type    string `json:"type"` // "job_done"
	Saved   int    `json:"saved"`
	Skipped int    `json:"skipped"`
	Failed  int    `json:"failed"`
	Bytes   int64  `json:"bytes"`
	OutDir  string `json:"out_dir"`
	M3U8    string `json:"m3u8,omitempty"`
}

// Warning is a non-fatal problem (artwork or lyrics unavailable, ...).
type Warning struct {
	Type    string `json:"type"` // "warning"
	TrackID string `json:"track_id,omitempty"`
	Message string `json:"message"`
}

// Error is a fatal problem for the whole command, emitted just before exit.
type Error struct {
	Type    string `json:"type"` // "error"
	Code    string `json:"code"`
	Message string `json:"message"`
}

// Throttle limits how often progress events are emitted for one track.
type Throttle struct {
	mu    sync.Mutex
	last  time.Time
	every time.Duration
}

// NewThrottle returns a Throttle that allows one event per interval.
func NewThrottle(every time.Duration) *Throttle { return &Throttle{every: every} }

// Allow reports whether an event should be emitted now. Final events
// (done == true) are always allowed.
func (t *Throttle) Allow(done bool) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	now := time.Now()
	if done || now.Sub(t.last) >= t.every {
		t.last = now
		return true
	}
	return false
}
