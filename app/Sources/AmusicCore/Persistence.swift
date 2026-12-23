import Foundation

/// ~/Library/Application Support/amusic, shared with amusic-dl's state dir.
public enum AppPaths {
    public static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "amusic", directoryHint: .isDirectory)
    }

    public static var history: URL { support.appending(path: "history.json") }
    public static var preferences: URL { support.appending(path: "preferences.json") }
}

/// Small JSON-file persistence. Writes are atomic.
public enum JSONFile {
    public static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: data)
    }

    public static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(value).write(to: url, options: .atomic)
    }
}

/// App-wide settings, persisted as JSON.
public struct Preferences: Codable, Sendable, Equatable {
    /// Defaults for the Download screen; it saves the last-used choices back here.
    public var download = DownloadOptions()
    /// Jobs (links) downloaded at the same time. The SDK wants one writer per
    /// state dir, so 1 is the safe default.
    public var jobConcurrency = 1
    /// Explicit helper path; empty means auto-detect.
    public var helperPath = ""
    public var notifyOnFinish = true
    /// nil follows the system language. Optional so older preference files still decode.
    public var language: AppLanguage?

    public init() {}

    public static func load() -> Preferences {
        JSONFile.load(Preferences.self, from: AppPaths.preferences) ?? Preferences()
    }

    public func save() {
        try? JSONFile.save(self, to: AppPaths.preferences)
    }
}

/// A finished job as kept in History. Track paths are kept for the later
/// "Copy to iPod" feature.
public struct HistoryEntry: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var link: String
    public var kind: String
    public var title: String
    public var artist: String?
    public var quality: AudioQuality
    public var outDir: String
    public var status: JobStatus
    public var saved: Int
    public var skipped: Int
    public var failed: Int
    public var bytes: Int64
    public var started: Date
    public var finished: Date
    public var files: [String]
    public var message: String?
}

/// Persistent History list, newest first.
@MainActor
@Observable
public final class HistoryStore {
    public private(set) var entries: [HistoryEntry] = []
    private let url: URL

    public init(url: URL = AppPaths.history) {
        self.url = url
        entries = JSONFile.load([HistoryEntry].self, from: url) ?? []
    }

    public func add(_ e: HistoryEntry) {
        entries.removeAll { $0.id == e.id }
        entries.insert(e, at: 0)
        if entries.count > 1000 { entries.removeLast(entries.count - 1000) }
        persist()
    }

    public func remove(ids: Set<UUID>) {
        entries.removeAll { ids.contains($0.id) }
        persist()
    }

    public func clear() {
        entries.removeAll()
        persist()
    }

    private func persist() {
        try? JSONFile.save(entries, to: url)
    }
}
