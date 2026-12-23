import AmusicCore
import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        Form {
            Section(L("Language")) {
                Picker(L("Interface language"), selection: Binding(
                    get: { app.prefs.language ?? .system },
                    set: { app.prefs.language = $0 == .system ? nil : $0 })) {
                    ForEach(AppLanguage.allCases) { Text($0.nativeName).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section(L("Downloads")) {
                OutputFolderRow(options: $app.prefs.download)
                TextField(L("File name"), text: $app.prefs.download.filePattern,
                          prompt: Text("{disc_prefix}{track:02} {title}"))
                    .font(.body.monospaced())
                Text(L("Leave empty for the default. Variables:") + " {artist} {album_artist} {album} {title} {playlist} {year} {genre} {track} {track_total} {disc} {disc_total} {index} {disc_prefix}. " + L("Numbers can be zero-padded, e.g. {track:02}."))
                    .font(.caption).foregroundStyle(.secondary)
                Picker(L("Artwork size"), selection: $app.prefs.download.artworkSize) {
                    Text("600 × 600").tag("600x600")
                    Text("1400 × 1400").tag("1400x1400")
                    Text("3000 × 3000").tag("3000x3000")
                    Text(L("Original")).tag("original")
                }
                Toggle(L("Fail tracks that lack the chosen quality (no automatic fallback)"), isOn: $app.prefs.download.strict)
            }

            Section(L("Performance")) {
                Stepper(value: $app.prefs.download.trackConcurrency, in: 1...8) {
                    LabeledContent(L("Tracks downloaded in parallel per job"), value: "\(app.prefs.download.trackConcurrency)")
                }
                Stepper(value: $app.prefs.jobConcurrency, in: 1...3) {
                    LabeledContent(L("Jobs running at the same time"), value: "\(app.prefs.jobConcurrency)")
                }
                Text(L("Keep this at 1: the SDK recommends a single process writing to the sign-in folder at a time."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(L("Notifications")) {
                Toggle(L("Notify when downloads finish (while amusic is in the background)"), isOn: $app.prefs.notifyOnFinish)
            }

            Section(L("Advanced")) {
                TextField(L("amusic-dl path"), text: $app.prefs.helperPath, prompt: Text(L("Automatic")))
                    .font(.body.monospaced())
                LabeledContent(L("In use")) {
                    if let url = app.helperURL {
                        Text(Fmt.home(url.path)).font(.caption.monospaced()).textSelection(.enabled)
                    } else {
                        Text(L("Not found")).foregroundStyle(.red)
                    }
                }
                HStack {
                    Button(L("Open Data Folder")) {
                        try? FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(AppPaths.support)
                    }
                    Button(L("Find Helper Again")) { app.applyPrefs() }
                }
            }

            Section(L("About")) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(AppInfo.name).font(.title2.weight(.semibold))
                        Text(L("Version %@", AppInfo.version)).foregroundStyle(.secondary)
                        Text(L("Author: %@", AppInfo.author))
                        Text(L("License: %@", AppInfo.license)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L("Settings"))
    }
}
