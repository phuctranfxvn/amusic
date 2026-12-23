# amusic

macOS app for downloading songs, albums and playlists from Apple Music links as ALAC, Hi-Res, Dolby Atmos or AAC. An iPod music manager is planned (see [docs/PLAN.md](docs/PLAN.md)).

Version 1.0 · by Felix VNM · English and Vietnamese UI (switch in **Settings → Language**).

Requires macOS 27 and an Apple ID with an active Apple Music subscription. Use it only for content you are entitled to, for personal use.

> [!CAUTION]
> This project is for education, research and learning only. Do not use it for commercial purposes. The author accepts no liability for any use outside this purpose.

## Run

Needs Go 1.27.5+ (`brew install go`) and Swift 6.4 (Command Line Tools or Xcode).

```sh
make run     # builds build/amusic.app (app + helper) and opens it
make dev     # runs the app from source with `swift run`
make test    # translation check, Go and Swift tests
make dmg     # builds build/amusic-<version>.dmg to install on other Macs
```

The default DMG is ad-hoc signed: on another Mac, the first launch is blocked until you click **Open Anyway** in System Settings → Privacy & Security. With an Apple Developer account, sign and notarize it so it opens without warnings:

```sh
xcrun notarytool store-credentials amusic --apple-id <email> --team-id <TEAMID>   # once
make dmg SIGN_ID="Developer ID Application: <Name> (<TEAMID>)" NOTARY_PROFILE=amusic
```

Then open **Account** to sign in, paste links on **Download**, and press **Download** (⌘↩).

## Layout

| Path | What |
|---|---|
| `app/` | SwiftUI app (Swift package): `AmusicCore` (helper bridge, download queue, history, account) and `AmusicApp` (views) |
| `helpers/amusic-dl/` | Go helper built on [amcore-hiro-go](https://github.com/SyngUp/amcore-hiro-go); the app talks to it over JSON lines ([protocol](helpers/amusic-dl/README.md)) |
| `app/Resources/Localization/` | UI translations: `vi.lproj/Amusic.strings`, keyed by the English text in `L("…")` calls |
| `scripts/build-app.sh` | assembles and ad-hoc signs `build/amusic.app`; the version comes from `VERSION` |
| `scripts/check-strings.py` | checks that every `L("…")` key has a Vietnamese translation |
| `docs/` | plan and spike notes |

App data lives in `~/Library/Application Support/amusic` (preferences, history, sign-in state).

## Translating

UI text is written in English in the code as `L("Download %lld tracks", n)`. To add or change a string, edit the English text in the code, add the same key to `app/Resources/Localization/vi.lproj/Amusic.strings` with the same `%@`/`%lld` placeholders, and run `make check-strings`.

## License

AGPL-3.0. © 2026 Felix VNM.
