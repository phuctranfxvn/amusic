import Foundation
import Testing
@testable import AmusicCore

@Suite struct EventDecodingTests {
    @Test func decodesResolved() throws {
        let line = #"{"type":"resolved","kind":"album","id":"1","storefront":"vn","title":"Fragile","artist":"Hà Anh Tuấn","artwork_url":"https://x/{w}x{h}bb.jpg","tracks":[{"id":"10","index":1,"title":"Lạc","artist":"Hà Anh Tuấn","album_id":"1","duration_ms":200000,"disc":1,"number":1,"qualities":["aac","alac"]}]}"#
        guard case .resolved(let r)? = HelperEvent.decode(line) else { Issue.record("not resolved"); return }
        #expect(r.title == "Fragile")
        #expect(r.tracks.first?.qualities == ["aac", "alac"])
        #expect(r.artwork(size: 300)?.absoluteString == "https://x/300x300bb.jpg")
    }

    /// A line captured from the real helper (`amusic-dl resolve` on an album).
    @Test func decodesRealHelperOutput() throws {
        let url = try #require(Bundle.module.url(forResource: "resolved-album", withExtension: "jsonl", subdirectory: "Fixtures"))
        let line = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .resolved(let r)? = HelperEvent.decode(line) else { Issue.record("not resolved"); return }
        #expect(r.kind == "album")
        #expect(r.title == "Fragile")
        #expect(r.tracks.count == 11)
        #expect(r.tracks.allSatisfy { $0.qualities?.contains("aac") == true })
        #expect(r.tracks.allSatisfy { $0.previewURL != nil })
    }

    @Test func decodesPreviewURL() {
        let line = #"{"type":"resolved","kind":"song","id":"1","storefront":"vn","title":"x","tracks":[{"id":"1","index":1,"title":"x","artist":"y","preview_url":"https://audio-ssl.itunes.apple.com/a.m4a"}]}"#
        guard case .resolved(let r)? = HelperEvent.decode(line) else { Issue.record("not resolved"); return }
        #expect(r.tracks.first?.previewURL?.host() == "audio-ssl.itunes.apple.com")
    }

    @Test func decodesSmallEvents() {
        #expect(HelperEvent.decode(#"{"type":"progress","track_id":"7","bytes":5,"total":10}"#) == .progress(trackID: "7", bytes: 5, total: 10))
        #expect(HelperEvent.decode(#"{"type":"error","code":"not_signed_in","message":"x"}"#) == .error(code: "not_signed_in", message: "x"))
        #expect(HelperEvent.decode(#"{"type":"needs_2fa"}"#) == .needs2FA)
        #expect(HelperEvent.decode(#"{"type":"brand_new"}"#) == .unknown(type: "brand_new"))
        #expect(HelperEvent.decode("done: 1 saved") == nil)
    }

    @Test func decodesAccount() {
        let line = #"{"type":"account","accounts":[{"id":"a1","name":"me@x.com","region":"vn","ready":true,"default":true}],"check":{"ok":true,"region":"vn","latency_ms":120}}"#
        guard case .account(let st)? = HelperEvent.decode(line) else { Issue.record("not account"); return }
        #expect(st.accounts.first?.isDefault == true)
        #expect(st.check?.latencyMS == 120)
    }
}

@Suite struct OptionsTests {
    @Test func buildsArguments() {
        var o = DownloadOptions(outRoot: "/m")
        o.quality = .alac
        o.layout = .album
        o.m3u8 = true
        o.sidecars = false
        let a = o.arguments(link: "L", tracks: ["1", "2"])
        #expect(a.prefix(2) == ["download", "L"])
        #expect(a.contains("--dir-pattern") && a.contains("{album}"))
        #expect(a.contains("--m3u8") && a.contains("--lyrics") && a.contains("--artwork"))
        #expect(!a.contains("--sidecars"))
        #expect(a.suffix(2) == ["--tracks", "1,2"])
        #expect(!DownloadOptions(outRoot: "/m").arguments(link: "L").contains("--dir-pattern"))
    }

    @Test func parsesLinks() {
        let links = parseLinks(" https://music.apple.com/a/1 \n\nhttps://music.apple.com/a/1\nhttps://music.apple.com/b/2 123 ")
        #expect(links == ["https://music.apple.com/a/1", "https://music.apple.com/b/2", "123"])
        #expect(looksLikeAppleMusicLink("https://music.apple.com/vn/album/x/1"))
        #expect(looksLikeAppleMusicLink("1600822435"))
        #expect(!looksLikeAppleMusicLink("https://open.spotify.com/x"))
    }
}

@MainActor
@Suite struct JobReducerTests {
    func resolved() -> HelperEvent {
        .resolved(.init(kind: "album", id: "1", storefront: "vn", title: "Fragile", artist: "A", artworkURL: nil, tracks: [
            .init(id: "1", index: 1, title: "A", artist: "x"),
            .init(id: "2", index: 2, title: "B", artist: "x"),
            .init(id: "3", index: 3, title: "C", artist: "x"),
        ]))
    }

    @Test func fullRun() {
        let job = DownloadJob(link: "L", options: DownloadOptions(outRoot: "/m"))
        job.markStarted()
        job.apply(resolved())
        job.apply(.jobStart(.init(kind: "album", title: "Fragile", totalTracks: 3, outDir: "/m/A/Fragile")))
        job.apply(.trackStart(trackID: "1", index: 1, title: "A"))
        job.apply(.progress(trackID: "1", bytes: 50, total: 100))
        #expect(job.tracks[0].fraction == 0.5)
        job.apply(.trackDone(.init(trackID: "1", path: "/m/A/Fragile/01 A.m4a", size: 100, quality: "lossless", codec: "alac", sampleRate: 48000, bitDepth: 24)))
        job.apply(.trackSkip(trackID: "2", path: "/m/A/Fragile/02 B.m4a", reason: "exists"))
        job.apply(.trackError(trackID: "3", code: "unavailable", message: "nope", retryable: false))
        job.apply(.jobDone(.init(saved: 1, skipped: 1, failed: 1, bytes: 100, outDir: "/m/A/Fragile")))
        job.finish(status: HelperExit.ok)
        #expect(job.status == .completedWithErrors)
        #expect(job.tracks[0].formatDescription == "ALAC 24-bit/48 kHz")
        #expect(job.savedFiles.count == 2)
        #expect(abs(job.fraction - 2.0 / 3.0) < 0.001)
        #expect(job.historyEntry().files.count == 2)
    }

    @Test func selectionFiltersTracks() {
        let job = DownloadJob(link: "L", options: DownloadOptions(outRoot: "/m"), selectedTracks: ["2"])
        job.apply(resolved())
        #expect(job.tracks.map(\.id) == ["2"])
    }

    @Test func exitCodes() {
        let auth = DownloadJob(link: "L", options: DownloadOptions(outRoot: "/m"))
        auth.apply(.error(code: "not_signed_in", message: "x"))
        auth.finish(status: HelperExit.auth)
        #expect(auth.status == .failed && auth.needsSignIn)

        let c = DownloadJob(link: "L", options: DownloadOptions(outRoot: "/m"))
        c.finish(status: HelperExit.cancelled)
        #expect(c.status == .cancelled)
    }
}

@MainActor
@Suite struct QueueTests {
    /// Runs the queue against a fake helper (a shell script printing canned events).
    @Test func runsJobAgainstFakeHelper() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "amusic-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appending(path: "fake-dl")
        try """
        #!/bin/sh
        echo '{"type":"resolved","kind":"song","id":"1","storefront":"vn","title":"Song","tracks":[{"id":"1","index":1,"title":"Song","artist":"A"}]}'
        echo '{"type":"job_start","kind":"song","title":"Song","total_tracks":1,"out_dir":"/tmp/x"}'
        echo 'log line' >&2
        echo '{"type":"track_done","track_id":"1","path":"/tmp/x/01 Song.m4a","size":42}'
        echo '{"type":"job_done","saved":1,"skipped":0,"failed":0,"bytes":42,"out_dir":"/tmp/x"}'
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let history = HistoryStore(url: dir.appending(path: "history.json"))
        let queue = DownloadQueue(history: history) { args, _ in try HelperProcess(executable: script, arguments: args) }
        let job = queue.enqueue(links: ["L"], options: DownloadOptions(outRoot: "/tmp"))[0]
        for _ in 0..<200 where !job.status.isFinished { try await Task.sleep(for: .milliseconds(20)) }
        #expect(job.status == .completed)
        #expect(job.saved == 1)
        #expect(job.console.contains("log line"))
        #expect(history.entries.first?.files == ["/tmp/x/01 Song.m4a"])
        let reloaded = HistoryStore(url: dir.appending(path: "history.json"))
        #expect(reloaded.entries.count == 1)
    }
}

@MainActor
@Suite struct LinkLoaderTests {
    nonisolated static func album(_ id: String, tracks: Int) -> HelperEvent.Resolved {
        .init(kind: "album", id: id, storefront: "vn", title: "Album \(id)", artist: "A", artworkURL: nil,
              tracks: (1...tracks).map { .init(id: "\(id)-\($0)", index: $0, title: "T\($0)", artist: "A") })
    }

    func makeLoader() -> LinkLoader {
        LinkLoader { link, _ in
            if link == "bad" { return .failure(PreviewError(message: "unsupported")) }
            if link == "slow" { try? await Task.sleep(for: .seconds(5)) }
            return .success(Self.album(link, tracks: 3))
        }
    }

    func settle(_ l: LinkLoader) async throws {
        for _ in 0..<100 where l.states.values.contains(where: { $0 == .loading }) && !l.links.contains("slow") {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(20))
    }

    @Test func selectsEverythingByDefault() async throws {
        let l = makeLoader()
        l.sync(links: ["a", "b"])
        try await settle(l)
        #expect(l.allSelected("a") && l.allSelected("b"))
        let p = l.plan
        #expect(p.links == ["a", "b"] && p.trackCount == 6 && p.selections.isEmpty && p.pending == 0)
        #expect(p.titles["a"] == "Album a")
    }

    @Test func partialAndEmptySelections() async throws {
        let l = makeLoader()
        l.sync(links: ["a", "b"])
        try await settle(l)
        l.toggle("a", "a-2")
        l.setAll("b", false)
        let p = l.plan
        #expect(p.links == ["a"])
        #expect(p.selections["a"] == ["a-1", "a-3"])
        #expect(p.trackCount == 2)
    }

    @Test func failedLinksAreSkippedAndRemovedLinksForgotten() async throws {
        let l = makeLoader()
        l.sync(links: ["a", "bad"])
        try await settle(l)
        #expect(l.states["bad"] == .failed("unsupported"))
        #expect(l.plan.links == ["a"])
        l.sync(links: ["bad"])
        #expect(l.states["a"] == nil && l.selected["a"] == nil)
        l.reset()
        #expect(l.links.isEmpty && l.states.isEmpty)
    }

    @Test func loadingLinksDownloadInFull() {
        let l = makeLoader()
        l.sync(links: ["slow"])
        #expect(l.isLoading)
        #expect(l.plan.links == ["slow"] && l.plan.pending == 1)
        l.reset()
    }
}

@Suite struct Localization {
    @Test func vietnameseTableLoads() {
        let vi = Loc.loadTable("vi")
        #expect(vi["Download"] == "Tải xuống")
        #expect(vi["Download %lld tracks"] == "Tải %lld bài")
        #expect(vi.count > 100)
    }

    @Test func englishIsTheSourceText() {
        #expect(Loc.loadTable("en").isEmpty)
        #expect(L("Download %lld tracks", 3) == "Download 3 tracks")
        #expect(Loc.resolve(.vi) == "vi" && Loc.resolve(.en) == "en")
    }
}
