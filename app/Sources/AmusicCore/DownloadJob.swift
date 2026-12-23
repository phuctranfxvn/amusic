import Foundation

public enum JobStatus: String, Codable, Sendable {
    case queued, running, completed, completedWithErrors, failed, cancelled

    public var isFinished: Bool {
        switch self {
        case .queued, .running: false
        default: true
        }
    }

    public var label: String {
        switch self {
        case .queued: L("Queued")
        case .running: L("Downloading")
        case .completed: L("Completed")
        case .completedWithErrors: L("With errors")
        case .failed: L("Failed")
        case .cancelled: L("Cancelled")
        }
    }
}

public enum TrackStatus: String, Sendable {
    case pending, downloading, done, skipped, failed
}

public struct TrackState: Identifiable, Sendable, Equatable {
    public var id: String
    public var index: Int
    public var title: String
    public var artist: String
    public var durationMS: Int?
    public var previewURL: URL?
    public var status: TrackStatus = .pending
    public var bytes: Int64 = 0
    public var total: Int64 = 0
    public var path: String?
    public var quality: String?
    public var codec: String?
    public var sampleRate: Int?
    public var bitDepth: Int?
    public var fallback: String?
    public var message: String?

    /// 0...1 for this track.
    public var fraction: Double {
        switch status {
        case .done, .skipped: 1
        case .downloading where total > 0: min(Double(bytes) / Double(total), 1)
        default: 0
        }
    }

    /// e.g. "ALAC 24-bit/48 kHz".
    public var formatDescription: String? {
        guard let codec else { return quality }
        var s = codec.uppercased()
        if let bitDepth, let sampleRate, bitDepth > 0, sampleRate > 0 {
            s += " \(bitDepth)-bit/\(Self.khz(sampleRate))"
        }
        return s
    }

    static func khz(_ hz: Int) -> String {
        hz % 1000 == 0 ? "\(hz / 1000) kHz" : String(format: "%.1f kHz", Double(hz) / 1000)
    }
}

/// One link being downloaded. All mutation happens on the main actor through `apply`.
@MainActor
@Observable
public final class DownloadJob: Identifiable {
    public let id = UUID()
    public let link: String
    public let options: DownloadOptions
    public let selectedTracks: [String]?

    public internal(set) var status: JobStatus = .queued
    public internal(set) var kind = ""
    public internal(set) var title: String
    public internal(set) var artist: String?
    public internal(set) var artworkURL: URL?
    public internal(set) var outDir: String?
    public internal(set) var tracks: [TrackState] = []
    public internal(set) var totalTracks = 0
    public internal(set) var saved = 0
    public internal(set) var skipped = 0
    public internal(set) var failed = 0
    public internal(set) var bytes: Int64 = 0
    public internal(set) var m3u8: String?
    public internal(set) var errorCode: String?
    public internal(set) var errorMessage: String?
    public internal(set) var warnings = 0
    public internal(set) var console: [String] = []
    public internal(set) var started: Date?
    public internal(set) var finished: Date?

    static let consoleLimit = 2000

    public init(link: String, options: DownloadOptions, selectedTracks: [String]? = nil, title: String? = nil) {
        self.link = link
        self.options = options
        self.selectedTracks = selectedTracks
        self.title = title ?? link
    }

    public var finishedTracks: Int { tracks.filter { $0.status == .done || $0.status == .skipped || $0.status == .failed }.count }

    /// Whole-job progress 0...1, weighting tracks equally.
    public var fraction: Double {
        guard !tracks.isEmpty else { return status.isFinished && status != .failed ? 1 : 0 }
        return tracks.map(\.fraction).reduce(0, +) / Double(tracks.count)
    }

    public var needsSignIn: Bool { errorCode == "not_signed_in" || errorCode == "auth" }

    public var savedFiles: [String] { tracks.compactMap { $0.status == .done || $0.status == .skipped ? $0.path : nil } }

    func log(_ line: String) {
        console.append(line)
        if console.count > Self.consoleLimit { console.removeFirst(console.count - Self.consoleLimit) }
    }

    func markStarted() {
        status = .running
        started = .now
        errorCode = nil
        errorMessage = nil
    }

    /// Applies one helper event.
    public func apply(_ ev: HelperEvent) {
        switch ev {
        case .resolved(let r):
            kind = r.kind
            title = r.title
            artist = r.artist
            artworkURL = r.artwork(size: 200)
            let keep = selectedTracks.map(Set.init)
            tracks = r.tracks
                .filter { keep?.contains($0.id) ?? true }
                .map { TrackState(id: $0.id, index: $0.index, title: $0.title, artist: $0.artist,
                                  durationMS: $0.durationMS, previewURL: $0.previewURL) }
        case .jobStart(let s):
            kind = s.kind
            title = s.title
            totalTracks = s.totalTracks
            outDir = s.outDir
        case .trackStart(let id, _, _):
            update(id) { $0.status = .downloading }
        case .progress(let id, let b, let t):
            update(id) { $0.status = .downloading; $0.bytes = b; $0.total = t }
        case .trackDone(let d):
            update(d.trackID) {
                $0.status = .done; $0.path = d.path; $0.bytes = d.size; $0.total = d.size
                $0.quality = d.quality; $0.codec = d.codec; $0.sampleRate = d.sampleRate
                $0.bitDepth = d.bitDepth; $0.fallback = d.fallback
            }
            saved += 1
            bytes += d.size
        case .trackSkip(let id, let path, let reason):
            update(id) { $0.status = .skipped; $0.path = path; $0.message = reason == "exists" ? L("Already saved, skipped") : reason }
            skipped += 1
        case .trackError(let id, let code, let message, _):
            update(id) { $0.status = .failed; $0.message = "\(code): \(message)" }
            failed += 1
        case .warning(_, let message):
            warnings += 1
            log("warning: \(message)")
        case .jobDone(let d):
            saved = d.saved; skipped = d.skipped; failed = d.failed; bytes = d.bytes
            outDir = d.outDir
            m3u8 = d.m3u8
        case .error(let code, let message):
            errorCode = code
            errorMessage = message
        default:
            break
        }
    }

    /// Final state from the helper's exit status.
    public func finish(status code: Int32) {
        finished = .now
        // Tracks still marked as running did not complete.
        for i in tracks.indices where tracks[i].status == .downloading { tracks[i].status = .pending }
        switch code {
        case HelperExit.ok:
            status = failed > 0 ? .completedWithErrors : .completed
        case HelperExit.cancelled:
            status = .cancelled
        default:
            status = .failed
            if errorMessage == nil { errorMessage = L("amusic-dl exited with code %lld", Int(code)) }
        }
    }

    func failToStart(_ error: Error) {
        status = .failed
        finished = .now
        errorCode = "launch"
        errorMessage = error.localizedDescription
    }

    private func update(_ id: String, _ body: (inout TrackState) -> Void) {
        if let i = tracks.firstIndex(where: { $0.id == id }) {
            body(&tracks[i])
        } else {
            var t = TrackState(id: id, index: tracks.count + 1, title: id, artist: "")
            body(&t)
            tracks.append(t)
        }
    }

    public func historyEntry() -> HistoryEntry {
        HistoryEntry(id: id, link: link, kind: kind, title: title, artist: artist, quality: options.quality,
                     outDir: outDir ?? options.outRoot, status: status, saved: saved, skipped: skipped,
                     failed: failed, bytes: bytes, started: started ?? .now, finished: finished ?? .now,
                     files: savedFiles, message: errorMessage)
    }
}
