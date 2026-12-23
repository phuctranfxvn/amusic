import AmusicCore
import SwiftUI

/// Track lists of the pasted links, shown inline under the link box. Every
/// track starts checked; unchecked tracks are not downloaded.
struct LinkTracksView: View {
    let loader: LinkLoader

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(loader.links, id: \.self) { link in
                LinkSection(loader: loader, link: link)
            }
        }
    }
}

private struct LinkSection: View {
    @Environment(PreviewPlayer.self) private var player
    let loader: LinkLoader
    let link: String
    @ViewState private var showAll = false

    /// Long playlists are folded after this many rows.
    private let foldAfter = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch loader.states[link] {
            case .loaded(let r)?:
                header(r)
                Divider()
                rows(r)
            case .failed(let message)?:
                failed(message)
            case .loading?, nil:
                loading
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
    }

    // MARK: States

    private var loading: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(L("Loading track list…")).foregroundStyle(.secondary)
            Text(link).font(.caption.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func failed(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(message).lineLimit(2)
                Text(link).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button(L("Retry")) { loader.reload(link) }.controlSize(.small)
        }
        .padding(14)
    }

    // MARK: Loaded

    private func header(_ r: HelperEvent.Resolved) -> some View {
        let count = loader.selected[link]?.count ?? 0
        return HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { loader.allSelected(link) }, set: { loader.setAll(link, $0) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help(loader.allSelected(link) ? L("Deselect all") : L("Select all"))
            AsyncImage(url: r.artwork(size: 160)) { $0.resizable() } placeholder: { Color.secondary.opacity(0.15) }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.headline).lineLimit(1)
                Text([kindLabel(r.kind), r.artist, L("%lld/%lld tracks selected", count, r.tracks.count)]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(count == 0 ? Color.orange : Color.secondary)
            }
            Spacer()
            if let first = queue(r).first {
                Button(L("Preview"), systemImage: "play.fill") { player.play(first, queue: queue(r)) }
                    .controlSize(.small)
                    .help(L("Play the preview clips one after another"))
            }
        }
        .padding(12)
    }

    @ViewBuilder private func rows(_ r: HelperEvent.Resolved) -> some View {
        let visible = showAll ? r.tracks : Array(r.tracks.prefix(foldAfter))
        VStack(spacing: 0) {
            ForEach(visible) { t in
                row(t, r)
                if t.id != visible.last?.id { Divider().padding(.leading, 40) }
            }
        }
        .padding(.vertical, 4)
        if r.tracks.count > foldAfter {
            Divider()
            Button(showAll ? L("Show less") : L("Show %lld more tracks", r.tracks.count - foldAfter)) { showAll.toggle() }
                .buttonStyle(.link)
                .padding(10)
                .frame(maxWidth: .infinity)
        }
    }

    private func row(_ t: HelperEvent.Track, _ r: HelperEvent.Resolved) -> some View {
        let on = loader.isSelected(link, t.id)
        return HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { on }, set: { _ in loader.toggle(link, t.id) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
            PreviewButton(item: PreviewPlayer.Item(t, artwork: r.artwork(size: 120)), queue: queue(r))
            Button { loader.toggle(link, t.id) } label: {
                HStack(spacing: 10) {
                    Text("\(r.kind == "playlist" ? t.index : (t.number ?? t.index))")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.title).lineLimit(1)
                            .foregroundStyle(player.isCurrent(t.id) ? Color.pink : Color.primary)
                        let sub = [t.artist, r.kind == "playlist" ? t.album : nil].compactMap { $0 }.joined(separator: " · ")
                        if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(t.qualities ?? [], id: \.self) { q in
                            Text(AudioQuality(rawValue: q)?.label ?? q)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                    Text(Fmt.duration(ms: t.durationMS))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .opacity(on ? 1 : 0.45)
    }

    private func queue(_ r: HelperEvent.Resolved) -> [PreviewPlayer.Item] {
        r.tracks.compactMap { PreviewPlayer.Item($0, artwork: r.artwork(size: 120)) }
    }

    private func kindLabel(_ k: String) -> String {
        switch k {
        case "album": L("Album")
        case "playlist": L("Playlist")
        case "song": L("Song")
        default: k.capitalized
        }
    }
}
