// Package meta builds iTunes MP4 tags, artwork and lyrics sidecars for a
// downloaded track from Apple Music catalog metadata.
package meta

import (
	"bytes"
	"strconv"
	"strings"

	"github.com/SyngUp/amcore-hiro-go/ampapi"
	"github.com/SyngUp/amcore-hiro-go/lyrics"
	"github.com/SyngUp/amcore-hiro-go/mp4"
)

// Tags converts catalog metadata (ideally enriched with its album via
// ampapi.EnrichWithAlbum) to MP4 tags. Pictures and lyrics are added by the
// caller once fetched.
func Tags(s ampapi.Song) mp4.TrackTags {
	t := mp4.TrackTags{
		Title:       s.Name,
		Artist:      s.ArtistName,
		Album:       s.AlbumName,
		AlbumArtist: firstNonEmpty(s.AlbumArtist, s.ArtistName),
		Composer:    s.ComposerName,
		Genre:       firstNonEmpty(s.PrimaryGenre, firstGenre(s.GenreNames)),
		TrackNumber: s.TrackNumber,
		TrackTotal:  firstPositive(s.DiscTrackCount, s.TrackCount),
		DiscNumber:  s.DiscNumber,
		DiscTotal:   s.DiscCount,
		Date:        s.ReleaseDate,
		Copyright:   s.Copyright,
		Publisher:   s.RecordLabel,
		Compilation: s.IsCompilation,
		MediaType:   mp4.MediaTypeMusic,
		CatalogID:   parseID(s.ID),
		AlbumID:     parseID(s.AlbumID),
		ArtistID:    parseID(s.ArtistID),
		Custom:      map[string]string{},
	}
	if s.IsMusicVideo() {
		t.MediaType = mp4.MediaTypeMusicVideo
	}
	switch strings.ToLower(s.ContentRating) {
	case "explicit":
		t.Advisory = mp4.AdvisoryExplicit
	case "clean":
		t.Advisory = mp4.AdvisoryClean
	}
	if s.ISRC != "" {
		t.Custom["ISRC"] = s.ISRC
	}
	if s.UPC != "" {
		t.Custom["UPC"] = s.UPC
	}
	if s.RecordLabel != "" {
		t.Custom["LABEL"] = s.RecordLabel
	}
	if len(s.Artists) > 1 {
		t.MultiCustom = map[string][]string{"ARTISTS": s.Artists}
	}
	return t
}

// Picture wraps downloaded cover bytes, detecting JPEG or PNG.
func Picture(data []byte) mp4.TrackPicture {
	f := mp4.ImageAuto
	switch {
	case bytes.HasPrefix(data, []byte{0xFF, 0xD8, 0xFF}):
		f = mp4.ImageJPEG
	case bytes.HasPrefix(data, []byte("\x89PNG")):
		f = mp4.ImagePNG
	}
	return mp4.TrackPicture{Format: f, Data: data}
}

// Lyrics is a lyrics document rendered for the two places amusic stores it.
type Lyrics struct {
	Plain string // embedded in the ©lyr atom
	LRC   string // written as a .lrc sidecar; empty when lyrics are untimed
}

// RenderLyrics converts Apple Music TTML (or plain text) lyrics.
func RenderLyrics(raw string) (Lyrics, error) {
	doc, err := lyrics.ParseTTML(raw)
	if err != nil {
		return Lyrics{}, err
	}
	if doc.PlainText {
		return Lyrics{Plain: doc.RawPlainText}, nil
	}
	lines := make([]string, 0, len(doc.Lines))
	timed := false
	for _, l := range doc.Lines {
		text := firstNonEmpty(l.FullText, l.Text)
		lines = append(lines, text)
		if l.HasBegin {
			timed = true
		}
	}
	out := Lyrics{Plain: strings.TrimSpace(strings.Join(lines, "\n"))}
	if timed {
		out.LRC, err = lyrics.FormatLRC(doc, lyrics.LRCOptions{})
		if err != nil {
			return out, err
		}
	}
	return out, nil
}

func parseID(id string) int64 {
	n, err := strconv.ParseInt(id, 10, 64)
	if err != nil {
		return 0
	}
	return n
}

func firstNonEmpty(v ...string) string {
	for _, s := range v {
		if s = strings.TrimSpace(s); s != "" {
			return s
		}
	}
	return ""
}

func firstPositive(v ...int) int {
	for _, n := range v {
		if n > 0 {
			return n
		}
	}
	return 0
}

func firstGenre(g []string) string {
	for _, s := range g {
		if s != "" && s != "Music" {
			return s
		}
	}
	if len(g) > 0 {
		return g[0]
	}
	return ""
}
