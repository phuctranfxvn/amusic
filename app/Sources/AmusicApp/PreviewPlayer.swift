import AVFoundation
import AmusicCore
import SwiftUI

/// Plays Apple's 30–90 s preview clips so tracks can be heard before downloading.
/// No sign-in needed. Advances through `queue` like an album preview.
@MainActor
@Observable
final class PreviewPlayer {
    struct Item: Equatable, Identifiable {
        var id: String
        var title: String
        var artist: String
        var url: URL
        var artwork: URL?
    }

    private(set) var current: Item?
    private(set) var isPlaying = false
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    private(set) var error: String?
    private(set) var queue: [Item] = []

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var itemObservers: [NSObjectProtocol] = []

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.elapsed = time.seconds.isFinite ? time.seconds : 0
                if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
            }
        }
    }

    var fraction: Double { duration > 0 ? min(elapsed / duration, 1) : 0 }

    func isCurrent(_ id: String) -> Bool { current?.id == id }

    /// Plays `item`, or pauses/resumes it if it is already loaded. `queue` is
    /// the list to continue with when the clip ends.
    func toggle(_ item: Item, queue: [Item] = []) {
        if current?.id == item.id {
            isPlaying ? pause() : resume()
        } else {
            play(item, queue: queue)
        }
    }

    func play(_ item: Item, queue: [Item] = []) {
        if !queue.isEmpty { self.queue = queue }
        error = nil
        current = item
        elapsed = 0
        duration = 30
        let playerItem = AVPlayerItem(url: item.url)
        observe(playerItem)
        player.replaceCurrentItem(with: playerItem)
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func resume() {
        guard current != nil else { return }
        if duration > 0, elapsed >= duration - 0.2 { player.seek(to: .zero) }
        player.play()
        isPlaying = true
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        current = nil
        isPlaying = false
        elapsed = 0
        queue = []
    }

    func seek(to fraction: Double) {
        guard duration > 0 else { return }
        player.seek(to: CMTime(seconds: fraction * duration, preferredTimescale: 600))
    }

    var hasNext: Bool { nextItem(offset: 1) != nil }
    var hasPrevious: Bool { nextItem(offset: -1) != nil }

    func next() { if let n = nextItem(offset: 1) { play(n) } }
    func previous() {
        if elapsed > 3 { seek(to: 0); return }
        if let p = nextItem(offset: -1) { play(p) }
    }

    private func nextItem(offset: Int) -> Item? {
        guard let current, let i = queue.firstIndex(where: { $0.id == current.id }) else { return nil }
        let j = i + offset
        return queue.indices.contains(j) ? queue[j] : nil
    }

    private func observe(_ item: AVPlayerItem) {
        itemObservers.forEach(NotificationCenter.default.removeObserver)
        let nc = NotificationCenter.default
        itemObservers = [
            nc.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.hasNext { self.next() } else { self.isPlaying = false }
                }
            },
            nc.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
                let message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
                MainActor.assumeIsolated {
                    self?.error = message ?? L("Could not play the preview")
                    self?.isPlaying = false
                }
            },
        ]
    }
}

extension PreviewPlayer.Item {
    init?(_ t: HelperEvent.Track, artwork: URL?) {
        guard let url = t.previewURL else { return nil }
        self.init(id: t.id, title: t.title, artist: t.artist, url: url, artwork: artwork)
    }

    init?(_ t: TrackState, artwork: URL?) {
        guard let url = t.previewURL else { return nil }
        self.init(id: t.id, title: t.title, artist: t.artist, url: url, artwork: artwork)
    }
}

/// Round play/pause button with a progress ring for one track's preview.
struct PreviewButton: View {
    @Environment(PreviewPlayer.self) private var player
    let item: PreviewPlayer.Item?
    var queue: [PreviewPlayer.Item] = []

    var body: some View {
        let active = item.map { player.isCurrent($0.id) } ?? false
        Button {
            if let item { player.toggle(item, queue: queue) }
        } label: {
            ZStack {
                Circle().strokeBorder(.quaternary, lineWidth: 2)
                if active {
                    Circle().trim(from: 0, to: player.fraction)
                        .stroke(Color.pink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: active && player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(active ? Color.pink : Color.secondary)
            }
            .frame(width: 24, height: 24)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(item == nil)
        .opacity(item == nil ? 0.3 : 1)
        .help(item == nil ? L("No preview for this track") : L("Play preview (30–90 s)"))
    }
}

/// Mini player shown while a preview is loaded.
struct NowPlayingBar: View {
    @Environment(PreviewPlayer.self) private var player

    var body: some View {
        if let item = player.current {
            HStack(spacing: 12) {
                AsyncImage(url: item.artwork) { $0.resizable() } placeholder: {
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                }
                .frame(width: 40, height: 40)
                .background(.quaternary)
                .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(player.error ?? "\(item.artist) · " + L("Preview"))
                        .font(.caption).foregroundStyle(player.error == nil ? Color.secondary : Color.red).lineLimit(1)
                }
                .frame(minWidth: 140, maxWidth: 240, alignment: .leading)

                HStack(spacing: 14) {
                    Button { player.previous() } label: { Image(systemName: "backward.fill") }
                        .disabled(!player.hasPrevious && player.elapsed < 3)
                    Button { player.isPlaying ? player.pause() : player.resume() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                    }
                    Button { player.next() } label: { Image(systemName: "forward.fill") }
                        .disabled(!player.hasNext)
                }
                .buttonStyle(.borderless)

                Text(time(player.elapsed)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Slider(value: Binding(get: { player.fraction }, set: { player.seek(to: $0) }))
                    .controlSize(.small)
                Text(time(player.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)

                Button { player.stop() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(L("Stop preview"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private func time(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
