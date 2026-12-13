import Foundation

/// Which macOS an iPhone or iPad app needs. Apple silicon Macs run iOS apps through Mac Catalyst,
/// whose versions follow macOS: iOS 14 ran on macOS 11 through iOS 18 on macOS 15, and from 26 the
/// numbers match.
public enum MacCompatibility {
    /// The macOS major version an app with this minimum iOS needs, or nil for an unreadable version.
    public static func requiredMacOS(forIOS minimum: String) -> Int? {
        guard let major = minimum.split(separator: ".").first.flatMap({ Int($0) }), major > 0 else { return nil }
        if major >= 26 { return major }
        if major >= 19 { return 26 }
        return max(11, major - 3)
    }

    public static var currentMacOS: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }

    /// Throws when this Mac's macOS is older than the app needs.
    public static func check(minimumIOS: String?, appName: String, macOS: Int = currentMacOS) throws {
        guard let minimumIOS, let required = requiredMacOS(forIOS: minimumIOS), required > macOS else { return }
        throw MacCompatibilityError.needsNewerMacOS(app: appName, minimumIOS: minimumIOS, required: required, current: macOS)
    }
}

public enum MacCompatibilityError: LocalizedError, Equatable {
    case needsNewerMacOS(app: String, minimumIOS: String, required: Int, current: Int)

    public var errorDescription: String? {
        switch self {
        case let .needsNewerMacOS(app, minimumIOS, required, current):
            "\(app) needs macOS \(required) or later. It requires iOS \(minimumIOS), and this Mac has macOS \(current), so it would close as soon as it opened. Update macOS in System Settings › General › Software Update, then install it again."
        }
    }
}
