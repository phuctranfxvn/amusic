// Package quality maps amusic's user-facing quality names to SDK requests.
package quality

import (
	"fmt"
	"strings"

	"github.com/SyngUp/amcore-hiro-go/playback"
)

// Names accepted by --quality, in the order the UI shows them.
var Names = []string{"alac", "hires", "atmos", "ec3", "aac", "auto"}

// Choice is the SDK request for one user-facing quality.
type Choice struct {
	Name   string
	SDK    string // playback.Request.Quality
	Policy playback.QualityPolicy
	Label  string // short UI label
}

// Parse maps name to an SDK choice. strict makes a missing tier an error
// instead of falling back to the best available alternative.
func Parse(name string, strict bool) (Choice, error) {
	name = strings.ToLower(strings.TrimSpace(name))
	c := Choice{Name: name}
	switch name {
	case "aac":
		c.SDK, c.Label = "high", "AAC 256"
	case "alac", "lossless":
		// Lossless up to 24-bit/48 kHz; Hi-Res lifts the sample-rate cap.
		c.Name, c.SDK, c.Label = "alac", "lossless", "ALAC"
		c.Policy.MaxSampleRate = 48000
	case "hires":
		c.SDK, c.Label = "hires", "Hi-Res"
	case "atmos":
		// Native Dolby Atmos (E-AC-3 JOC). "atmos-headphones" would be a
		// two-channel rendering, which is not what users mean by Atmos files.
		c.SDK, c.Label = "ec3", "Atmos"
	case "ec3":
		c.SDK, c.Label = "ec3", "E-AC-3"
	case "auto":
		// Ask for the top tier and let the resolver fall back.
		c.SDK, c.Label = "hires", "Auto"
		strict = false
	default:
		return Choice{}, fmt.Errorf("unknown quality %q (want one of %s)", name, strings.Join(Names, ", "))
	}
	if strict {
		c.Policy.Mode = playback.Strict
	}
	return c, nil
}

// Available lists the user-facing qualities a catalog song advertises, from
// its audio traits ("lossless", "hi-res-lossless", "atmos", ...).
func Available(audioTraits []string, hiRes bool) []string {
	out := []string{"aac"}
	has := map[string]bool{}
	for _, t := range audioTraits {
		has[strings.ToLower(t)] = true
	}
	if has["lossless"] || has["hi-res-lossless"] || hiRes {
		out = append(out, "alac")
	}
	if has["hi-res-lossless"] || hiRes {
		out = append(out, "hires")
	}
	if has["atmos"] || has["spatial"] {
		out = append(out, "atmos")
	}
	return out
}
