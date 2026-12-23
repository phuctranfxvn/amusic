package job

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"time"

	amcore "github.com/SyngUp/amcore-hiro-go"
	"github.com/SyngUp/amcore-hiro-go/ampapi"
	"github.com/SyngUp/amcore-hiro-go/amsdk"
	"github.com/SyngUp/amcore-hiro-go/download"
	"github.com/SyngUp/amcore-hiro-go/mp4"
	"github.com/SyngUp/amcore-hiro-go/playback"

	"amusic/helpers/amusic-dl/internal/events"
	"amusic/helpers/amusic-dl/internal/link"
	"amusic/helpers/amusic-dl/internal/meta"
	"amusic/helpers/amusic-dl/internal/naming"
	"amusic/helpers/amusic-dl/internal/playlist"
	"amusic/helpers/amusic-dl/internal/quality"
)

// Downloader is the subset of *amsdk.Session used to save media. It needs a
// signed-in account.
type Downloader interface {
	Download(ctx context.Context, req playback.Request, dst download.File) (download.Result, error)
	Lyrics(ctx context.Context, song amsdk.Song, opts ampapi.LyricsOptions) (string, error)
}

// Options control one download job.
type Options struct {
	OutRoot     string
	DirPattern  string // empty: default for the job kind
	FilePattern string // empty: default for the job kind
	Quality     quality.Choice
	Lyrics      bool
	Artwork     bool
	ArtworkSize string // e.g. "1400x1400"
	Sidecars    bool
	M3U8        bool
	Overwrite   bool
	Concurrency int
	Retries     int
	Only        map[string]bool // track IDs to keep; empty keeps all
}

// Summary is the outcome of Run.
type Summary struct {
	Saved, Skipped, Failed int
	Bytes                  int64
	OutDir                 string
	M3U8                   string
}

// ErrMusicVideo reports that music-video downloads are not available yet.
var ErrMusicVideo = fmt.Errorf("%w: music videos are not supported by this SDK release yet", link.ErrUnsupported)

// ErrAllFailed is returned when no track could be saved.
var ErrAllFailed = errors.New("no track could be downloaded")

type planned struct {
	index int
	song  ampapi.Song
	dir   string
	path  string
}

type runner struct {
	cat   Catalog
	dl    Downloader
	opts  Options
	em    *events.Emitter
	res   *Resolved
	cover coverCache
}

// Run downloads the tracks of r. Track-level failures are reported as events
// and counted; the returned error is reserved for job-level failures.
func Run(ctx context.Context, cat Catalog, dl Downloader, r *Resolved, opts Options, em *events.Emitter) (Summary, error) {
	if opts.Concurrency < 1 {
		opts.Concurrency = 1
	}
	if opts.ArtworkSize == "" {
		opts.ArtworkSize = "1400x1400"
	}
	if r.Kind == link.MusicVideo {
		// amcore-hiro-go v1.9.0 has no music-video download; it exists on the
		// SDK's main branch and can be enabled once a release ships it.
		return Summary{}, ErrMusicVideo
	}
	run := &runner{cat: cat, dl: dl, opts: opts, em: em, res: r, cover: coverCache{m: map[string]*coverEntry{}}}

	plan, err := run.plan()
	if err != nil {
		return Summary{}, err
	}
	sum := Summary{OutDir: commonDir(plan, opts.OutRoot)}
	em.Emit(events.JobStart{Type: "job_start", Kind: string(r.Kind), Title: r.Title, TotalTracks: len(plan), OutDir: sum.OutDir})

	var mu sync.Mutex
	results := make([]bool, len(plan)) // true: file present at plan path
	work := make(chan int)
	var wg sync.WaitGroup
	for w := 0; w < opts.Concurrency; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range work {
				saved, skipped, n := run.track(ctx, plan[i])
				mu.Lock()
				switch {
				case saved:
					sum.Saved++
					sum.Bytes += n
				case skipped:
					sum.Skipped++
				default:
					sum.Failed++
				}
				results[i] = saved || skipped
				mu.Unlock()
			}
		}()
	}
feed:
	for i := range plan {
		select {
		case work <- i:
		case <-ctx.Done():
			break feed
		}
	}
	close(work)
	wg.Wait()

	if ctx.Err() != nil {
		return sum, ctx.Err()
	}
	if opts.M3U8 && len(plan) > 1 {
		sum.M3U8 = run.writeM3U8(plan, results, sum.OutDir)
	}
	if opts.Sidecars {
		run.writeSidecar(sum.OutDir)
	}
	if opts.Artwork && r.Kind != link.MusicVideo {
		run.writeFolderCovers(ctx, plan)
	}
	em.Emit(events.JobDone{Type: "job_done", Saved: sum.Saved, Skipped: sum.Skipped, Failed: sum.Failed, Bytes: sum.Bytes, OutDir: sum.OutDir, M3U8: sum.M3U8})
	if sum.Saved+sum.Skipped == 0 && len(plan) > 0 {
		return sum, ErrAllFailed
	}
	return sum, nil
}

// plan computes every output path up front so the job start event can report
// the destination and so duplicate names are detected before any download.
func (r *runner) plan() ([]planned, error) {
	isPlaylist := r.res.Kind == link.Playlist
	isVideo := r.res.Kind == link.MusicVideo
	dirPat, filePat := r.opts.DirPattern, r.opts.FilePattern
	switch {
	case isVideo:
		dirPat, filePat = or(dirPat, naming.DefaultMusicVideoDir), or(filePat, naming.DefaultMusicVideoFile)
	case isPlaylist:
		dirPat, filePat = or(dirPat, naming.DefaultPlaylistDir), or(filePat, naming.DefaultPlaylistFile)
	default:
		dirPat, filePat = or(dirPat, naming.DefaultAlbumDir), or(filePat, naming.DefaultAlbumFile)
	}
	if err := naming.Validate(dirPat); err != nil {
		return nil, err
	}
	if err := naming.Validate(filePat); err != nil {
		return nil, err
	}

	var out []planned
	used := map[string]int{}
	for i, s := range r.res.Tracks {
		if len(r.opts.Only) > 0 && !r.opts.Only[s.ID] {
			continue
		}
		if s.IsMusicVideo() && !isVideo {
			continue // playlists may embed videos; audio jobs skip them
		}
		v := naming.Vars{
			Artist: s.ArtistName, AlbumArtist: s.AlbumArtist, Album: s.AlbumName, Title: s.Name,
			Genre: firstNonEmpty(s.PrimaryGenre, first(s.GenreNames)), Year: year(s.ReleaseDate),
			Track: s.TrackNumber, TrackTotal: s.DiscTrackCount, Disc: s.DiscNumber, DiscTotal: s.DiscCount,
			Index: i + 1,
		}
		if isPlaylist {
			v.Playlist = r.res.Title
		}
		dir, err := naming.Dir(r.opts.OutRoot, dirPat, v)
		if err != nil {
			return nil, err
		}
		ext := ".m4a"
		if isVideo {
			ext = ".mp4"
		}
		name, err := naming.File(filePat, v, ext)
		if err != nil {
			return nil, err
		}
		p := filepath.Join(dir, name)
		if n := used[p]; n > 0 {
			// Two tracks render to the same name (e.g. a pattern without
			// {track}); keep both rather than overwrite one with the other.
			p = filepath.Join(dir, fmt.Sprintf("%s (%d)%s", name[:len(name)-len(ext)], n+1, ext))
		}
		used[filepath.Join(dir, name)]++
		out = append(out, planned{index: i + 1, song: s, dir: dir, path: p})
	}
	if len(out) == 0 {
		return nil, errors.New("no tracks selected")
	}
	return out, nil
}

// track downloads, tags and finalizes one item.
func (r *runner) track(ctx context.Context, p planned) (saved, skipped bool, bytes int64) {
	id := p.song.ID
	if !r.opts.Overwrite {
		if _, err := os.Stat(p.path); err == nil {
			r.em.Emit(events.TrackSkip{Type: "track_skip", TrackID: id, Path: p.path, Reason: "exists"})
			return false, true, 0
		}
	}
	if err := os.MkdirAll(p.dir, 0o755); err != nil {
		r.fail(id, "io", err)
		return false, false, 0
	}
	r.em.Emit(events.TrackStart{Type: "track_start", TrackID: id, Index: p.index, Title: p.song.Name})

	thr := events.NewThrottle(250 * time.Millisecond)
	dst := download.File{
		Path:      p.path,
		Overwrite: r.opts.Overwrite,
		Progress: func(written, total int64) {
			if thr.Allow(total > 0 && written >= total) {
				r.em.Emit(events.Progress{Type: "progress", TrackID: id, Bytes: written, Total: total})
			}
		},
	}

	var done events.TrackDone
	err := r.retry(ctx, func() error {
		song := amsdk.CatalogSong(p.song)
		req, err := song.Request(r.opts.Quality.SDK, r.opts.Quality.Policy)
		if err != nil {
			return err
		}
		res, err := r.dl.Download(ctx, req, dst)
		if err != nil {
			return err
		}
		sel := res.Selection
		done = events.TrackDone{
			Path: res.Path, Size: res.Bytes, Quality: sel.ActualQuality, Codec: sel.Codec,
			SampleRate: sel.SampleRate, BitDepth: sel.BitDepth, Fallback: string(sel.FallbackReason),
		}
		return nil
	})
	if err != nil {
		r.fail(id, "", err)
		return false, false, 0
	}
	if done.Path == "" {
		done.Path = p.path
	}

	r.tag(ctx, p, done.Path)
	if st, err := os.Stat(done.Path); err == nil {
		done.Size = st.Size()
	}
	done.Type, done.TrackID = "track_done", id
	r.em.Emit(done)
	return true, false, done.Size
}

// tag writes metadata, artwork and lyrics. Problems become warnings: the audio
// itself is already saved and playable.
func (r *runner) tag(ctx context.Context, p planned, path string) {
	tags := meta.Tags(p.song)
	if r.opts.Artwork {
		art := firstNonEmpty(p.song.AlbumArtworkURL, p.song.ArtworkURL)
		if data, err := r.cover.get(ctx, r.cat, art, r.opts.ArtworkSize); err == nil && len(data) > 0 {
			tags.Pictures = []mp4.TrackPicture{meta.Picture(data)}
		} else if err != nil {
			r.warn(p.song.ID, "artwork: "+safeMessage(err))
		}
	}
	if r.opts.Lyrics && p.song.HasLyrics && !p.song.IsMusicVideo() {
		raw, err := r.dl.Lyrics(ctx, amsdk.CatalogSong(p.song), ampapi.LyricsOptions{PlainOnly: p.song.PlainLyricsOnly})
		if err == nil {
			l, perr := meta.RenderLyrics(raw)
			if perr == nil {
				tags.Lyrics = l.Plain
				if l.LRC != "" {
					lrc := path[:len(path)-len(filepath.Ext(path))] + ".lrc"
					if werr := os.WriteFile(lrc, []byte(l.LRC), 0o644); werr != nil {
						r.warn(p.song.ID, "lyrics file: "+werr.Error())
					}
				}
			} else {
				r.warn(p.song.ID, "lyrics parse: "+perr.Error())
			}
		} else if !errors.Is(err, ampapi.ErrNoLyrics) {
			r.warn(p.song.ID, "lyrics: "+safeMessage(err))
		}
	}
	if err := mp4.WriteTags(ctx, path, tags, mp4.TagWriteOptions{}); err != nil {
		r.warn(p.song.ID, "tags: "+err.Error())
	}
}

// retry runs fn, retrying errors the SDK classifies as transient.
func (r *runner) retry(ctx context.Context, fn func() error) error {
	var err error
	for attempt := 0; ; attempt++ {
		if err = fn(); err == nil {
			return nil
		}
		d := playback.Diagnose(err)
		if !d.Retryable || attempt >= r.opts.Retries || ctx.Err() != nil {
			return err
		}
		wait := d.RetryAfter
		if wait <= 0 {
			wait = time.Duration(attempt+1) * 2 * time.Second
		}
		select {
		case <-time.After(wait):
		case <-ctx.Done():
			return ctx.Err()
		}
	}
}

func (r *runner) fail(id, code string, err error) {
	d := playback.Diagnose(err)
	if code == "" {
		code = Code(err)
	}
	r.em.Emit(events.TrackError{Type: "track_error", TrackID: id, Code: code, Message: safeMessage(err), Retryable: d.Retryable})
}

func (r *runner) warn(id, msg string) {
	r.em.Emit(events.Warning{Type: "warning", TrackID: id, Message: msg})
}

func (r *runner) writeM3U8(plan []planned, ok []bool, outDir string) string {
	var entries []playlist.Entry
	for i, p := range plan {
		if ok[i] {
			entries = append(entries, playlist.Entry{Path: p.path, DurationMS: p.song.DurationInMillis, Artist: p.song.ArtistName, Title: p.song.Name})
		}
	}
	if len(entries) == 0 {
		return ""
	}
	path := filepath.Join(outDir, naming.Sanitize(or(r.res.Title, "Playlist"))+".m3u8")
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		r.warn("", "m3u8: "+err.Error())
		return ""
	}
	if err := playlist.Write(path, r.res.Title, entries); err != nil {
		r.warn("", "m3u8: "+err.Error())
		return ""
	}
	return path
}

// writeSidecar stores the API's album or playlist record next to the files.
func (r *runner) writeSidecar(outDir string) {
	var v any = r.res.Collection
	if r.res.Collection == nil {
		v = r.res.Tracks
	}
	data, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		r.warn("", "sidecar: "+err.Error())
		return
	}
	name := "album.json"
	if r.res.Kind == link.Playlist {
		name = "playlist.json"
	}
	if err := os.WriteFile(filepath.Join(outDir, name), data, 0o644); err != nil {
		r.warn("", "sidecar: "+err.Error())
	}
}

// writeFolderCovers saves cover.jpg once per album folder (players and Finder
// previews pick it up). Playlist folders mix albums, so they use the playlist
// artwork instead.
func (r *runner) writeFolderCovers(ctx context.Context, plan []planned) {
	done := map[string]bool{}
	for _, p := range plan {
		if done[p.dir] {
			continue
		}
		done[p.dir] = true
		art := firstNonEmpty(p.song.AlbumArtworkURL, p.song.ArtworkURL)
		if r.res.Kind == link.Playlist {
			art = r.res.ArtworkURL
		}
		data, err := r.cover.get(ctx, r.cat, art, r.opts.ArtworkSize)
		if err != nil || len(data) == 0 {
			continue
		}
		name := "cover.jpg"
		if meta.Picture(data).Format == mp4.ImagePNG {
			name = "cover.png"
		}
		target := filepath.Join(p.dir, name)
		if _, err := os.Stat(target); err == nil && !r.opts.Overwrite {
			continue
		}
		if _, err := os.Stat(p.dir); err != nil {
			continue // every track in this folder failed
		}
		_ = os.WriteFile(target, data, 0o644)
	}
}

// coverCache fetches each artwork URL once per job.
type coverCache struct {
	mu sync.Mutex
	m  map[string]*coverEntry
}

type coverEntry struct {
	once sync.Once
	data []byte
	err  error
}

func (c *coverCache) get(ctx context.Context, cat Catalog, url, size string) ([]byte, error) {
	if url == "" {
		return nil, nil
	}
	c.mu.Lock()
	e, ok := c.m[url]
	if !ok {
		e = &coverEntry{}
		c.m[url] = e
	}
	c.mu.Unlock()
	e.once.Do(func() { e.data, e.err = cat.FetchCover(ctx, []string{url}, "jpg", size) })
	return e.data, e.err
}

// Code maps an error to a stable machine-readable code for the app.
func Code(err error) string {
	switch {
	case err == nil:
		return ""
	case errors.Is(err, context.Canceled):
		return "cancelled"
	case errors.Is(err, os.ErrExist):
		return "exists"
	case errors.Is(err, os.ErrPermission):
		return "permission"
	case errors.Is(err, playback.ErrQualityUnavailable):
		return "quality_unavailable"
	case errors.Is(err, amcore.ErrRegionalUnavailable):
		return "region_unavailable"
	}
	switch amcore.ErrorCategory(err) {
	case amcore.ErrorCategorySignIn:
		return "auth"
	case amcore.ErrorCategorySetup:
		return "account_setup"
	case amcore.ErrorCategoryUnavailable:
		return "unavailable"
	}
	if c := playback.Diagnose(err).Code; c != "" {
		return c
	}
	return "error"
}

// safeMessage hides signed URLs that may appear in transport errors.
func safeMessage(err error) string {
	return playback.RedactURLs(err).Error()
}

// commonDir is the deepest directory shared by every planned file, falling
// back to root.
func commonDir(plan []planned, root string) string {
	if len(plan) == 0 {
		return root
	}
	dir := plan[0].dir
	for _, p := range plan[1:] {
		for dir != root && dir != "/" && !within(p.dir, dir) {
			dir = filepath.Dir(dir)
		}
	}
	return dir
}

func within(path, dir string) bool {
	rel, err := filepath.Rel(dir, path)
	return err == nil && rel != ".." && !(len(rel) >= 3 && rel[:3] == "../")
}

func or(a, b string) string {
	if a != "" {
		return a
	}
	return b
}

func first(v []string) string {
	for _, s := range v {
		if s != "" && s != "Music" {
			return s
		}
	}
	return ""
}

func year(date string) string {
	if len(date) >= 4 {
		return date[:4]
	}
	return ""
}
