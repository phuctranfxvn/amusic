import Foundation

/// Exit codes of amusic-dl (helpers/amusic-dl/cmd/amusic-dl/main.go).
public enum HelperExit {
    public static let ok: Int32 = 0
    public static let failed: Int32 = 1
    public static let usage: Int32 = 2
    public static let auth: Int32 = 3
    public static let cancelled: Int32 = 130
}

/// Something read from a running helper.
public enum HelperOutput: Sendable {
    case event(HelperEvent)
    /// A stderr line, or a stdout line that is not a JSON event.
    case log(String)
    case exit(Int32)
}

/// Finds the amusic-dl executable.
public enum HelperLocator {
    public static let environmentKey = "AMUSIC_DL"

    /// Search order: explicit override (Settings), $AMUSIC_DL, the app bundle's
    /// Contents/Helpers, then the repo's build output for `swift run` during development.
    public static func locate(override: String? = nil) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let override, !override.isEmpty {
            candidates.append(URL(fileURLWithPath: (override as NSString).expandingTildeInPath))
        }
        if let env = ProcessInfo.processInfo.environment[environmentKey], !env.isEmpty {
            candidates.append(URL(fileURLWithPath: env))
        }
        candidates.append(Bundle.main.bundleURL.appending(path: "Contents/Helpers/amusic-dl"))
        if let exe = Bundle.main.executableURL {
            candidates.append(exe.deletingLastPathComponent().appending(path: "amusic-dl"))
        }
        // <repo>/app/Sources/AmusicCore/HelperProcess.swift → <repo>/helpers/amusic-dl/bin/amusic-dl
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        candidates.append(repo.appending(path: "helpers/amusic-dl/bin/amusic-dl"))
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }
}

public enum HelperError: LocalizedError {
    case notFound

    public var errorDescription: String? {
        switch self {
        case .notFound:
            L("amusic-dl not found. Build it with `make build` in helpers/amusic-dl or set its path in Settings.")
        }
    }
}

/// One running amusic-dl process. Read `output` until it yields `.exit`.
public final class HelperProcess: @unchecked Sendable {
    public let arguments: [String]
    public let output: AsyncStream<HelperOutput>

    private let process = Process()
    private let stdinPipe = Pipe()
    private let continuation: AsyncStream<HelperOutput>.Continuation
    private let lock = NSLock()
    private var stdinClosed = false

    /// Starts the helper. Throws when the executable cannot be found or launched.
    public init(executable: URL, arguments: [String]) throws {
        self.arguments = arguments
        (output, continuation) = AsyncStream.makeStream(of: HelperOutput.self, bufferingPolicy: .unbounded)

        let stdout = Pipe(), stderr = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = stdinPipe

        try process.run()

        let cont = continuation
        let proc = process
        Task.detached {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    do {
                        for try await line in stdout.fileHandleForReading.bytes.lines {
                            if let ev = HelperEvent.decode(line) {
                                cont.yield(.event(ev))
                            } else {
                                cont.yield(.log(line))
                            }
                        }
                    } catch {}
                }
                group.addTask {
                    do {
                        for try await line in stderr.fileHandleForReading.bytes.lines {
                            cont.yield(.log(line))
                        }
                    } catch {}
                }
            }
            proc.waitUntilExit()
            cont.yield(.exit(proc.terminationStatus))
            cont.finish()
        }
    }

    public convenience init(arguments: [String], helperOverride: String? = nil) throws {
        guard let exe = HelperLocator.locate(override: helperOverride) else { throw HelperError.notFound }
        try self.init(executable: exe, arguments: arguments)
    }

    /// Writes one line to the helper's stdin (password, 2FA code).
    public func send(line: String) {
        lock.lock(); defer { lock.unlock() }
        guard !stdinClosed else { return }
        try? stdinPipe.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    public func closeInput() {
        lock.lock(); defer { lock.unlock() }
        guard !stdinClosed else { return }
        stdinClosed = true
        try? stdinPipe.fileHandleForWriting.close()
    }

    /// Asks the helper to stop (SIGTERM); it exits with code 130.
    public func terminate() {
        if process.isRunning { process.terminate() }
    }

    public var isRunning: Bool { process.isRunning }

    /// Runs a helper to completion and collects every event. For short commands
    /// (resolve, account); `onStart` can feed stdin.
    public static func collect(arguments: [String], helperOverride: String? = nil,
                               input: [String] = []) async throws -> (events: [HelperEvent], logs: [String], status: Int32) {
        let p = try HelperProcess(arguments: arguments, helperOverride: helperOverride)
        for line in input { p.send(line: line) }
        p.closeInput()
        var events: [HelperEvent] = [], logs: [String] = []
        var status: Int32 = -1
        await withTaskCancellationHandler {
            for await out in p.output {
                switch out {
                case .event(let e): events.append(e)
                case .log(let l): logs.append(l)
                case .exit(let s): status = s
                }
            }
        } onCancel: {
            p.terminate()
        }
        return (events, logs, status)
    }
}
