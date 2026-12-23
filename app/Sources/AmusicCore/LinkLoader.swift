import Foundation

/// Loads the track list of every pasted link as soon as it appears, and keeps
/// which tracks the user wants. New tracks start selected.
@MainActor
@Observable
public final class LinkLoader {
    public enum State: Equatable {
        case loading
        case loaded(HelperEvent.Resolved)
        case failed(String)
    }

    public typealias Resolver = @Sendable (_ link: String, _ helperPath: String) async -> Result<HelperEvent.Resolved, PreviewError>

    /// Links in the order they were pasted.
    public private(set) var links: [String] = []
    public private(set) var states: [String: State] = [:]
    public private(set) var selected: [String: Set<String>] = [:]
    public var helperPath = ""

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let resolver: Resolver

    public init(resolver: @escaping Resolver) {
        self.resolver = resolver
    }

    /// Resolver that runs `amusic-dl resolve`.
    public convenience init() {
        self.init { link, helperPath in
            let item = await Previewer.resolve([link], helperPath: helperPath).first
            return item?.result ?? .failure(PreviewError(message: L("Could not read the link")))
        }
    }

    /// Matches the current link list: starts loading new links and forgets removed ones.
    public func sync(links new: [String]) {
        for gone in links where !new.contains(gone) {
            tasks[gone]?.cancel()
            tasks[gone] = nil
            states[gone] = nil
            selected[gone] = nil
        }
        links = new
        for link in new where states[link] == nil { load(link) }
    }

    public func reload(_ link: String) {
        guard links.contains(link) else { return }
        load(link)
    }

    public func reset() { sync(links: []) }

    private func load(_ link: String) {
        tasks[link]?.cancel()
        states[link] = .loading
        tasks[link] = Task { [resolver, helperPath] in
            let result = await resolver(link, helperPath)
            guard !Task.isCancelled, self.links.contains(link) else { return }
            switch result {
            case .success(let r):
                self.states[link] = .loaded(r)
                self.selected[link] = Set(r.tracks.map(\.id))
            case .failure(let e):
                self.states[link] = .failed(e.message)
            }
            self.tasks[link] = nil
        }
    }

    // MARK: Selection

    public func isSelected(_ link: String, _ id: String) -> Bool { selected[link]?.contains(id) ?? false }

    public func toggle(_ link: String, _ id: String) {
        if isSelected(link, id) { selected[link]?.remove(id) } else { selected[link, default: []].insert(id) }
    }

    public func setAll(_ link: String, _ on: Bool) {
        guard case .loaded(let r)? = states[link] else { return }
        selected[link] = on ? Set(r.tracks.map(\.id)) : []
    }

    public func allSelected(_ link: String) -> Bool {
        guard case .loaded(let r)? = states[link] else { return false }
        return selected[link]?.count == r.tracks.count
    }

    public var isLoading: Bool { states.values.contains(.loading) }

    // MARK: Download plan

    public struct Plan: Equatable, Sendable {
        public var links: [String] = []
        /// Only links with a partial selection; others download every track.
        public var selections: [String: [String]] = [:]
        public var titles: [String: String] = [:]
        /// Tracks known to be selected; links still loading add an unknown number.
        public var trackCount = 0
        public var pending = 0
    }

    /// What Download will enqueue. Failed links and links with nothing selected
    /// are left out; links still loading are downloaded in full.
    public var plan: Plan {
        var p = Plan()
        for link in links {
            switch states[link] {
            case .loaded(let r)?:
                let sel = selected[link] ?? []
                guard !sel.isEmpty else { continue }
                p.links.append(link)
                p.titles[link] = r.title
                p.trackCount += sel.count
                if sel.count < r.tracks.count {
                    p.selections[link] = r.tracks.map(\.id).filter(sel.contains)
                }
            case .loading?, nil:
                p.links.append(link)
                p.pending += 1
            case .failed?:
                continue
            }
        }
        return p
    }
}
