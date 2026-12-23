import AmusicCore
import AppKit
import SwiftUI

struct HistoryView: View {
    @Environment(AppState.self) private var app
    @ViewState private var search = ""
    @ViewState private var selection = Set<UUID>()
    @ViewState private var sortOrder = [KeyPathComparator(\HistoryEntry.finished, order: .reverse)]
    @ViewState private var confirmClear = false

    private var rows: [HistoryEntry] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = q.isEmpty ? app.history.entries : app.history.entries.filter {
            $0.title.lowercased().contains(q) || ($0.artist ?? "").lowercased().contains(q) || $0.link.lowercased().contains(q)
        }
        return filtered.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("History")).font(.largeTitle.weight(.bold))
                Text(L("%lld finished downloads", app.history.entries.count)).foregroundStyle(.secondary)
            }
            .padding([.horizontal, .top], 28)
            .padding(.bottom, 16)

            if app.history.entries.isEmpty {
                ContentUnavailableView(L("No history yet"), systemImage: "clock",
                                       description: Text(L("Finished downloads will show up here.")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table
            }
        }
        .searchable(text: $search, prompt: L("Search by title, artist or link"))
        .toolbar {
            ToolbarItem {
                Button(L("Clear History"), systemImage: "trash") { confirmClear = true }
                    .disabled(app.history.entries.isEmpty)
            }
        }
        .confirmationDialog(L("Clear all history?"), isPresented: $confirmClear) {
            Button(L("Clear"), role: .destructive) { app.history.clear() }
        } message: {
            Text(L("Downloaded music files are not deleted."))
        }
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn(L("Title"), value: \.title) { e in
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.title).lineLimit(1)
                    Text([e.artist, kindLabel(e.kind)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .width(min: 220, ideal: 320)
            TableColumn(L("Quality")) { e in Text(e.quality.label) }
                .width(80)
            TableColumn(L("Status")) { e in
                Badge(text: e.status.label, color: e.status.color).help(e.message ?? "")
            }
            .width(110)
            TableColumn(L("Tracks")) { e in
                Text("\(e.saved + e.skipped)" + (e.failed > 0 ? " " + L("(+%lld failed)", e.failed) : "")).monospacedDigit()
            }
            .width(90)
            TableColumn(L("Size"), value: \.bytes) { e in Text(Fmt.bytes(e.bytes)).monospacedDigit() }
                .width(90)
            TableColumn(L("Date"), value: \.finished) { e in
                Text(e.finished, format: .dateTime.day().month().hour().minute())
            }
            .width(120)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            let picked = app.history.entries.filter { ids.contains($0.id) }
            Button(L("Show in Finder")) { picked.forEach(reveal) }
            Button(L("Download Again")) { redownload(picked) }
            Button(L("Copy Link")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(picked.map(\.link).joined(separator: "\n"), forType: .string)
            }
            Divider()
            Button(L("Remove from History"), role: .destructive) { app.history.remove(ids: ids) }
        } primaryAction: { ids in
            app.history.entries.filter { ids.contains($0.id) }.forEach(reveal)
        }
    }

    private func kindLabel(_ k: String) -> String {
        switch k {
        case "album": L("Album")
        case "playlist": L("Playlist")
        case "song": L("Song")
        default: k.capitalized
        }
    }

    private func reveal(_ e: HistoryEntry) {
        let url = URL(fileURLWithPath: e.outDir)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSSound.beep()
        }
    }

    /// Puts the links back in the Download box so the user can adjust options first.
    private func redownload(_ entries: [HistoryEntry]) {
        let links = entries.map(\.link)
        let existing = app.draftLinks.trimmingCharacters(in: .whitespacesAndNewlines)
        app.draftLinks = ([existing].filter { !$0.isEmpty } + links).joined(separator: "\n")
        app.selection = .download
    }
}
