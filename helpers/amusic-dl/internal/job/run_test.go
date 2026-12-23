package job

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/SyngUp/amcore-hiro-go/ampapi"
	"github.com/SyngUp/amcore-hiro-go/amsdk"
	"github.com/SyngUp/amcore-hiro-go/download"
	"github.com/SyngUp/amcore-hiro-go/mp4"
	"github.com/SyngUp/amcore-hiro-go/playback"

	"amusic/helpers/amusic-dl/internal/events"
	"amusic/helpers/amusic-dl/internal/link"
	"amusic/helpers/amusic-dl/internal/quality"
)

var jpeg = []byte{0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, 'J', 'F', 'I', 'F', 0}

type fakeCatalog struct{ Catalog }

func (fakeCatalog) FetchCover(context.Context, []string, string, string) ([]byte, error) {
	return jpeg, nil
}

type fakeDL struct {
	fixture []byte
	fail    map[string]error
	mu      sync.Mutex
	calls   []playback.Request
}

func (f *fakeDL) Download(_ context.Context, req playback.Request, dst download.File) (download.Result, error) {
	f.mu.Lock()
	f.calls = append(f.calls, req)
	f.mu.Unlock()
	if err := f.fail[req.ID]; err != nil {
		return download.Result{}, err
	}
	if _, err := os.Stat(dst.Path); err == nil && !dst.Overwrite {
		return download.Result{}, os.ErrExist
	}
	if dst.Progress != nil {
		dst.Progress(int64(len(f.fixture))/2, int64(len(f.fixture)))
		dst.Progress(int64(len(f.fixture)), int64(len(f.fixture)))
	}
	if err := os.WriteFile(dst.Path, f.fixture, 0o644); err != nil {
		return download.Result{}, err
	}
	return download.Result{Path: dst.Path, Bytes: int64(len(f.fixture)),
		Selection: playback.SelectionResult{ActualQuality: req.Quality, Codec: "aac"}}, nil
}

func (f *fakeDL) Lyrics(context.Context, amsdk.Song, ampapi.LyricsOptions) (string, error) {
	return `<tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="00:01.000" end="00:02.000">La la</p></div></body></tt>`, nil
}

func album() *Resolved {
	mk := func(id string, n int, title string) ampapi.Song {
		return ampapi.Song{ID: id, Name: title, ArtistName: "Hà Anh Tuấn", AlbumName: "Fragile",
			AlbumArtist: "Hà Anh Tuấn", TrackNumber: n, DiscNumber: 1, DiscCount: 1, DiscTrackCount: 3,
			DurationInMillis: 200000, HasLyrics: true, ReleaseDate: "2022-01-20", AlbumArtworkURL: "https://x/{w}x{h}bb.jpg"}
	}
	return &Resolved{Kind: link.Album, ID: "1600822017", Title: "Fragile", Artist: "Hà Anh Tuấn",
		Collection: &ampapi.Collection{ID: "1600822017", Name: "Fragile"},
		Tracks:     []ampapi.Song{mk("1", 1, "Lạc"), mk("2", 2, "Cứ Thế"), mk("3", 3, "Tái Bút: Anh Yêu Em")}}
}

func setup(t *testing.T) (*fakeDL, Options, *bytes.Buffer, *events.Emitter) {
	t.Helper()
	fx, err := os.ReadFile("testdata/silence.m4a")
	if err != nil {
		t.Fatal(err)
	}
	q, _ := quality.Parse("alac", false)
	var buf bytes.Buffer
	return &fakeDL{fixture: fx, fail: map[string]error{}},
		Options{OutRoot: t.TempDir(), Quality: q, Lyrics: true, Artwork: true, M3U8: true, Sidecars: true, Concurrency: 2},
		&buf, events.New(&buf)
}

func decode(t *testing.T, buf *bytes.Buffer) map[string][]map[string]any {
	t.Helper()
	out := map[string][]map[string]any{}
	for _, line := range strings.Split(strings.TrimSpace(buf.String()), "\n") {
		var m map[string]any
		if err := json.Unmarshal([]byte(line), &m); err != nil {
			t.Fatalf("bad event line %q: %v", line, err)
		}
		out[m["type"].(string)] = append(out[m["type"].(string)], m)
	}
	return out
}

func TestRunAlbum(t *testing.T) {
	dl, opts, buf, em := setup(t)
	dl.fail["2"] = errors.New("boom")
	sum, err := Run(context.Background(), fakeCatalog{}, dl, album(), opts, em)
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(opts.OutRoot, "Hà Anh Tuấn", "Fragile")
	if sum.Saved != 2 || sum.Failed != 1 || sum.OutDir != dir {
		t.Fatalf("summary = %+v", sum)
	}
	ev := decode(t, buf)
	if len(ev["job_start"]) != 1 || len(ev["track_done"]) != 2 || len(ev["track_error"]) != 1 || len(ev["job_done"]) != 1 {
		t.Fatalf("events = %v", buf.String())
	}
	if len(ev["progress"]) == 0 {
		t.Fatal("no progress events")
	}
	if dl.calls[0].Quality != "lossless" {
		t.Fatalf("quality sent = %q", dl.calls[0].Quality)
	}

	// Tags, artwork and lyrics were written into the file.
	f := filepath.Join(dir, "03 Tái Bút- Anh Yêu Em.m4a")
	fh, err := os.Open(f)
	if err != nil {
		t.Fatal(err)
	}
	defer fh.Close()
	st, _ := fh.Stat()
	tags, err := mp4.ReadTags(fh, st.Size())
	if err != nil {
		t.Fatal(err)
	}
	if tags.Title != "Tái Bút: Anh Yêu Em" || tags.TrackNumber != 3 || tags.TrackTotal != 3 ||
		tags.Lyrics != "La la" || len(tags.Pictures) != 1 || tags.Date != "2022-01-20" {
		t.Fatalf("tags = %+v", tags)
	}
	for _, name := range []string{"03 Tái Bút- Anh Yêu Em.lrc", "cover.jpg", "album.json", "Fragile.m3u8"} {
		if _, err := os.Stat(filepath.Join(dir, name)); err != nil {
			t.Errorf("missing %s: %v", name, err)
		}
	}
	m3u, _ := os.ReadFile(filepath.Join(dir, "Fragile.m3u8"))
	if strings.Count(string(m3u), "#EXTINF") != 2 {
		t.Fatalf("m3u8 = %s", m3u)
	}

	// A second run skips what exists and retries only the failed track.
	buf.Reset()
	delete(dl.fail, "2")
	sum, err = Run(context.Background(), fakeCatalog{}, dl, album(), opts, em)
	if err != nil || sum.Skipped != 2 || sum.Saved != 1 {
		t.Fatalf("rerun summary = %+v, %v", sum, err)
	}
}

func TestRunPlaylistLayoutAndFilter(t *testing.T) {
	dl, opts, buf, em := setup(t)
	r := album()
	r.Kind, r.Title = link.Playlist, "Nhạc Chill"
	opts.Only = map[string]bool{"1": true, "3": true}
	sum, err := Run(context.Background(), fakeCatalog{}, dl, r, opts, em)
	if err != nil || sum.Saved != 2 {
		t.Fatalf("summary = %+v, %v\n%s", sum, err, buf)
	}
	dir := filepath.Join(opts.OutRoot, "Nhạc Chill")
	for _, name := range []string{"01 Hà Anh Tuấn - Lạc.m4a", "03 Hà Anh Tuấn - Tái Bút- Anh Yêu Em.m4a", "Nhạc Chill.m3u8", "playlist.json"} {
		if _, err := os.Stat(filepath.Join(dir, name)); err != nil {
			t.Errorf("missing %s", name)
		}
	}
}

func TestRunAllFailed(t *testing.T) {
	dl, opts, _, em := setup(t)
	for _, id := range []string{"1", "2", "3"} {
		dl.fail[id] = errors.New("nope")
	}
	if _, err := Run(context.Background(), fakeCatalog{}, dl, album(), opts, em); !errors.Is(err, ErrAllFailed) {
		t.Fatalf("err = %v", err)
	}
}

func TestRunCancelled(t *testing.T) {
	dl, opts, _, em := setup(t)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := Run(ctx, fakeCatalog{}, dl, album(), opts, em); !errors.Is(err, context.Canceled) {
		t.Fatalf("err = %v", err)
	}
}

func TestRunRejectsBadPattern(t *testing.T) {
	dl, opts, _, em := setup(t)
	opts.DirPattern = "{nope}"
	if _, err := Run(context.Background(), fakeCatalog{}, dl, album(), opts, em); err == nil {
		t.Fatal("expected pattern error")
	}
}

func TestRunMusicVideoUnsupported(t *testing.T) {
	dl, opts, _, em := setup(t)
	r := &Resolved{Kind: link.MusicVideo, Tracks: []ampapi.Song{{ID: "9", Kind: ampapi.TypeVideo}}}
	if _, err := Run(context.Background(), fakeCatalog{}, dl, r, opts, em); !errors.Is(err, link.ErrUnsupported) {
		t.Fatalf("err = %v", err)
	}
}
