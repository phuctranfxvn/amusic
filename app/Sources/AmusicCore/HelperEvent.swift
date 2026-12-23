import Foundation

/// One JSON line printed by `amusic-dl` on stdout. See helpers/amusic-dl/README.md.
public enum HelperEvent: Sendable, Equatable {
    case resolved(Resolved)
    case jobStart(JobStart)
    case trackStart(trackID: String, index: Int, title: String)
    case progress(trackID: String, bytes: Int64, total: Int64)
    case trackDone(TrackDone)
    case trackSkip(trackID: String, path: String?, reason: String)
    case trackError(trackID: String, code: String, message: String, retryable: Bool)
    case warning(trackID: String?, message: String)
    case jobDone(JobDone)
    case needs2FA
    case loggedIn(AccountInfo?)
    case loggedOut(accountID: String)
    case account(AccountStatus)
    case error(code: String, message: String)
    case unknown(type: String)

    public struct Track: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var index: Int
        public var title: String
        public var artist: String
        public var album: String?
        public var albumID: String?
        public var durationMS: Int?
        public var disc: Int?
        public var number: Int?
        public var qualities: [String]?
        /// Apple's public 30–90 s preview clip, playable without signing in.
        public var previewURL: URL?

        enum CodingKeys: String, CodingKey {
            case id, index, title, artist, album, disc, number, qualities
            case albumID = "album_id", durationMS = "duration_ms", previewURL = "preview_url"
        }

        public init(id: String, index: Int, title: String, artist: String, album: String? = nil,
                    albumID: String? = nil, durationMS: Int? = nil, disc: Int? = nil,
                    number: Int? = nil, qualities: [String]? = nil, previewURL: URL? = nil) {
            self.id = id; self.index = index; self.title = title; self.artist = artist
            self.album = album; self.albumID = albumID; self.durationMS = durationMS
            self.disc = disc; self.number = number; self.qualities = qualities
            self.previewURL = previewURL
        }
    }

    public struct Resolved: Codable, Sendable, Equatable {
        public var kind: String
        public var id: String
        public var storefront: String
        public var title: String
        public var artist: String?
        public var artworkURL: String?
        public var tracks: [Track]

        enum CodingKeys: String, CodingKey {
            case kind, id, storefront, title, artist, tracks
            case artworkURL = "artwork_url"
        }

        /// Artwork URL with Apple's `{w}x{h}` template filled in.
        public func artwork(size: Int) -> URL? {
            guard let artworkURL else { return nil }
            let s = artworkURL.replacingOccurrences(of: "{w}", with: "\(size)")
                .replacingOccurrences(of: "{h}", with: "\(size)")
                .replacingOccurrences(of: "{f}", with: "jpg")
            return URL(string: s)
        }
    }

    public struct JobStart: Codable, Sendable, Equatable {
        public var kind: String
        public var title: String
        public var totalTracks: Int
        public var outDir: String
        enum CodingKeys: String, CodingKey {
            case kind, title
            case totalTracks = "total_tracks", outDir = "out_dir"
        }
    }

    public struct TrackDone: Codable, Sendable, Equatable {
        public var trackID: String
        public var path: String
        public var size: Int64
        public var quality: String?
        public var codec: String?
        public var sampleRate: Int?
        public var bitDepth: Int?
        public var fallback: String?
        enum CodingKeys: String, CodingKey {
            case path, size, quality, codec, fallback
            case trackID = "track_id", sampleRate = "sample_rate", bitDepth = "bit_depth"
        }
    }

    public struct JobDone: Codable, Sendable, Equatable {
        public var saved: Int
        public var skipped: Int
        public var failed: Int
        public var bytes: Int64
        public var outDir: String
        public var m3u8: String?
        enum CodingKeys: String, CodingKey {
            case saved, skipped, failed, bytes, m3u8
            case outDir = "out_dir"
        }
    }

    public struct AccountInfo: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var region: String
        public var ready: Bool
        public var locked: Bool?
        public var isDefault: Bool?
        enum CodingKeys: String, CodingKey {
            case id, name, region, ready, locked
            case isDefault = "default"
        }
    }

    public struct AccountStatus: Codable, Sendable, Equatable {
        public struct Check: Codable, Sendable, Equatable {
            public var ok: Bool
            public var accountID: String?
            public var region: String?
            public var latencyMS: Int?
            public var code: String?
            public var message: String?
            enum CodingKeys: String, CodingKey {
                case ok, region, code, message
                case accountID = "account_id", latencyMS = "latency_ms"
            }
        }
        public var accounts: [AccountInfo]
        public var check: Check?
    }
}

extension HelperEvent {
    private struct Envelope: Decodable { var type: String }

    private struct Fields: Decodable {
        var trackID: String?
        var index: Int?
        var title: String?
        var bytes: Int64?
        var total: Int64?
        var path: String?
        var reason: String?
        var code: String?
        var message: String?
        var retryable: Bool?
        var account: AccountInfo?
        var accountIDField: String?
        enum CodingKeys: String, CodingKey {
            case index, title, bytes, total, path, reason, code, message, retryable, account
            case trackID = "track_id", accountIDField = "account_id"
        }
    }

    /// Decodes one stdout line. Returns nil for lines that are not JSON objects.
    public static func decode(_ line: String) -> HelperEvent? {
        let data = Data(line.utf8)
        let dec = JSONDecoder()
        guard let env = try? dec.decode(Envelope.self, from: data) else { return nil }
        do {
            switch env.type {
            case "resolved": return .resolved(try dec.decode(Resolved.self, from: data))
            case "job_start": return .jobStart(try dec.decode(JobStart.self, from: data))
            case "track_done": return .trackDone(try dec.decode(TrackDone.self, from: data))
            case "job_done": return .jobDone(try dec.decode(JobDone.self, from: data))
            case "account": return .account(try dec.decode(AccountStatus.self, from: data))
            case "needs_2fa": return .needs2FA
            default: break
            }
            let f = try dec.decode(Fields.self, from: data)
            switch env.type {
            case "track_start":
                return .trackStart(trackID: f.trackID ?? "", index: f.index ?? 0, title: f.title ?? "")
            case "progress":
                return .progress(trackID: f.trackID ?? "", bytes: f.bytes ?? 0, total: f.total ?? 0)
            case "track_skip":
                return .trackSkip(trackID: f.trackID ?? "", path: f.path, reason: f.reason ?? "")
            case "track_error":
                return .trackError(trackID: f.trackID ?? "", code: f.code ?? "error",
                                   message: f.message ?? "", retryable: f.retryable ?? false)
            case "warning":
                return .warning(trackID: f.trackID, message: f.message ?? "")
            case "logged_in":
                return .loggedIn(f.account)
            case "logged_out":
                return .loggedOut(accountID: f.accountIDField ?? "")
            case "error":
                return .error(code: f.code ?? "error", message: f.message ?? "")
            default:
                return .unknown(type: env.type)
            }
        } catch {
            return .unknown(type: env.type)
        }
    }
}
