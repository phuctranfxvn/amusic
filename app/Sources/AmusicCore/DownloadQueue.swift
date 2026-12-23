import Foundation

/// Runs download jobs, at most `maxConcurrent` at a time, and records finished
/// ones in History.
@MainActor
@Observable
public final class DownloadQueue {
    public private(set) var jobs: [DownloadJob] = []
    public var maxConcurrent = 1
    public var helperPath = ""
    /// Called when a job finishes (notifications, auth prompts).
    @ObservationIgnored public var onFinish: ((DownloadJob) -> Void)?

    private let history: HistoryStore
    private var running: [UUID: HelperProcess] = [:]
    private var launcher: (_ args: [String], _ helperPath: String) throws -> HelperProcess

    public init(history: HistoryStore,
                launcher: @escaping (_ args: [String], _ helperPath: String) throws -> HelperProcess = { args, path in
                    try HelperProcess(arguments: args, helperOverride: path)
                }) {
        self.history = history
        self.launcher = launcher
    }

    public var isBusy: Bool { !running.isEmpty }
    public var activeCount: Int { jobs.filter { !$0.status.isFinished }.count }

    /// Adds one job per link and starts as many as allowed.
    @discardableResult
    public func enqueue(links: [String], options: DownloadOptions, selections: [String: [String]] = [:],
                        titles: [String: String] = [:]) -> [DownloadJob] {
        let new = links.map { DownloadJob(link: $0, options: options, selectedTracks: selections[$0], title: titles[$0]) }
        jobs.insert(contentsOf: new.reversed(), at: 0)
        pump()
        return new
    }

    public func cancel(_ job: DownloadJob) {
        if let p = running[job.id] {
            p.terminate()
        } else if job.status == .queued {
            job.status = .cancelled
            job.finished = .now
        }
    }

    public func cancelAll() {
        for job in jobs where !job.status.isFinished { cancel(job) }
    }

    /// Re-runs a job; files already saved are skipped by the helper.
    public func retry(_ job: DownloadJob) {
        guard job.status.isFinished else { return }
        var opts = job.options
        opts.overwrite = false
        let failedOnly = job.tracks.filter { $0.status == .failed || $0.status == .pending }.map(\.id)
        let selection = (job.status == .completedWithErrors && !failedOnly.isEmpty) ? failedOnly : job.selectedTracks
        let again = DownloadJob(link: job.link, options: opts, selectedTracks: selection, title: job.title)
        if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs[i] = again } else { jobs.insert(again, at: 0) }
        pump()
    }

    public func remove(_ job: DownloadJob) {
        cancel(job)
        jobs.removeAll { $0.id == job.id }
    }

    public func clearFinished() {
        jobs.removeAll { $0.status.isFinished }
    }

    private func pump() {
        while running.count < max(maxConcurrent, 1),
              let next = jobs.last(where: { $0.status == .queued }) {
            start(next)
        }
    }

    private func start(_ job: DownloadJob) {
        job.markStarted()
        let args = job.options.arguments(link: job.link, tracks: job.selectedTracks)
        job.log("$ amusic-dl " + args.map(Self.shellQuote).joined(separator: " "))
        let proc: HelperProcess
        do {
            proc = try launcher(args, helperPath)
        } catch {
            job.failToStart(error)
            job.log("error: \(error.localizedDescription)")
            finished(job)
            return
        }
        proc.closeInput()
        running[job.id] = proc
        Task { @MainActor [weak self] in
            for await out in proc.output {
                switch out {
                case .event(let ev): job.apply(ev)
                case .log(let line): job.log(line)
                case .exit(let code):
                    job.finish(status: code)
                    job.log("exit \(code)")
                }
            }
            self?.running[job.id] = nil
            self?.finished(job)
        }
    }

    private func finished(_ job: DownloadJob) {
        if job.status != .cancelled || job.saved > 0 {
            history.add(job.historyEntry())
        }
        onFinish?(job)
        pump()
    }

    static func shellQuote(_ s: String) -> String {
        s.allSatisfy { $0.isLetter || $0.isNumber || "-_./,:={}".contains($0) } ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
