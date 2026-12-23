import AmusicCore
import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        } detail: {
            Group {
                switch app.selection ?? .download {
                case .download: DownloadView()
                case .history: HistoryView()
                case .account: AccountView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .safeAreaInset(edge: .bottom, spacing: 0) { NowPlayingBar() }
        }
    }
}

struct Sidebar: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        List(selection: $app.selection) {
            Section("Apple Music Downloader") {
                row(.download, badge: app.queue.activeCount)
                row(.history, badge: app.history.entries.count)
                row(.account)
            }
            Section(L("App")) {
                row(.settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top) { header }
        .safeAreaInset(edge: .bottom) { footer }
    }

    /// `.tag` must be the outermost modifier: List(selection:) ignores tags
    /// hidden under other modifiers such as `.badge`.
    private func row(_ item: SidebarItem, badge: Int = 0) -> some View {
        Label(item.title, systemImage: item.symbol)
            .badge(badge)
            .tag(item)
    }

    private var header: some View {
        HStack(spacing: 10) {
            AppMark(size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text("amusic").font(.headline)
                Text(L("Apple Music downloader")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: app.prefs.download.outRoot))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label(L("Output"), systemImage: "folder.fill").font(.caption.weight(.semibold))
                    Text(app.prefs.download.displayOutRoot)
                        .font(.caption.monospaced())
                    Text("/" + app.prefs.download.layout.preview(custom: app.prefs.download.customDirPattern))
                        .font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .help(L("Open the output folder in Finder"))

            Button { app.selection = .account } label: {
                SessionBadge(session: app.account.session)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
    }
}

struct SessionBadge: View {
    let session: AccountModel.Session

    var body: some View {
        let (color, title, detail) = describe
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.semibold))
                if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .padding(10)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.25)))
    }

    private var describe: (Color, String, String?) {
        switch session {
        case .unknown, .checking: (.gray, L("Checking…"), nil)
        case .signedOut: (.orange, L("Not signed in"), L("Click to sign in to Apple Music"))
        case .signedIn(let a, let verified):
            (verified == false ? .orange : .green, L("Session Active · %@", a.region.uppercased()), a.name)
        case .error(let m): (.red, L("Session error"), m)
        }
    }
}

struct AppMark: View {
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 1, green: 0.27, blue: 0.4), Color(red: 0.75, green: 0.2, blue: 0.95)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: "waveform").font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(.white))
    }
}
