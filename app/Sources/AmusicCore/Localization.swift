import Foundation

/// UI language. `system` follows macOS (Vietnamese if it is the first
/// preferred language, English otherwise).
public enum AppLanguage: String, Codable, CaseIterable, Sendable, Identifiable {
    case system, en, vi

    public var id: String { rawValue }

    /// Shown in its own language so it is recognisable whatever is active.
    public var nativeName: String {
        switch self {
        case .system: L("System")
        case .en: "English"
        case .vi: "Tiếng Việt"
        }
    }
}

/// String lookup. English text is the key; translations live in
/// `<lang>.lproj/Amusic.strings` (app/Resources/Localization in the repo,
/// Contents/Resources in amusic.app). The language can change at runtime,
/// which `.strings` lookups through `Bundle` cannot do.
public enum Loc {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var table: [String: String] = [:]
    nonisolated(unsafe) private static var code = "en"

    /// Active language code: "en" or "vi".
    public static var language: String {
        lock.lock(); defer { lock.unlock() }
        return code
    }

    public static var locale: Locale { Locale(identifier: language == "vi" ? "vi_VN" : "en_US") }

    /// The language code a setting stands for; `.system` follows macOS.
    public static func resolve(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: "en"
        case .vi: "vi"
        case .system: (Locale.preferredLanguages.first?.lowercased() ?? "en").hasPrefix("vi") ? "vi" : "en"
        }
    }

    public static func set(_ lang: AppLanguage) {
        let resolved = resolve(lang)
        let t = resolved == "en" ? [:] : loadTable(resolved)
        lock.lock()
        code = resolved
        table = t
        lock.unlock()
    }

    static func lookup(_ key: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return table[key] ?? key
    }

    /// Directory holding `<lang>.lproj` folders.
    public static func localizationDirectories() -> [URL] {
        var dirs: [URL] = []
        if let res = Bundle.main.resourceURL { dirs.append(res) }
        // Development (`swift run`): <repo>/app/Resources/Localization
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        dirs.append(repo.appending(path: "Resources/Localization"))
        return dirs
    }

    public static func loadTable(_ lang: String) -> [String: String] {
        for dir in localizationDirectories() {
            // Not "Localizable": SwiftUI would then translate literals by the macOS
            // language on its own, ignoring the in-app language setting.
            let url = dir.appending(path: "\(lang).lproj/Amusic.strings")
            if let data = try? Data(contentsOf: url),
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] {
                return dict
            }
        }
        return [:]
    }
}

/// Localized text for an English source string. With arguments the result is
/// formatted like `String(format:)`: use %@ for text and %lld for integers.
public func L(_ key: String, _ args: any CVarArg...) -> String {
    let s = Loc.lookup(key)
    return args.isEmpty ? s : String(format: s, locale: Loc.locale, arguments: args)
}
