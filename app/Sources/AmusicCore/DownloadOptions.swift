import Foundation

public enum AudioQuality: String, Codable, CaseIterable, Sendable, Identifiable {
    case alac, hires, atmos, ec3, aac, auto

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .alac: "ALAC"
        case .hires: "Hi-Res"
        case .atmos: "Atmos"
        case .ec3: "E-AC-3"
        case .aac: "AAC"
        case .auto: "Auto"
        }
    }

    public var detail: String {
        switch self {
        case .alac: L("Lossless ALAC, up to 24-bit/48 kHz")
        case .hires: L("Hi-Res Lossless, up to 24-bit/192 kHz")
        case .atmos: "Dolby Atmos (E-AC-3 JOC)"
        case .ec3: "Dolby Digital Plus (E-AC-3)"
        case .aac: "256 kbps AAC"
        case .auto: L("Best quality each track offers")
        }
    }

    public var symbol: String {
        switch self {
        case .alac: "waveform"
        case .hires: "hifispeaker"
        case .atmos: "spatial.audio"   // falls back gracefully if missing
        case .ec3: "speaker.wave.3"
        case .aac: "music.note"
        case .auto: "sparkles"
        }
    }
}

/// Where files go, relative to the output root.
public enum FolderLayout: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Artist/Album for albums and songs, one folder per playlist.
    case automatic
    case album
    case artist
    case custom

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .automatic: L("Artist / Album")
        case .album: L("Album")
        case .artist: L("Artist")
        case .custom: L("Custom")
        }
    }

    /// Value for --dir-pattern; nil keeps the helper's per-kind default.
    public func dirPattern(custom: String) -> String? {
        switch self {
        case .automatic: nil
        case .album: "{album}"
        case .artist: "{album_artist}"
        case .custom: custom.isEmpty ? nil : custom
        }
    }

    public func preview(custom: String) -> String {
        switch self {
        case .automatic: "<Artist>/<Album>"
        case .album: "<Album>"
        case .artist: "<Artist>"
        case .custom: custom.isEmpty ? "<Artist>/<Album>" : custom
        }
    }
}

/// Everything the user picks on the Download screen.
public struct DownloadOptions: Codable, Sendable, Equatable {
    public var outRoot: String
    public var layout: FolderLayout = .automatic
    public var customDirPattern: String = ""
    public var filePattern: String = ""
    public var quality: AudioQuality = .aac
    public var strict: Bool = false
    public var lyrics: Bool = true
    public var artwork: Bool = true
    public var sidecars: Bool = false
    public var m3u8: Bool = false
    public var overwrite: Bool = false
    public var trackConcurrency: Int = 3
    public var artworkSize: String = "1400x1400"

    public static var defaultOutRoot: String {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Music").path
    }

    public init(outRoot: String = DownloadOptions.defaultOutRoot) {
        self.outRoot = outRoot
    }

    /// Arguments for `amusic-dl download <link> ...`.
    public func arguments(link: String, tracks: [String]? = nil) -> [String] {
        var a = ["download", link,
                 "--quality", quality.rawValue,
                 "--out-root", (outRoot as NSString).expandingTildeInPath,
                 "--concurrency", String(min(max(trackConcurrency, 1), 8)),
                 "--artwork-size", artworkSize]
        if let dir = layout.dirPattern(custom: customDirPattern) { a += ["--dir-pattern", dir] }
        if !filePattern.isEmpty { a += ["--file-pattern", filePattern] }
        if strict { a.append("--strict") }
        if lyrics { a.append("--lyrics") }
        if artwork { a.append("--artwork") }
        if sidecars { a.append("--sidecars") }
        if m3u8 { a.append("--m3u8") }
        if overwrite { a.append("--overwrite") }
        if let tracks, !tracks.isEmpty { a += ["--tracks", tracks.joined(separator: ",")] }
        return a
    }

    /// Tidy display form of the output folder, with ~ for the home directory.
    public var displayOutRoot: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return outRoot.hasPrefix(home) ? "~" + outRoot.dropFirst(home.count) : outRoot
    }
}

/// Splits pasted text into links: one per line, also splitting on spaces, and
/// dropping duplicates while keeping order.
public func parseLinks(_ text: String) -> [String] {
    var seen = Set<String>(), out: [String] = []
    for token in text.split(whereSeparator: { $0.isWhitespace || $0 == "," }) {
        let s = String(token).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, seen.insert(s).inserted else { continue }
        out.append(s)
    }
    return out
}

/// Cheap client-side check so obviously wrong lines are flagged before the helper runs.
public func looksLikeAppleMusicLink(_ s: String) -> Bool {
    if s.allSatisfy(\.isNumber) { return true }
    guard let u = URL(string: s), let host = u.host?.lowercased() else { return false }
    return host == "music.apple.com" || host.hasSuffix(".music.apple.com")
}
