// Package naming renders output paths from user patterns such as
// "{album_artist}/{album}" and "{disc_prefix}{track:02} {title}".
package naming

import (
	"fmt"
	"path/filepath"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Defaults used when the caller passes no pattern.
const (
	DefaultAlbumDir       = "{album_artist}/{album}"
	DefaultAlbumFile      = "{disc_prefix}{track:02} {title}"
	DefaultPlaylistDir    = "{playlist}"
	DefaultPlaylistFile   = "{index:02} {artist} - {title}"
	DefaultMusicVideoDir  = "{artist}/Music Videos"
	DefaultMusicVideoFile = "{title}"
)

// maxSegmentBytes keeps each path component under APFS/HFS+'s 255-byte limit,
// leaving room for an extension and the SDK's temporary suffix.
const maxSegmentBytes = 200

// Vars are the values a pattern can reference.
type Vars struct {
	Artist      string
	AlbumArtist string
	Album       string
	Title       string
	Playlist    string
	Year        string
	Genre       string
	Track       int
	TrackTotal  int
	Disc        int
	DiscTotal   int
	Index       int // 1-based position in the job (playlist order)
}

func (v Vars) lookup(name string) (any, bool) {
	switch name {
	case "artist":
		return v.Artist, true
	case "album_artist":
		if v.AlbumArtist != "" {
			return v.AlbumArtist, true
		}
		return v.Artist, true
	case "album":
		return v.Album, true
	case "title":
		return v.Title, true
	case "playlist":
		return v.Playlist, true
	case "year":
		return v.Year, true
	case "genre":
		return v.Genre, true
	case "track":
		return v.Track, true
	case "track_total":
		return v.TrackTotal, true
	case "disc":
		return v.Disc, true
	case "disc_total":
		return v.DiscTotal, true
	case "index":
		return v.Index, true
	case "disc_prefix":
		if v.DiscTotal > 1 && v.Disc > 0 {
			return strconv.Itoa(v.Disc) + "-", true
		}
		return "", true
	}
	return nil, false
}

// Validate reports unknown variables or unbalanced braces in pattern.
func Validate(pattern string) error {
	_, err := render(pattern, Vars{}, false)
	return err
}

// Dir renders a directory pattern ("/" separates components) relative to root.
func Dir(root, pattern string, v Vars) (string, error) {
	out, err := render(pattern, v, true)
	if err != nil {
		return "", err
	}
	parts := []string{root}
	for _, seg := range strings.Split(out, "/") {
		if seg = Sanitize(seg); seg != "" {
			parts = append(parts, seg)
		}
	}
	return filepath.Join(parts...), nil
}

// File renders a file-name pattern and appends ext (".m4a").
func File(pattern string, v Vars, ext string) (string, error) {
	out, err := render(pattern, v, true)
	if err != nil {
		return "", err
	}
	name := Sanitize(strings.ReplaceAll(out, "/", "-"))
	if name == "" {
		name = "Untitled"
	}
	return name + ext, nil
}

// render expands {name} and {name:0N}. With sanitizeValues set, values are
// cleaned so they cannot introduce path separators.
func render(pattern string, v Vars, sanitizeValues bool) (string, error) {
	var b strings.Builder
	for i := 0; i < len(pattern); {
		c := pattern[i]
		if c == '}' {
			return "", fmt.Errorf("pattern %q: unmatched '}'", pattern)
		}
		if c != '{' {
			b.WriteByte(c)
			i++
			continue
		}
		end := strings.IndexByte(pattern[i:], '}')
		if end < 0 {
			return "", fmt.Errorf("pattern %q: unmatched '{'", pattern)
		}
		spec := pattern[i+1 : i+end]
		i += end + 1
		name, width := spec, 0
		if j := strings.IndexByte(spec, ':'); j >= 0 {
			name = spec[:j]
			w, err := strconv.Atoi(strings.TrimLeft(spec[j+1:], "0"))
			if err != nil || w < 0 || w > 9 || !strings.HasPrefix(spec[j+1:], "0") {
				return "", fmt.Errorf("pattern %q: bad width in {%s}, use e.g. {track:02}", pattern, spec)
			}
			width = w
		}
		val, ok := v.lookup(name)
		if !ok {
			return "", fmt.Errorf("pattern %q: unknown variable {%s}", pattern, name)
		}
		switch x := val.(type) {
		case int:
			if x == 0 {
				continue
			}
			b.WriteString(fmt.Sprintf("%0*d", width, x))
		case string:
			if sanitizeValues {
				x = strings.ReplaceAll(x, "/", "-")
			}
			b.WriteString(x)
		}
	}
	return b.String(), nil
}

// Sanitize makes s safe as one macOS path component.
func Sanitize(s string) string {
	s = strings.Map(func(r rune) rune {
		switch {
		case r == '/' || r == ':':
			return '-'
		case r < 0x20 || r == 0x7f:
			return -1
		}
		return r
	}, s)
	s = strings.Join(strings.Fields(s), " ")
	s = strings.TrimLeft(s, ". ")
	s = strings.TrimRight(s, ". ")
	if len(s) > maxSegmentBytes {
		cut := maxSegmentBytes
		for cut > 0 && !utf8.RuneStart(s[cut]) {
			cut--
		}
		s = strings.TrimRight(s[:cut], ". ")
	}
	return s
}
