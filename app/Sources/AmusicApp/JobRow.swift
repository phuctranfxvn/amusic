import AmusicCore
import AppKit
import SwiftUI

struct JobRow: View {
    @Environment(AppState.self) private var app
    let job: DownloadJob
    @ViewState private var showTracks = false
    @ViewState private var showConsole = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    statusIcon
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(job.title).font(.headline).lineLimit(1).truncationMode(.tail)
                            Badge(text: job.options.quality.label, color: .purple)
                            Badge(text: job.status.label, color: job.status.color)
                        }
                        Text(subtitle).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    actions
                }

                ProgressView(value: job.fraction)
                    .tint(job.status.color)

                HStack {
                    Text(footerText).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    if job.totalTracks > 0 || !job.tracks.isEmpty {
                        Text(L("%lld/%lld tracks", job.saved + job.skipped, max(job.totalTracks, job.tracks.count)))
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                }

                HStack(spacing: 16) {
                    toggle(L("Tracks (%lld)", job.tracks.count), symbol: "chevron.right", rotated: showTracks) { showTracks.toggle() }
                    toggle(L("Live Console (%lld)", job.console.count), symbol: "terminal", rotated: false) { showConsole.toggle() }
                    Spacer()
                    if let started = job.started {
                        Text(started, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.tertiary)
                    }
                }

                if showTracks { TrackList(tracks: job.tracks, artwork: job.artworkURL) }
                if showConsole { ConsoleView(lines: job.console) }
            }
        }
    }

    private var statusIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(job.status.color.opacity(0.14))
            if job.status == .running {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: job.status.symbol).font(.headline).foregroundStyle(job.status.color)
            }
        }
        .frame(width: 40, height: 40)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 6) {
            if job.needsSignIn {
                Button(L("Sign In")) { app.selection = .account }.controlSize(.small)
            }
            if job.status.isFinished && job.status != .completed {
                Button(L("Retry"), systemImage: "arrow.clockwise") { app.queue.retry(job) }.controlSize(.small)
            }
            if let dir = job.outDir, FileManager.default.fileExists(atPath: dir) {
                Button(L("Finder"), systemImage: "folder") { NSWorkspace.shared.open(URL(fileURLWithPath: dir)) }
                    .controlSize(.small)
            }
            if !job.status.isFinished {
                Button(L("Cancel"), systemImage: "stop.circle") { app.queue.cancel(job) }.controlSize(.small)
            } else {
                Button { app.queue.remove(job) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help(L("Remove from the list (files are kept)"))
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        parts.append(job.outDir.map(Fmt.home) ?? job.link)
        if job.bytes > 0 { parts.append(Fmt.bytes(job.bytes)) }
        return parts.joined(separator: " · ")
    }

    private var footerText: String {
        switch job.status {
        case .queued: L("Waiting for its turn…")
        case .running:
            if let t = job.tracks.first(where: { $0.status == .downloading }) {
                L("Downloading: %@", t.title) + (t.total > 0 ? " · \(Fmt.bytes(t.bytes)) / \(Fmt.bytes(t.total))" : "")
            } else { L("Reading track info…") }
        case .completed, .completedWithErrors:
            L("Saved to %@", Fmt.home(job.outDir ?? job.options.outRoot))
                + (job.skipped > 0 ? " · " + L("%lld already saved", job.skipped) : "")
                + (job.failed > 0 ? " · " + L("%lld failed", job.failed) : "")
                + (job.warnings > 0 ? " · " + L("%lld warnings", job.warnings) : "")
        case .failed: job.errorMessage ?? L("Failed")
        case .cancelled: L("Cancelled") + (job.saved > 0 ? " · " + L("%lld saved", job.saved) : "")
        }
    }

    private func toggle(_ title: String, symbol: String, rotated: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).imageScale(.small).rotationEffect(.degrees(rotated ? 90 : 0))
                Text(title)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct TrackList: View {
    let tracks: [TrackState]
    var artwork: URL?

    private var queue: [PreviewPlayer.Item] { tracks.compactMap { PreviewPlayer.Item($0, artwork: artwork) } }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(tracks) { t in
                HStack(spacing: 10) {
                    Text("\(t.index)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 26, alignment: .trailing)
                    trackIcon(t).frame(width: 16)
                    PreviewButton(item: PreviewPlayer.Item(t, artwork: artwork), queue: queue)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.title).lineLimit(1)
                        if !t.artist.isEmpty { Text(t.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer()
                    Text(detail(t)).font(.caption.monospacedDigit()).foregroundStyle(t.status == .failed ? .red : .secondary)
                        .lineLimit(1).truncationMode(.tail)
                        .help(t.message ?? "")
                    Text(Fmt.duration(ms: t.durationMS)).font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 40, alignment: .trailing)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 6)
                Divider().opacity(0.5)
            }
        }
        .padding(6)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func trackIcon(_ t: TrackState) -> some View {
        switch t.status {
        case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .downloading: ProgressView(value: t.fraction).progressViewStyle(.circular).controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .skipped: Image(systemName: "arrow.uturn.right.circle").foregroundStyle(.secondary)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    private func detail(_ t: TrackState) -> String {
        switch t.status {
        case .pending: return ""
        case .downloading: return t.total > 0 ? "\(Int(t.fraction * 100))%" : Fmt.bytes(t.bytes)
        case .done:
            var s = [t.formatDescription, t.bytes > 0 ? Fmt.bytes(t.bytes) : nil].compactMap { $0 }.joined(separator: " · ")
            if let f = t.fallback, !f.isEmpty { s += " · " + L("fallback") }
            return s
        case .skipped, .failed: return t.message ?? ""
        }
    }
}

struct ConsoleView: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(lines.suffix(400).joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(height: 180)
                .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.green.opacity(0.9))
                .onAppear { proxy.scrollTo("end") }
                .onChange(of: lines.count) { proxy.scrollTo("end") }
            }
            Button(L("Copy log"), systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
            }
            .controlSize(.small)
            .buttonStyle(.borderless)
        }
    }
}
