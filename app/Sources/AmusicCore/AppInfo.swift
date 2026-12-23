import Foundation

/// Product facts shown in About and Settings. The bundle's Info.plist wins
/// when present (scripts/build-app.sh fills it from the VERSION file).
public enum AppInfo {
    public static let name = "amusic"
    public static let author = "Felix VNM"
    public static let license = "AGPL-3.0"
    public static let fallbackVersion = "1.0"

    public static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? fallbackVersion
    }

    public static var build: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    public static var copyright: String { "© 2026 \(author)" }
}
