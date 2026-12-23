package meta

import (
	"strings"
	"testing"

	"github.com/SyngUp/amcore-hiro-go/ampapi"
	"github.com/SyngUp/amcore-hiro-go/mp4"
)

func TestTags(t *testing.T) {
	s := ampapi.Song{
		ID: "1708309006", Name: "Song", ArtistName: "A & B", Artists: []string{"A", "B"},
		AlbumName: "Album", AlbumArtist: "A", AlbumID: "1708308989",
		GenreNames: []string{"Music", "Pop"}, TrackNumber: 3, DiscTrackCount: 12,
		DiscNumber: 1, DiscCount: 2, ISRC: "USUG12301234", ContentRating: "explicit",
	}
	got := Tags(s)
	if got.Title != "Song" || got.AlbumArtist != "A" || got.Genre != "Pop" ||
		got.TrackTotal != 12 || got.DiscTotal != 2 || got.CatalogID != 1708309006 ||
		got.Advisory != mp4.AdvisoryExplicit || got.Custom["ISRC"] != "USUG12301234" ||
		len(got.MultiCustom["ARTISTS"]) != 2 {
		t.Fatalf("Tags = %+v", got)
	}
}

func TestPicture(t *testing.T) {
	if Picture([]byte{0xFF, 0xD8, 0xFF, 0xE0}).Format != mp4.ImageJPEG {
		t.Fatal("jpeg not detected")
	}
	if Picture([]byte("\x89PNG\r\n")).Format != mp4.ImagePNG {
		t.Fatal("png not detected")
	}
}

const ttml = `<tt xmlns="http://www.w3.org/ns/ttml" xml:lang="en"><body><div>
<p begin="00:01.500" end="00:03.000">First line</p>
<p begin="00:03.000" end="00:05.250">Second line</p>
</div></body></tt>`

func TestRenderLyricsTimed(t *testing.T) {
	l, err := RenderLyrics(ttml)
	if err != nil {
		t.Fatal(err)
	}
	if l.Plain != "First line\nSecond line" {
		t.Fatalf("Plain = %q", l.Plain)
	}
	if !strings.Contains(l.LRC, "[00:01.50]First line") {
		t.Fatalf("LRC = %q", l.LRC)
	}
}

func TestRenderLyricsPlain(t *testing.T) {
	l, err := RenderLyrics("just\nwords")
	if err != nil {
		t.Fatal(err)
	}
	if l.Plain != "just\nwords" || l.LRC != "" {
		t.Fatalf("got %+v", l)
	}
}
