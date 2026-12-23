// Package job resolves Apple Music links into track lists and downloads them.
package job

import (
	"context"
	"fmt"
	"net/url"
	"strings"

	"github.com/SyngUp/amcore-hiro-go/ampapi"

	"amusic/helpers/amusic-dl/internal/events"
	"amusic/helpers/amusic-dl/internal/link"
	"amusic/helpers/amusic-dl/internal/quality"
)

// Catalog is the subset of *ampapi.Client that resolution needs. Public catalog
// metadata does not require a signed-in account.
type Catalog interface {
	SongMetadata(ctx context.Context, storefront, id string) (ampapi.Song, error)
	Album(ctx context.Context, storefront, id string) (ampapi.Collection, error)
	AlbumsBatch(ctx context.Context, storefront string, ids []string) (map[string]ampapi.Collection, error)
	Playlist(ctx context.Context, storefront, id, mediaUserToken string) (ampapi.Collection, error)
	MusicVideo(ctx context.Context, storefront, id string) (ampapi.Song, error)
	FetchCover(ctx context.Context, artworkURLs []string, format, size string) ([]byte, error)
}

// Resolved is a link expanded into its tracks, each enriched with album data.
type Resolved struct {
	Kind       link.Kind
	ID         string
	Storefront string
	Title      string
	Artist     string
	ArtworkURL string
	Tracks     []ampapi.Song
	// Collection is the album or playlist as returned by the API, for sidecars.
	Collection *ampapi.Collection
	// Previews maps track IDs to Apple's public 30–90 s preview clips.
	Previews map[string]string
}

// Resolve fetches metadata for t.
func Resolve(ctx context.Context, c Catalog, t link.Target) (*Resolved, error) {
	r := &Resolved{Kind: t.Kind, ID: t.ID, Storefront: t.Storefront}
	switch t.Kind {
	case link.Song:
		s, err := c.SongMetadata(ctx, t.Storefront, t.ID)
		if err != nil {
			return nil, fmt.Errorf("song %s: %w", t.ID, err)
		}
		albumID := t.AlbumID
		if albumID == "" {
			albumID = s.AlbumID
		}
		if albumID != "" {
			if album, err := c.Album(ctx, t.Storefront, albumID); err == nil {
				s = enrich(s, album)
				r.Collection = &album
			}
		}
		r.Title, r.Artist, r.ArtworkURL = s.Name, s.ArtistName, firstNonEmpty(s.AlbumArtworkURL, s.ArtworkURL)
		r.Tracks = []ampapi.Song{s}

	case link.Album:
		album, err := c.Album(ctx, t.Storefront, t.ID)
		if err != nil {
			return nil, fmt.Errorf("album %s: %w", t.ID, err)
		}
		r.Title, r.Artist, r.ArtworkURL = album.Name, album.Artist, album.ArtworkURL
		r.Collection = &album
		for _, s := range album.Tracks {
			r.Tracks = append(r.Tracks, ampapi.EnrichWithAlbum(s, album))
		}

	case link.Playlist:
		pl, err := c.Playlist(ctx, t.Storefront, t.ID, "")
		if err != nil {
			return nil, fmt.Errorf("playlist %s: %w", t.ID, err)
		}
		r.Title, r.Artist, r.ArtworkURL = pl.Name, pl.Artist, pl.ArtworkURL
		r.Collection = &pl
		r.Tracks = enrichFromAlbums(ctx, c, t.Storefront, pl.Tracks)

	case link.MusicVideo:
		mv, err := c.MusicVideo(ctx, t.Storefront, t.ID)
		if err != nil {
			return nil, fmt.Errorf("music video %s: %w", t.ID, err)
		}
		r.Title, r.Artist, r.ArtworkURL = mv.Name, mv.ArtistName, mv.ArtworkURL
		r.Tracks = []ampapi.Song{mv}

	default:
		return nil, fmt.Errorf("%w: %s", link.ErrUnsupported, t.Kind)
	}
	if len(r.Tracks) == 0 {
		return nil, fmt.Errorf("%s %s has no downloadable tracks", t.Kind, t.ID)
	}
	if rc, ok := c.(rawCatalog); ok && t.Kind != link.MusicVideo {
		ids := make([]string, len(r.Tracks))
		for i, s := range r.Tracks {
			ids[i] = s.ID
		}
		r.Previews = previewURLs(ctx, rc, t.Storefront, ids)
	}
	return r, nil
}

// rawCatalog is implemented by *ampapi.Client. SDK v1.9.0 drops the catalog's
// "previews" attribute, so it is read with a direct request.
type rawCatalog interface {
	DoJSON(ctx context.Context, opts ampapi.RequestOptions, out any) error
}

// previewURLs returns Apple's public preview clip per song ID. It is best
// effort: missing previews only disable "listen first" for those tracks.
func previewURLs(ctx context.Context, c rawCatalog, sf string, ids []string) map[string]string {
	out := map[string]string{}
	for start := 0; start < len(ids); start += 100 {
		end := min(start+100, len(ids))
		var resp struct {
			Data []struct {
				ID         string `json:"id"`
				Attributes struct {
					Previews []struct {
						URL string `json:"url"`
					} `json:"previews"`
				} `json:"attributes"`
			} `json:"data"`
		}
		err := c.DoJSON(ctx, ampapi.RequestOptions{
			PathOrURL: "/v1/catalog/" + url.PathEscape(sf) + "/songs",
			Query:     url.Values{"ids": {strings.Join(ids[start:end], ",")}, "fields[songs]": {"previews"}},
		}, &resp)
		if err != nil {
			continue
		}
		for _, d := range resp.Data {
			if len(d.Attributes.Previews) > 0 && d.Attributes.Previews[0].URL != "" {
				out[d.ID] = d.Attributes.Previews[0].URL
			}
		}
	}
	return out
}

// enrich prefers the album's own copy of the track, which carries track and
// disc numbers that the single-song endpoint may omit.
func enrich(s ampapi.Song, album ampapi.Collection) ampapi.Song {
	for _, at := range album.Tracks {
		if at.ID == s.ID {
			merged := at
			if merged.ISRC == "" {
				merged.ISRC = s.ISRC
			}
			if merged.ComposerName == "" {
				merged.ComposerName = s.ComposerName
			}
			return ampapi.EnrichWithAlbum(merged, album)
		}
	}
	return ampapi.EnrichWithAlbum(s, album)
}

// enrichFromAlbums fills album-level tags (album artist, totals, label) for
// playlist tracks with one batched request per 100 albums. Failures leave the
// tracks as they are: tags are then less complete but the download proceeds.
func enrichFromAlbums(ctx context.Context, c Catalog, sf string, tracks []ampapi.Song) []ampapi.Song {
	seen := map[string]bool{}
	var ids []string
	for _, s := range tracks {
		if s.AlbumID != "" && !seen[s.AlbumID] {
			seen[s.AlbumID] = true
			ids = append(ids, s.AlbumID)
		}
	}
	albums := map[string]ampapi.Collection{}
	for start := 0; start < len(ids); start += 100 {
		end := min(start+100, len(ids))
		batch, err := c.AlbumsBatch(ctx, sf, ids[start:end])
		if err != nil {
			continue
		}
		for k, v := range batch {
			albums[k] = v
		}
	}
	out := make([]ampapi.Song, len(tracks))
	for i, s := range tracks {
		if a, ok := albums[s.AlbumID]; ok {
			s = enrich(s, a)
		}
		out[i] = s
	}
	return out
}

// Event converts r into the `resolve` command's output.
func (r *Resolved) Event() events.Resolved {
	ev := events.Resolved{
		Type: "resolved", Kind: string(r.Kind), ID: r.ID, Storefront: r.Storefront,
		Title: r.Title, Artist: r.Artist, ArtworkURL: r.ArtworkURL,
		Tracks: make([]events.Track, 0, len(r.Tracks)),
	}
	for i, s := range r.Tracks {
		tr := events.Track{
			ID: s.ID, Index: i + 1, Title: s.Name, Artist: s.ArtistName, Album: s.AlbumName, AlbumID: s.AlbumID,
			DurationMS: s.DurationInMillis, Disc: s.DiscNumber, Number: s.TrackNumber,
			Video:      s.IsMusicVideo(),
			PreviewURL: r.Previews[s.ID],
		}
		if !tr.Video {
			tr.Qualities = quality.Available(s.AudioTraits, s.HiResLossless)
		}
		ev.Tracks = append(ev.Tracks, tr)
	}
	return ev
}

func firstNonEmpty(v ...string) string {
	for _, s := range v {
		if s != "" {
			return s
		}
	}
	return ""
}
