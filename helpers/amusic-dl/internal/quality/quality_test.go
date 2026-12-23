package quality

import (
	"slices"
	"testing"

	"github.com/SyngUp/amcore-hiro-go/playback"
)

func TestParse(t *testing.T) {
	cases := map[string]string{"aac": "high", "alac": "lossless", "lossless": "lossless", "hires": "hires", "atmos": "ec3", "ec3": "ec3", "auto": "hires", " AAC ": "high"}
	for in, want := range cases {
		c, err := Parse(in, false)
		if err != nil || c.SDK != want {
			t.Errorf("Parse(%q) = %+v, %v; want SDK %q", in, c, err, want)
		}
	}
	if _, err := Parse("mp3", false); err == nil {
		t.Error("Parse(mp3) succeeded")
	}
	if c, _ := Parse("hires", true); c.Policy.Mode != playback.Strict {
		t.Error("strict not applied")
	}
	if c, _ := Parse("auto", true); c.Policy.Mode == playback.Strict {
		t.Error("auto must never be strict")
	}
	if c, _ := Parse("alac", false); c.Policy.MaxSampleRate != 48000 {
		t.Error("alac must cap the sample rate at 48 kHz")
	}
}

func TestAvailable(t *testing.T) {
	got := Available([]string{"lossless", "lossy-stereo", "hi-res-lossless", "atmos"}, false)
	if !slices.Equal(got, []string{"aac", "alac", "hires", "atmos"}) {
		t.Fatalf("got %v", got)
	}
	if got := Available(nil, false); !slices.Equal(got, []string{"aac"}) {
		t.Fatalf("got %v", got)
	}
}
