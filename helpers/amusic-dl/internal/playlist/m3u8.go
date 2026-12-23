// Package playlist writes extended M3U8 playlists with relative paths.
package playlist

import (
	"bytes"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// Entry is one playlist line.
type Entry struct {
	Path       string // absolute path of the audio file
	DurationMS int
	Artist     string
	Title      string
}

// Write saves entries as UTF-8 extended M3U to path. Entry paths are written
// relative to the playlist's directory so the folder can be moved as a whole.
func Write(path, name string, entries []Entry) error {
	var b bytes.Buffer
	b.WriteString("#EXTM3U\n")
	if name != "" {
		fmt.Fprintf(&b, "#PLAYLIST:%s\n", oneLine(name))
	}
	base := filepath.Dir(path)
	for _, e := range entries {
		rel, err := filepath.Rel(base, e.Path)
		if err != nil {
			rel = e.Path
		}
		secs := -1
		if e.DurationMS > 0 {
			secs = (e.DurationMS + 500) / 1000
		}
		fmt.Fprintf(&b, "#EXTINF:%d,%s - %s\n%s\n", secs, oneLine(e.Artist), oneLine(e.Title), filepath.ToSlash(rel))
	}
	tmp := path + ".part"
	if err := os.WriteFile(tmp, b.Bytes(), 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func oneLine(s string) string {
	return strings.Join(strings.Fields(s), " ")
}
