// Package link turns user input (Apple Music URLs or bare IDs) into typed
// download targets.
package link

import (
	"errors"
	"fmt"
	"strings"

	"github.com/SyngUp/amcore-hiro-go/ampapi"
)

// Kind is the resource a link points to.
type Kind string

const (
	Song       Kind = "song"
	Album      Kind = "album"
	Playlist   Kind = "playlist"
	MusicVideo Kind = "music-video"
)

// ErrUnsupported marks links that are valid Apple Music URLs but cannot be
// downloaded (stations, artists).
var ErrUnsupported = errors.New("unsupported link")

// Target is one parsed download target.
type Target struct {
	Raw        string
	Kind       Kind
	ID         string
	Storefront string
	// TrackID is set for album links carrying ?i=<songID>; Kind is then Song
	// and ID the song, while AlbumID keeps the album for metadata.
	AlbumID string
}

// Parse parses one link. A bare numeric ID is treated as a song in
// defaultStorefront.
func Parse(raw, defaultStorefront string) (Target, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return Target{}, errors.New("empty link")
	}
	if isDigits(raw) {
		return Target{Raw: raw, Kind: Song, ID: raw, Storefront: defaultStorefront}, nil
	}
	// "album" mode keeps the album ID of album/...?i=<song> links; the song is
	// split out below so its album metadata can be reused for tagging.
	p, err := ampapi.ParseURL(raw, "album")
	if err != nil {
		return Target{}, fmt.Errorf("not an Apple Music link: %w", err)
	}
	t := Target{Raw: raw, ID: p.ID, Storefront: p.Storefront}
	if t.Storefront == "" {
		t.Storefront = defaultStorefront
	}
	switch p.Type {
	case ampapi.TypeSong:
		t.Kind = Song
	case ampapi.TypeAlbum:
		t.Kind = Album
		if p.TrackID != "" {
			t.Kind, t.ID, t.AlbumID = Song, p.TrackID, p.ID
		}
	case ampapi.TypePlaylist:
		t.Kind = Playlist
	case ampapi.TypeVideo:
		t.Kind = MusicVideo
	case ampapi.TypeStation:
		return Target{}, fmt.Errorf("%w: radio stations are live streams and cannot be saved", ErrUnsupported)
	case ampapi.TypeArtist:
		return Target{}, fmt.Errorf("%w: artist pages are not downloadable; use an album or playlist link", ErrUnsupported)
	default:
		return Target{}, fmt.Errorf("%w: %q", ErrUnsupported, p.Type)
	}
	if t.ID == "" {
		return Target{}, errors.New("link has no resource ID")
	}
	return t, nil
}

func isDigits(s string) bool {
	for _, r := range s {
		if r < '0' || r > '9' {
			return false
		}
	}
	return s != ""
}
