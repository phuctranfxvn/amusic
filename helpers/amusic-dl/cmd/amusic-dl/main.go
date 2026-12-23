// Command amusic-dl downloads Apple Music songs, albums, playlists and music
// videos for amusic.app. It speaks JSON lines on stdout (see docs/PLAN.md §2.1)
// and writes human-readable logs to stderr.
//
// Exit codes: 0 success (some tracks may have failed), 1 job failure,
// 2 usage error, 3 not signed in or session expired, 130 cancelled.
package main

import (
	"bufio"
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"

	amcore "github.com/SyngUp/amcore-hiro-go"
	"github.com/SyngUp/amcore-hiro-go/ampapi"
	"github.com/SyngUp/amcore-hiro-go/amsdk"

	"amusic/helpers/amusic-dl/internal/events"
	"amusic/helpers/amusic-dl/internal/job"
	"amusic/helpers/amusic-dl/internal/link"
	"amusic/helpers/amusic-dl/internal/quality"
)

// Version is set at build time with -ldflags "-X main.Version=...".
var Version = "dev"

const (
	exitOK        = 0
	exitFailed    = 1
	exitUsage     = 2
	exitAuth      = 3
	exitCancelled = 130
)

type usageError struct{ error }

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	em := events.New(os.Stdout)
	os.Exit(run(ctx, os.Args[1:], em, os.Stdin, os.Stderr))
}

func run(ctx context.Context, args []string, em *events.Emitter, stdin io.Reader, stderr io.Writer) int {
	if len(args) == 0 {
		usage(stderr)
		return exitUsage
	}
	var err error
	switch args[0] {
	case "resolve":
		err = cmdResolve(ctx, args[1:], em)
	case "download":
		err = cmdDownload(ctx, args[1:], em, stderr)
	case "login":
		err = cmdLogin(ctx, args[1:], em, stdin)
	case "account":
		err = cmdAccount(ctx, args[1:], em)
	case "logout":
		err = cmdLogout(args[1:], em)
	case "version", "--version", "-v":
		fmt.Fprintln(os.Stdout, Version)
		return exitOK
	case "help", "--help", "-h":
		usage(stderr)
		return exitOK
	default:
		usage(stderr)
		return exitUsage
	}
	return finish(err, em, stderr)
}

func finish(err error, em *events.Emitter, stderr io.Writer) int {
	if err == nil {
		return exitOK
	}
	var ue usageError
	code, exit := job.Code(err), exitFailed
	switch {
	case errors.Is(err, link.ErrUnsupported):
		code, exit = "unsupported", exitUsage
	case errors.As(err, &ue):
		code, exit = "usage", exitUsage
	case errors.Is(err, context.Canceled):
		exit = exitCancelled
	case errors.Is(err, amcore.ErrNoAccount), errors.Is(err, amcore.ErrAccountNotFound):
		code, exit = "not_signed_in", exitAuth
	case code == "auth":
		exit = exitAuth
	case errors.Is(err, job.ErrAllFailed):
		code = "all_failed"
	}
	msg := err.Error()
	em.Emit(events.Error{Type: "error", Code: code, Message: msg})
	fmt.Fprintln(stderr, "error:", msg)
	return exit
}

func usage(w io.Writer) {
	fmt.Fprintf(w, `amusic-dl %s: Apple Music downloader helper for amusic.app

usage:
  amusic-dl resolve  <link> [--storefront vn]
  amusic-dl download <link> [--quality %s] [--strict]
                     [--out-root DIR] [--dir-pattern P] [--file-pattern P]
                     [--lyrics] [--artwork] [--artwork-size 1400x1400]
                     [--sidecars] [--m3u8] [--overwrite]
                     [--tracks id1,id2] [--concurrency 3] [--retries 2]
  amusic-dl login    --username EMAIL   (password, then 2FA code, on stdin)
  amusic-dl account  [--check]
  amusic-dl logout   [--account ID]

common flags: --state DIR  --cache DIR  --storefront CC  --account ID

Pattern variables: {artist} {album_artist} {album} {title} {playlist} {year}
{genre} {track} {track_total} {disc} {disc_total} {index} {disc_prefix};
numbers accept a width such as {track:02}.
`, Version, strings.Join(quality.Names, "|"))
}

// common holds flags shared by every subcommand.
type common struct {
	state, cache, storefront, account string
	verbose                           bool
}

func (c *common) register(fs *flag.FlagSet) {
	fs.StringVar(&c.state, "state", defaultDir("Application Support", "state"), "account state directory")
	fs.StringVar(&c.cache, "cache", defaultDir("Caches", ""), "SDK cache directory")
	fs.StringVar(&c.storefront, "storefront", "us", "storefront for bare IDs")
	fs.StringVar(&c.account, "account", "", "account selector (id, email or region)")
	fs.BoolVar(&c.verbose, "verbose", false, "debug logging on stderr")
}

func defaultDir(kind, sub string) string {
	home, err := os.UserHomeDir()
	if err != nil {
		return filepath.Join(".amusic", sub)
	}
	return filepath.Join(home, "Library", kind, "amusic", sub)
}

// parse accepts flags before or after the positional argument.
func parse(fs *flag.FlagSet, args []string, wantPositional bool) (string, error) {
	fs.SetOutput(io.Discard)
	var pos []string
	for {
		if err := fs.Parse(args); err != nil {
			return "", usageError{err}
		}
		if fs.NArg() == 0 {
			break
		}
		pos = append(pos, fs.Arg(0))
		args = fs.Args()[1:]
	}
	switch {
	case wantPositional && len(pos) != 1:
		return "", usageError{fmt.Errorf("%s: expected exactly one link", fs.Name())}
	case !wantPositional && len(pos) != 0:
		return "", usageError{fmt.Errorf("%s: unexpected argument %q", fs.Name(), pos[0])}
	case wantPositional:
		return pos[0], nil
	}
	return "", nil
}

func newCatalog(c common) *ampapi.Client {
	level := slog.LevelWarn
	if c.verbose {
		level = slog.LevelDebug
	}
	return ampapi.NewClient(ampapi.Config{
		Logger: slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: level})),
	})
}

func cmdResolve(ctx context.Context, args []string, em *events.Emitter) error {
	fs := flag.NewFlagSet("resolve", flag.ContinueOnError)
	var c common
	c.register(fs)
	raw, err := parse(fs, args, true)
	if err != nil {
		return err
	}
	t, err := link.Parse(raw, c.storefront)
	if err != nil {
		return usageError{err}
	}
	r, err := job.Resolve(ctx, newCatalog(c), t)
	if err != nil {
		return err
	}
	em.Emit(r.Event())
	return nil
}

func cmdDownload(ctx context.Context, args []string, em *events.Emitter, stderr io.Writer) error {
	fs := flag.NewFlagSet("download", flag.ContinueOnError)
	var c common
	c.register(fs)
	home, _ := os.UserHomeDir()
	var o job.Options
	q := fs.String("quality", "aac", "quality: "+strings.Join(quality.Names, ", "))
	strict := fs.Bool("strict", false, "fail tracks that lack the requested quality instead of falling back")
	tracks := fs.String("tracks", "", "comma-separated track IDs to download (default all)")
	fs.StringVar(&o.OutRoot, "out-root", filepath.Join(home, "Music", "amusic"), "output root directory")
	fs.StringVar(&o.DirPattern, "dir-pattern", "", "directory pattern (default depends on link kind)")
	fs.StringVar(&o.FilePattern, "file-pattern", "", "file name pattern without extension")
	fs.BoolVar(&o.Lyrics, "lyrics", false, "embed lyrics and write .lrc when timed")
	fs.BoolVar(&o.Artwork, "artwork", false, "embed artwork and save cover.jpg")
	fs.StringVar(&o.ArtworkSize, "artwork-size", "1400x1400", "artwork size, e.g. 1400x1400 or original")
	fs.BoolVar(&o.Sidecars, "sidecars", false, "save album.json / playlist.json metadata")
	fs.BoolVar(&o.M3U8, "m3u8", false, "write an .m3u8 playlist for multi-track jobs")
	fs.BoolVar(&o.Overwrite, "overwrite", false, "replace existing files")
	fs.IntVar(&o.Concurrency, "concurrency", 3, "tracks downloaded in parallel (1-8)")
	fs.IntVar(&o.Retries, "retries", 2, "retries for transient errors")
	raw, err := parse(fs, args, true)
	if err != nil {
		return err
	}
	if o.Concurrency < 1 || o.Concurrency > 8 {
		return usageError{errors.New("--concurrency must be between 1 and 8")}
	}
	if o.Quality, err = quality.Parse(*q, *strict); err != nil {
		return usageError{err}
	}
	if *tracks != "" {
		o.Only = map[string]bool{}
		for _, id := range strings.Split(*tracks, ",") {
			if id = strings.TrimSpace(id); id != "" {
				o.Only[id] = true
			}
		}
	}
	if o.OutRoot, err = filepath.Abs(expandHome(o.OutRoot)); err != nil {
		return usageError{err}
	}
	t, err := link.Parse(raw, c.storefront)
	if err != nil {
		return usageError{err}
	}

	cat := newCatalog(c)
	r, err := job.Resolve(ctx, cat, t)
	if err != nil {
		return err
	}
	// The app shows the full track list before the first track starts.
	em.Emit(r.Event())

	client, err := openClient(c)
	if err != nil {
		return err
	}
	defer client.Close()
	sess, err := client.Session(withAccount(ctx, c))
	if err != nil {
		return err
	}
	defer sess.Close()

	sum, err := job.Run(ctx, cat, sess, r, o, em)
	if err != nil {
		return err
	}
	fmt.Fprintf(stderr, "done: %d saved, %d skipped, %d failed → %s\n", sum.Saved, sum.Skipped, sum.Failed, sum.OutDir)
	return nil
}

func openClient(c common) (*amsdk.Client, error) {
	if err := os.MkdirAll(c.state, 0o700); err != nil {
		return nil, err
	}
	if err := os.MkdirAll(c.cache, 0o700); err != nil {
		return nil, err
	}
	return amsdk.Open(amsdk.Config{StateDir: c.state, CacheDir: c.cache, Account: c.account})
}

func withAccount(ctx context.Context, c common) context.Context {
	if c.account == "" {
		return ctx
	}
	return amcore.WithAccount(ctx, c.account)
}

func openManager(c common) (*amcore.Manager, error) {
	if err := os.MkdirAll(c.state, 0o700); err != nil {
		return nil, err
	}
	return amcore.Open(c.state, amcore.ManagerOptions{})
}

type accountEvent struct {
	Type     string               `json:"type"` // "account"
	Accounts []amcore.AccountInfo `json:"accounts"`
	Check    *checkResult         `json:"check,omitempty"`
}

type checkResult struct {
	OK        bool   `json:"ok"`
	AccountID string `json:"account_id,omitempty"`
	Region    string `json:"region,omitempty"`
	LatencyMS int64  `json:"latency_ms,omitempty"`
	Code      string `json:"code,omitempty"`
	Message   string `json:"message,omitempty"`
}

type loginEvent struct {
	Type    string              `json:"type"` // "needs_2fa" | "logged_in"
	Account *amcore.AccountInfo `json:"account,omitempty"`
}

// cmdLogin reads the password, then (if asked for) the 2FA code, one per line
// from stdin, so neither appears in the process list.
func cmdLogin(ctx context.Context, args []string, em *events.Emitter, stdin io.Reader) error {
	fs := flag.NewFlagSet("login", flag.ContinueOnError)
	var c common
	c.register(fs)
	user := fs.String("username", "", "Apple ID email")
	if _, err := parse(fs, args, false); err != nil {
		return err
	}
	if strings.TrimSpace(*user) == "" {
		return usageError{errors.New("login: --username is required")}
	}
	in := bufio.NewReader(stdin)
	pass, err := readLine(in)
	if err != nil || pass == "" {
		return usageError{errors.New("login: expected the password on stdin")}
	}
	mgr, err := openManager(c)
	if err != nil {
		return err
	}
	defer mgr.Close()
	res, err := mgr.StartLogin(ctx, strings.TrimSpace(*user), pass)
	if err != nil {
		return err
	}
	for res.Status == amcore.LoginStatusNeedsTwoStep {
		em.Emit(loginEvent{Type: "needs_2fa"})
		code, err := readLine(in)
		if err != nil || code == "" {
			return errors.New("login: two-factor code not provided")
		}
		res, err = mgr.SubmitTwoFactor(ctx, res.LoginID, code)
		if errors.Is(err, amcore.ErrInvalidTwoStepCode) || errors.Is(err, amcore.ErrTwoFactorCodeRejected) {
			em.Emit(events.Warning{Type: "warning", Message: "two-factor code rejected, try again"})
			res.Status = amcore.LoginStatusNeedsTwoStep
			continue
		}
		if err != nil {
			return err
		}
	}
	if res.Status != amcore.LoginStatusLoggedIn {
		return fmt.Errorf("login: unexpected status %q", res.Status)
	}
	em.Emit(loginEvent{Type: "logged_in", Account: res.Account})
	return nil
}

func cmdAccount(ctx context.Context, args []string, em *events.Emitter) error {
	fs := flag.NewFlagSet("account", flag.ContinueOnError)
	var c common
	c.register(fs)
	check := fs.Bool("check", false, "verify the session with a live key request")
	if _, err := parse(fs, args, false); err != nil {
		return err
	}
	mgr, err := openManager(c)
	if err != nil {
		return err
	}
	defer mgr.Close()
	ev := accountEvent{Type: "account", Accounts: mgr.Accounts()}
	if ev.Accounts == nil {
		ev.Accounts = []amcore.AccountInfo{}
	}
	if *check && len(ev.Accounts) > 0 {
		res, err := mgr.Check(ctx, c.account)
		if err != nil {
			ev.Check = &checkResult{Code: job.Code(err), Message: err.Error()}
		} else {
			ev.Check = &checkResult{OK: true, AccountID: res.AccountID, Region: res.Region, LatencyMS: res.Latency.Milliseconds()}
		}
	}
	em.Emit(ev)
	return nil
}

func cmdLogout(args []string, em *events.Emitter) error {
	fs := flag.NewFlagSet("logout", flag.ContinueOnError)
	var c common
	c.register(fs)
	if _, err := parse(fs, args, false); err != nil {
		return err
	}
	mgr, err := openManager(c)
	if err != nil {
		return err
	}
	defer mgr.Close()
	sel := c.account
	if sel == "" {
		for _, a := range mgr.Accounts() {
			if a.Default || sel == "" {
				sel = a.ID
			}
		}
	}
	if sel == "" {
		return amcore.ErrNoAccount
	}
	if err := mgr.RemoveAccount(sel); err != nil {
		return err
	}
	em.Emit(struct {
		Type      string `json:"type"`
		AccountID string `json:"account_id"`
	}{"logged_out", sel})
	return nil
}

func readLine(r *bufio.Reader) (string, error) {
	s, err := r.ReadString('\n')
	if err != nil && !(errors.Is(err, io.EOF) && s != "") {
		return "", err
	}
	return strings.TrimRight(s, "\r\n"), nil
}

func expandHome(p string) string {
	if p == "~" || strings.HasPrefix(p, "~/") {
		if home, err := os.UserHomeDir(); err == nil {
			return filepath.Join(home, p[1:])
		}
	}
	return p
}
