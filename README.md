<div align="center">

<img src="./app/Resources/AppIcon.png" alt="amusic app icon" width="128" />

<h1>amusic &middot; Apple Music Downloader for macOS</h1>

<p><strong>Download Apple Music songs, albums and playlists as ALAC, Hi-Res Lossless, Dolby Atmos or AAC.</strong><br/>
A native SwiftUI app for macOS with tags, artwork and lyrics written into every file. English and Vietnamese UI.</p>

<a href="https://github.com/phuctranfxvn/amusic/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/phuctranfxvn/amusic?style=flat-square&logo=github&label=download&color=FA243C&labelColor=0d1117"></a>
<a href="https://github.com/phuctranfxvn/amusic/releases"><img alt="Total downloads" src="https://img.shields.io/github/downloads/phuctranfxvn/amusic/total?style=flat-square&label=downloads&color=1ED760&labelColor=0d1117"></a>
<a href="https://github.com/phuctranfxvn/amusic/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/phuctranfxvn/amusic?style=flat-square&logo=github&label=stars&color=eac54f&labelColor=0d1117"></a>
<img alt="Runs on macOS 27" src="https://img.shields.io/badge/runs%20on-macOS%2027-555?style=flat-square&logo=apple&labelColor=0d1117">
<a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-AGPL--3.0-FA243C?style=flat-square&labelColor=0d1117"></a>

<br/><br/>

<strong><a href="#download">Download</a> &nbsp;&middot;&nbsp; <a href="#features">Features</a> &nbsp;&middot;&nbsp; <a href="#how-to-use">How to use</a> &nbsp;&middot;&nbsp; <a href="#build-from-source">Build from source</a> &nbsp;&middot;&nbsp; <a href="#legal-disclaimer">Disclaimer</a></strong>

</div>

> [!CAUTION]
> This project is for education, research and learning only. Do not use it for commercial purposes. The author accepts no liability for any use outside this purpose. See the [legal disclaimer](#legal-disclaimer) and [DISCLAIMER.md](DISCLAIMER.md).

---

## What is amusic?

**amusic is a macOS app that downloads songs, albums and playlists from Apple Music links.** Paste one or more links, pick a quality, and amusic saves each track as an `.m4a` file in a folder layout you choose, with title, artist, album, track number, cover art and lyrics in the tags.

It needs an Apple ID with an active Apple Music subscription. Track lists and 30–90 second previews work without signing in. Everything runs on your Mac: the app talks to a bundled Go helper, `amusic-dl`, built on [amcore-hiro-go](https://github.com/SyngUp/amcore-hiro-go).

An iPod music manager is planned for a later version (see [docs/PLAN.md](docs/PLAN.md)).

---

## Download

| Platform | Get it | Notes |
| :--- | :--- | :--- |
| **macOS (Apple Silicon)** | [`amusic-<version>.dmg`](https://github.com/phuctranfxvn/amusic/releases/latest) | M-series Macs, macOS 27 or later |

Open the DMG and drag **amusic** to **Applications**.

<details>
<summary><strong>macOS: opening the app the first time</strong></summary>

The release build is ad-hoc signed but not notarized, so Gatekeeper blocks the first launch. Either double-click once, then go to **System Settings → Privacy & Security → Open Anyway**, or remove the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/amusic.app
```

</details>

---

## Features

- **Songs, albums and playlists.** Paste several links at once, one per line; each link becomes its own job in the queue.
- **Pick the tracks.** amusic loads the track list first, so you can deselect songs before downloading and play Apple's preview clips one after another.
- **Six quality options.** ALAC (lossless, up to 24-bit/48 kHz), Hi-Res Lossless (up to 24-bit/192 kHz), Dolby Atmos (E-AC-3 JOC), Dolby Digital Plus (E-AC-3), 256 kbps AAC, or Auto for the best each track offers. Turn on strict mode to fail tracks that lack the chosen quality instead of falling back.
- **Artwork and lyrics.** Embed the cover and save `cover.jpg` per folder, at the size you pick up to the original. Lyrics are embedded, and time-synced lyrics are also saved as `.lrc`.
- **Your folder and file names.** Choose Artist / Album, Album, Artist or a custom pattern such as `{album_artist}/{year} - {album}`, with zero-padded numbers like `{track:02}`.
- **Playlists and sidecars.** Optionally write an `.m3u8` playlist for albums and playlists, and save `album.json` / `playlist.json`.
- **Parallel downloads.** Several tracks per job download at once. Files that already exist are skipped unless you choose to overwrite them.
- **History.** Every finished download is listed, searchable by title, artist or link, with **Show in Finder** and **Download Again**.
- **Live console.** The helper's log is shown in the app and can be copied when something goes wrong.
- **Notifications.** Get notified when downloads finish while amusic is in the background.
- **English and Vietnamese.** Switch in **Settings → Language**.

---

## How to use

1. **Sign in.** Open **Account** and sign in with your Apple ID. Enter the 6-digit code Apple sends to your devices. amusic never stores your password; only the session is kept.
2. **Copy a link** to a song, album or playlist from the Music app or music.apple.com.
3. **Paste it** on the **Download** screen. Paste more links on new lines to queue them.
4. **Pick a quality** and check the track list.
5. **Press Download** (⌘↩). Files go to `~/Music` by default; pick another **Output Folder** on the Download screen.

---

## Build from source

Needs **Go 1.27.5+** (`brew install go`) and **Swift 6.4** (Command Line Tools or Xcode).

```sh
git clone https://github.com/phuctranfxvn/amusic.git
cd amusic
make run     # builds build/amusic.app (app + helper) and opens it
make dev     # runs the app from source with `swift run`
make test    # translation check, Go and Swift tests
make dmg     # builds build/amusic-<version>.dmg to install on other Macs
```

The version comes from the [`VERSION`](VERSION) file. The default DMG is ad-hoc signed. With an Apple Developer account, sign and notarize it so it opens without warnings:

```sh
xcrun notarytool store-credentials amusic --apple-id <email> --team-id <TEAMID>   # once
make dmg SIGN_ID="Developer ID Application: <Name> (<TEAMID>)" NOTARY_PROFILE=amusic
```

### Project layout

| Path | What |
| :--- | :--- |
| `app/` | SwiftUI app (Swift package): `AmusicCore` (helper bridge, download queue, history, account) and `AmusicApp` (views) |
| `helpers/amusic-dl/` | Go helper built on [amcore-hiro-go](https://github.com/SyngUp/amcore-hiro-go); the app talks to it over JSON lines ([protocol](helpers/amusic-dl/README.md)) |
| `app/Resources/Localization/` | UI translations: `vi.lproj/Amusic.strings`, keyed by the English text in `L("…")` calls |
| `scripts/build-app.sh` | assembles and ad-hoc signs `build/amusic.app` |
| `scripts/check-strings.py` | checks that every `L("…")` key has a Vietnamese translation |
| `docs/` | plan and spike notes |

App data lives in `~/Library/Application Support/amusic` (preferences, history, sign-in state).

### Translating

UI text is written in English in the code as `L("Download %lld tracks", n)`. To add or change a string, edit the English text in the code, add the same key to `app/Resources/Localization/vi.lproj/Amusic.strings` with the same `%@`/`%lld` placeholders, and run `make check-strings`.

---

## How it works

The SwiftUI app runs `amusic-dl` as a child process from `amusic.app/Contents/Helpers`. The helper uses the amcore-hiro-go SDK to sign in, resolve a link into its tracks, download and decrypt each one, and write tags, artwork and lyrics. It reports progress as one JSON object per line on stdout, which the app turns into the queue, progress bars and history. Running the helper as a separate process means a job can be cancelled cleanly and a helper crash does not take the app down.

---

## Troubleshooting

### "amusic-dl not found"

When running from source, build the helper first with `make -C helpers/amusic-dl build`, or set its path in **Settings → Advanced**.

### A track was saved in a lower quality

Not every track is available in Hi-Res or Atmos, so amusic falls back to the best quality the track has. Turn on strict mode in Settings to fail those tracks instead.

### Downloads stop with a sign-in error

The Apple Music session has expired. Open **Account**, press **Check Session**, and sign in again if needed.

### Music videos and radio

Not supported: music-video links and radio stations are rejected.

---

<a name="legal-disclaimer"></a>
## Legal Disclaimer

### An educational project, not a piracy tool

> **amusic was built only for education, research and learning.** It is a study of macOS app development, Swift and Go interop, and audio formats. The author does not condone, encourage or support copyright infringement or piracy.

It is provided free of charge as open-source software, not for commercial use.

### Terms of use

By downloading, installing or using this software, you agree that:

1. **Personal use only.** Use it only for content you are entitled to through your own Apple Music subscription. Downloading copyrighted material without authorization may break the law where you live.
2. **You are responsible for compliance** with the laws of your country and with Apple's terms of service. Removing copy protection is illegal in some countries even for content you have paid for.
3. **No commercial use.** Do not sell, rent or monetize the software or anything downloaded with it.
4. **No warranty.** The software is provided "as is", without warranty of any kind.
5. **Limitation of liability.** The author is not liable for any damages or legal consequences arising from use or misuse, including action taken against your Apple ID. You assume all risk.

### Acceptable vs. not

- ✅ Learning software development and studying how the project works
- ✅ Research into audio formats, metadata and app architecture
- ✅ Personal listening of content you are entitled to, where the law allows it
- ❌ Distributing, sharing or uploading downloaded content
- ❌ Commercial use
- ❌ Any use where such downloads or removing DRM are prohibited

### Takedown requests

If you are a rights holder and believe this project infringes your intellectual property, please [open an issue](https://github.com/phuctranfxvn/amusic/issues) or contact the author through their [GitHub profile](https://github.com/phuctranfxvn). Valid requests will be answered promptly.

> **If you are looking for a tool to pirate music, this is not it.** Please support artists by buying their music or using authorized streaming services. Use this software responsibly and legally, or do not use it at all.

See [DISCLAIMER.md](DISCLAIMER.md) for the full legal terms.

---

## License

[AGPL-3.0](LICENSE), as required by amcore-hiro-go. © 2026 Felix VNM.
