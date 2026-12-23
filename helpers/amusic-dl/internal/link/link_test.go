package link

import (
	"errors"
	"testing"
)

func TestParse(t *testing.T) {
	cases := []struct {
		in      string
		kind    Kind
		id      string
		albumID string
		sf      string
	}{
		{"https://music.apple.com/us/album/1989-taylors-version/1708308989", Album, "1708308989", "", "us"},
		{"https://music.apple.com/vn/album/x/1708308989?i=1708309006", Song, "1708309006", "1708308989", "vn"},
		{"https://music.apple.com/jp/song/x/1708309006", Song, "1708309006", "", "jp"},
		{"https://music.apple.com/us/playlist/todays-hits/pl.f4d106fed2bd41149aaacabb233eb5eb", Playlist, "pl.f4d106fed2bd41149aaacabb233eb5eb", "", "us"},
		{"https://music.apple.com/us/music-video/x/1446011711", MusicVideo, "1446011711", "", "us"},
		{"  1708309006 ", Song, "1708309006", "", "vn"},
	}
	for _, c := range cases {
		got, err := Parse(c.in, "vn")
		if err != nil {
			t.Fatalf("Parse(%q): %v", c.in, err)
		}
		if got.Kind != c.kind || got.ID != c.id || got.AlbumID != c.albumID || got.Storefront != c.sf {
			t.Errorf("Parse(%q) = %+v", c.in, got)
		}
	}
}

func TestParseRejects(t *testing.T) {
	for _, in := range []string{
		"https://music.apple.com/us/station/x/ra.978194965",
		"https://music.apple.com/us/artist/x/159260351",
	} {
		if _, err := Parse(in, "us"); !errors.Is(err, ErrUnsupported) {
			t.Errorf("Parse(%q) err = %v, want ErrUnsupported", in, err)
		}
	}
	for _, in := range []string{"", "https://example.com/x", "hello"} {
		if _, err := Parse(in, "us"); err == nil {
			t.Errorf("Parse(%q) succeeded, want error", in)
		}
	}
}
