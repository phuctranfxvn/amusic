package naming

import (
	"strings"
	"testing"
)

func TestDirAndFile(t *testing.T) {
	v := Vars{Artist: "Nguyên Hà", Album: "Hồi Ức Thanh Xuân", Title: "Em Ơi", Track: 3, TrackTotal: 8, Disc: 1, DiscTotal: 1}
	dir, err := Dir("/Users/x/Music", DefaultAlbumDir, v)
	if err != nil || dir != "/Users/x/Music/Nguyên Hà/Hồi Ức Thanh Xuân" {
		t.Fatalf("Dir = %q, %v", dir, err)
	}
	f, err := File(DefaultAlbumFile, v, ".m4a")
	if err != nil || f != "03 Em Ơi.m4a" {
		t.Fatalf("File = %q, %v", f, err)
	}
	v.DiscTotal, v.Disc = 2, 2
	if f, _ = File(DefaultAlbumFile, v, ".m4a"); f != "2-03 Em Ơi.m4a" {
		t.Fatalf("multi-disc File = %q", f)
	}
}

func TestValuesCannotEscape(t *testing.T) {
	v := Vars{Artist: "AC/DC", Album: "../../etc", Title: "a:b"}
	dir, err := Dir("/root", DefaultAlbumDir, v)
	if err != nil || dir != "/root/AC-DC/-..-etc" {
		t.Fatalf("Dir = %q, %v", dir, err)
	}
	f, _ := File("{title}", v, ".m4a")
	if f != "a-b.m4a" {
		t.Fatalf("File = %q", f)
	}
}

func TestEmptyValues(t *testing.T) {
	dir, _ := Dir("/root", "{playlist}/{album}", Vars{Album: "X"})
	if dir != "/root/X" {
		t.Fatalf("Dir = %q", dir)
	}
	f, _ := File("{title}", Vars{}, ".m4a")
	if f != "Untitled.m4a" {
		t.Fatalf("File = %q", f)
	}
}

func TestValidate(t *testing.T) {
	for _, ok := range []string{DefaultAlbumDir, DefaultAlbumFile, DefaultPlaylistDir, DefaultPlaylistFile, "{year} - {album}"} {
		if err := Validate(ok); err != nil {
			t.Errorf("Validate(%q) = %v", ok, err)
		}
	}
	for _, bad := range []string{"{nope}", "{album", "album}", "{track:2}", "{track:0x}"} {
		if err := Validate(bad); err == nil {
			t.Errorf("Validate(%q) succeeded", bad)
		}
	}
}

func TestSanitizeLength(t *testing.T) {
	s := Sanitize(strings.Repeat("ồ", 300))
	if len(s) > maxSegmentBytes || !strings.HasPrefix(s, "ồ") {
		t.Fatalf("len = %d", len(s))
	}
}
