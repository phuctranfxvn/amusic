import AmusicCore
import AppKit
import SwiftUI

struct DownloadView: View {
    @Environment(AppState.self) private var app

    private var links: [String] { parseLinks(app.draftLinks) }
    private var validLinks: [String] { links.filter(looksLikeAppleMusicLink) }
    private var invalidLinks: [String] { links.filter { !looksLikeAppleMusicLink($0) } }

    var body: some View {
        @Bindable var app = app
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Apple Music Downloader").font(.largeTitle.weight(.bold))
                    Text(L("Paste a song, album or playlist link to download it as Lossless, Hi-Res, Dolby Atmos or AAC."))
                        .foregroundStyle(.secondary)
                }

                if app.helperURL == nil { HelperMissingBanner() }
                if case .signedOut = app.account.session { SignInBanner() }

                form
                downloads
            }
            .padding(28)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // Load track lists shortly after the links stop changing.
        .task(id: validLinks) {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            app.loader.sync(links: validLinks)
        }
    }

    // MARK: Form

    private var form: some View {
        @Bindable var app = app
        return Card {
            VStack(alignment: .leading, spacing: 18) {
                // Links
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(L("Apple Music Link"), systemImage: "link").font(.headline)
                        Spacer()
                        Button(L("Paste"), systemImage: "doc.on.clipboard") { paste() }
                            .controlSize(.small)
                    }
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $app.draftLinks)
                            .font(.system(.body, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(minHeight: 70, maxHeight: 140)
                        if app.draftLinks.isEmpty {
                            Text("https://music.apple.com/vn/album/…   " + L("(paste one or more links, one per line)"))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 11).padding(.vertical, 6)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                    if !invalidLinks.isEmpty {
                        Label(L("%lld lines are not Apple Music links: %@", invalidLinks.count, invalidLinks.prefix(2).joined(separator: ", ")),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else if validLinks.count > 1 {
                        Text(L("%lld links, one job each", validLinks.count)).font(.caption).foregroundStyle(.secondary)
                    }
                    if !app.loader.links.isEmpty {
                        LinkTracksView(loader: app.loader)
                            .padding(.top, 4)
                    }
                }

                Divider()
                OutputFolderRow(options: $app.prefs.download)
                Divider()

                // Quality
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Text(L("Audio Quality")).font(.headline)
                        Text("· \(app.prefs.download.quality.detail)").foregroundStyle(.secondary)
                    }
                    FlowRow {
                        ForEach(AudioQuality.allCases) { q in
                            Chip(title: q.label, symbol: q.symbol, isOn: app.prefs.download.quality == q, prominent: true) {
                                app.prefs.download.quality = q
                            }
                        }
                    }
                    FlowRow {
                        Chip(title: L("Lyrics"), symbol: "quote.bubble", isOn: app.prefs.download.lyrics) { app.prefs.download.lyrics.toggle() }
                            .help(L("Embed lyrics; also save a .lrc file when they are time-synced"))
                        Chip(title: L("Artwork"), symbol: "photo", isOn: app.prefs.download.artwork) { app.prefs.download.artwork.toggle() }
                            .help(L("Embed the cover and save cover.jpg"))
                        Chip(title: L("Sidecars"), symbol: "doc.text", isOn: app.prefs.download.sidecars) { app.prefs.download.sidecars.toggle() }
                            .help(L("Save album.json / playlist.json"))
                        Chip(title: "M3U8", symbol: "list.bullet", isOn: app.prefs.download.m3u8) { app.prefs.download.m3u8.toggle() }
                            .help(L("Write an .m3u8 playlist for albums and playlists"))
                        Chip(title: L("Overwrite"), symbol: "arrow.triangle.2.circlepath", isOn: app.prefs.download.overwrite) { app.prefs.download.overwrite.toggle() }
                            .help(L("Replace files that already exist (default: skip them)"))
                    }
                }

                HStack {
                    if app.loader.isLoading {
                        ProgressView().controlSize(.small)
                        Text(L("Loading track list…")).font(.callout).foregroundStyle(.secondary)
                    } else if !app.loader.links.isEmpty {
                        Button(L("Clear links")) { clearLinks() }.buttonStyle(.link)
                    }
                    Spacer()
                    Button {
                        startDownload()
                    } label: {
                        Label(downloadTitle, systemImage: "arrow.down.circle.fill").frame(minWidth: 160)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.pink)
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(downloadPlan.links.isEmpty || app.helperURL == nil)
                }
            }
        }
    }

    // MARK: Downloads list

    private var downloads: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Downloads")).font(.title2.weight(.semibold))
                Spacer()
                if app.queue.activeCount > 0 {
                    Button(L("Cancel all")) { app.queue.cancelAll() }.buttonStyle(.link)
                }
                Button(L("Clear Finished")) { app.queue.clearFinished() }
                    .buttonStyle(.link)
                    .disabled(!app.queue.jobs.contains { $0.status.isFinished })
            }
            if app.queue.jobs.isEmpty {
                ContentUnavailableView(L("No downloads yet"), systemImage: "arrow.down.circle",
                                       description: Text(L("Paste a link above, then press Download (⌘↩).")))
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ForEach(app.queue.jobs) { job in
                    JobRow(job: job)
                }
            }
        }
    }

    // MARK: Actions

    private func paste() {
        guard let s = NSPasteboard.general.string(forType: .string) else { return }
        let existing = app.draftLinks.trimmingCharacters(in: .whitespacesAndNewlines)
        app.draftLinks = existing.isEmpty ? s : existing + "\n" + s
    }

    /// The loader only knows links it has seen; links typed in the last
    /// moment (before the debounce fires) are downloaded in full.
    private var downloadPlan: LinkLoader.Plan {
        var p = app.loader.plan
        for link in validLinks where !app.loader.links.contains(link) {
            p.links.append(link)
            p.pending += 1
        }
        return p
    }

    private var downloadTitle: String {
        let p = downloadPlan
        if p.pending == 0, p.trackCount > 0 { return L("Download %lld tracks", p.trackCount) }
        return L("Download")
    }

    private func startDownload() {
        let p = downloadPlan
        guard !p.links.isEmpty else { return }
        app.queue.enqueue(links: p.links, options: app.prefs.download, selections: p.selections, titles: p.titles)
        clearLinks()
    }

    private func clearLinks() {
        app.draftLinks = ""
        app.loader.reset()
    }
}

// MARK: - Output folder

struct OutputFolderRow: View {
    @Binding var options: DownloadOptions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "folder.badge.gearshape")
                    .font(.title2).foregroundStyle(.purple)
                    .frame(width: 40, height: 40)
                    .background(.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Output Folder")).font(.subheadline).foregroundStyle(.secondary)
                    Text(options.displayOutRoot + "/" + options.layout.preview(custom: options.customDirPattern))
                        .font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Picker("", selection: $options.layout) {
                    ForEach(FolderLayout.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: 150)
                Button(L("Choose…"), systemImage: "folder") { choose() }
                Button { options.outRoot = DownloadOptions.defaultOutRoot } label: { Image(systemName: "arrow.counterclockwise") }
                    .help(L("Reset to ~/Music"))
                Button { reveal() } label: { Image(systemName: "arrow.up.forward.square") }
                    .help(L("Open in Finder"))
            }
            if options.layout == .custom {
                TextField(L("Folder pattern, e.g. {album_artist}/{year} - {album}"), text: $options.customDirPattern)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                Text(L("Variables:") + " {artist} {album_artist} {album} {title} {playlist} {year} {genre}")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: options.outRoot)
        panel.prompt = L("Choose")
        if panel.runModal() == .OK, let url = panel.url {
            options.outRoot = url.path
        }
    }

    private func reveal() {
        let url = URL(fileURLWithPath: options.outRoot)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Banners

struct HelperMissingBanner: View {
    @Environment(AppState.self) private var app

    var body: some View {
        Banner(color: .red, symbol: "exclamationmark.octagon.fill",
               title: L("amusic-dl not found"),
               message: L("Run `make build` in helpers/amusic-dl, or set its path in Settings.")) {
            Button(L("Settings")) { app.selection = .settings }
        }
    }
}

struct SignInBanner: View {
    @Environment(AppState.self) private var app

    var body: some View {
        Banner(color: .orange, symbol: "person.crop.circle.badge.exclamationmark",
               title: L("Not signed in to Apple Music"),
               message: L("Track lists and previews work without signing in, but downloading needs an account.")) {
            Button(L("Sign In")) { app.selection = .account }
        }
    }
}
