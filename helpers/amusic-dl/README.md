# amusic-dl

Helper for amusic.app that downloads Apple Music songs, albums and playlists with [amcore-hiro-go](https://github.com/SyngUp/amcore-hiro-go). It writes JSON lines to stdout for the app and plain logs to stderr.

Requires an Apple ID with an active Apple Music subscription. Use it only for content you are entitled to, for personal use.

## Build

```sh
make build       # bin/amusic-dl for this machine
make universal   # arm64 + x86_64, for bundling into the app
make test        # unit tests with the race detector
```

Go 1.27.5 or later.

## Commands

```sh
amusic-dl resolve  <link>                       # metadata only, no sign-in needed
amusic-dl download <link> [flags]               # needs sign-in
amusic-dl login    --username EMAIL             # password, then 2FA code, one per line on stdin
amusic-dl account  [--check]
amusic-dl logout   [--account ID]
```

Common flags: `--state` (default `~/Library/Application Support/amusic/state`), `--cache` (default `~/Library/Caches/amusic`), `--storefront` (for bare IDs), `--account`.

Download flags:

| Flag | Default | Meaning |
|---|---|---|
| `--quality` | `aac` | `aac`, `alac` (≤ 48 kHz), `hires`, `atmos` (E-AC-3 JOC), `ec3`, `auto` |
| `--strict` | off | fail a track that lacks the quality instead of falling back |
| `--out-root` | `~/Music/amusic` | root folder |
| `--dir-pattern` | album: `{album_artist}/{album}`, playlist: `{playlist}` | folder pattern |
| `--file-pattern` | album: `{disc_prefix}{track:02} {title}`, playlist: `{index:02} {artist} - {title}` | file name, without extension |
| `--lyrics` | off | embed lyrics; also write `.lrc` when timed |
| `--artwork` | off | embed cover and save `cover.jpg` per folder |
| `--artwork-size` | `1400x1400` | e.g. `3000x3000`, `original` |
| `--sidecars` | off | save `album.json` / `playlist.json` |
| `--m3u8` | off | write `<title>.m3u8` for multi-track jobs |
| `--overwrite` | off | replace existing files (otherwise they are skipped) |
| `--tracks` | all | comma-separated track IDs |
| `--concurrency` | 3 | parallel tracks, 1–8 |
| `--retries` | 2 | retries for transient errors |

Pattern variables: `{artist} {album_artist} {album} {title} {playlist} {year} {genre} {track} {track_total} {disc} {disc_total} {index} {disc_prefix}`. Numbers take a zero-padded width: `{track:02}`.

Music videos and radio stations are rejected with code `unsupported`. Music-video download is only on the SDK's main branch, not in its v1.9.0 release.

## Output protocol

Each stdout line is one JSON object with a `type`:

| type | fields |
|---|---|
| `resolved` | `kind`, `id`, `storefront`, `title`, `artist`, `artwork_url`, `tracks[]` (`id`, `index`, `title`, `artist`, `album`, `album_id`, `duration_ms`, `disc`, `number`, `qualities[]`, `preview_url`: Apple's public 30–90 s clip, playable without sign-in) |
| `resolved` (download) | same as above, emitted once before `job_start` |
| `job_start` | `kind`, `title`, `total_tracks`, `out_dir` |
| `track_start` | `track_id`, `index`, `title` |
| `progress` | `track_id`, `bytes`, `total` (0 if unknown), at most every 250 ms per track |
| `track_done` | `track_id`, `path`, `size`, `quality`, `codec`, `sample_rate`, `bit_depth`, `fallback` |
| `track_skip` | `track_id`, `path`, `reason` |
| `track_error` | `track_id`, `code`, `message`, `retryable` |
| `warning` | `track_id`?, `message` (artwork, lyrics or tag problems; the audio is saved) |
| `job_done` | `saved`, `skipped`, `failed`, `bytes`, `out_dir`, `m3u8` |
| `needs_2fa` | (login) send the 6-digit code as the next stdin line |
| `logged_in` | `account` |
| `account` | `accounts[]`, `check` (`ok`, `region`, `latency_ms` or `code`, `message`) |
| `logged_out` | `account_id` |
| `error` | `code`, `message`; last line before a non-zero exit |

Exit codes: `0` success (individual tracks may still have failed, see `job_done`), `1` job failed, `2` usage or unsupported link, `3` not signed in or session expired, `130` cancelled (SIGINT/SIGTERM).

Error codes include `usage`, `unsupported`, `not_signed_in`, `auth`, `account_setup`, `unavailable`, `region_unavailable`, `quality_unavailable`, `exists`, `permission`, `all_failed`, `cancelled`, plus SDK diagnostic codes.

## License

AGPL-3.0, as required by amcore-hiro-go.
