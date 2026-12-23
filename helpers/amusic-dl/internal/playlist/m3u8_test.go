package playlist

import (
	"os"
	"path/filepath"
	"testing"
)

func TestWrite(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "Mix.m3u8")
	err := Write(p, "My Mix", []Entry{
		{Path: filepath.Join(dir, "01 A - x.m4a"), DurationMS: 181400, Artist: "A", Title: "x"},
		{Path: filepath.Join(dir, "sub", "02 B - y.m4a"), Artist: "B\n", Title: "y"},
	})
	if err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(p)
	want := "#EXTM3U\n#PLAYLIST:My Mix\n#EXTINF:181,A - x\n01 A - x.m4a\n#EXTINF:-1,B - y\nsub/02 B - y.m4a\n"
	if string(got) != want {
		t.Fatalf("got:\n%s\nwant:\n%s", got, want)
	}
}
