import AmusicCore
import AppKit
import SwiftUI
import UserNotifications

@main
struct AmusicApp: App {
    @ViewState private var app = AppState()

    init() {
        // Needed when launched as a bare executable (`swift run`) so the window
        // gets a Dock icon and keyboard focus; harmless inside amusic.app.
        NSApplication.shared.setActivationPolicy(.regular)
        // Outside the bundle (`swift run`) there is no Info.plist icon; use the repo's PNG.
        if Bundle.main.bundleIdentifier == nil {
            let png = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "Resources/AppIcon.png")
            NSApplication.shared.applicationIconImage = NSImage(contentsOf: png)
        }
        DispatchQueue.main.async { NSApp.activate() }
    }

    var body: some Scene {
        WindowGroup("amusic") {
            RootView()
                // Rebuild every view when the language changes so L() is re-read.
                .id(app.resolvedLanguage)
                .environment(\.locale, Loc.locale)
                .environment(app)
                .environment(app.player)
                .frame(minWidth: 900, minHeight: 620)
                .task { await app.start() }
        }
        .defaultSize(width: 1160, height: 860)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L("About amusic")) { showAbout() }
            }
            CommandGroup(after: .newItem) {
                Button(L("Download…")) { app.selection = .download }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor private func showAbout() {
    let credits = NSAttributedString(
        string: L("Author: %@", AppInfo.author) + "\n" + L("Download music from Apple Music links.") + "\n" + L("License: %@", AppInfo.license),
        attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
    var options: [NSApplication.AboutPanelOptionKey: Any] = [
        .applicationName: AppInfo.name,
        .applicationVersion: AppInfo.version,
        .credits: credits,
        NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "\(AppInfo.copyright) · \(AppInfo.license)",
    ]
    if let build = AppInfo.build { options[.version] = build }
    NSApp.orderFrontStandardAboutPanel(options: options)
    NSApp.activate()
}

enum SidebarItem: String, Hashable, CaseIterable {
    case download, history, account, settings

    var title: String {
        switch self {
        case .download: L("Download")
        case .history: L("History")
        case .account: L("Account")
        case .settings: L("Settings")
        }
    }

    var symbol: String {
        switch self {
        case .download: "arrow.down.circle.fill"
        case .history: "clock.arrow.circlepath"
        case .account: "person.crop.circle"
        case .settings: "slider.horizontal.3"
        }
    }
}

@MainActor
@Observable
final class AppState {
    var prefs: Preferences {
        didSet {
            guard prefs != oldValue else { return }
            prefs.save()
            applyPrefs()
        }
    }
    let history = HistoryStore()
    let queue: DownloadQueue
    let account = AccountModel()
    let player = PreviewPlayer()
    /// Track lists of the links in the Download box.
    let loader = LinkLoader()
    var selection: SidebarItem? = .download
    /// Text of the link box; kept here so it survives switching tabs.
    var draftLinks = ""
    var helperURL: URL?

    /// Language code the UI should use now; views rebuild when it changes.
    var resolvedLanguage: String { Loc.resolve(prefs.language ?? .system) }

    init() {
        let loaded = Preferences.load()
        Loc.set(loaded.language ?? .system)
        prefs = loaded
        queue = DownloadQueue(history: history)
        applyPrefs()
        queue.onFinish = { [weak self] job in self?.jobFinished(job) }
    }

    func start() async {
        helperURL = HelperLocator.locate(override: prefs.helperPath)
        if Bundle.main.bundleIdentifier != nil {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
        await account.refresh()
    }

    func applyPrefs() {
        if Loc.language != resolvedLanguage {
            Loc.set(prefs.language ?? .system)
        }
        queue.maxConcurrent = prefs.jobConcurrency
        queue.helperPath = prefs.helperPath
        account.helperPath = prefs.helperPath
        loader.helperPath = prefs.helperPath
        helperURL = HelperLocator.locate(override: prefs.helperPath)
    }

    private func jobFinished(_ job: DownloadJob) {
        if job.needsSignIn {
            Task { await account.refresh() }
        }
        guard prefs.notifyOnFinish, Bundle.main.bundleIdentifier != nil,
              job.status != .cancelled, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = job.status == .failed ? L("Download failed") : L("Download finished")
        content.body = job.status == .failed
            ? "\(job.title): \(job.errorMessage ?? L("error"))"
            : L("%@ · %lld tracks", job.title, job.saved + job.skipped)
        let req = UNNotificationRequest(identifier: job.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
