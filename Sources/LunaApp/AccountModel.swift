import AppKit
import Foundation
import LunaCore
import Observation

enum Preference {
    static let welcome = "hasCompletedWelcome"
    static let storefront = "storefront"
    static let helper = "ipAToolExecutable"
    static let unfairplay = "unfairplayExecutable"
    static let frequency = "updateCheckFrequency"
    /// Whether app versions are checked once each time Luna opens, besides the schedule.
    static let checkWhenOpened = "checkUpdatesWhenOpened"
    static let notifications = "notifyUpdates"
    static let announced = "announcedUpdates"
    static let sort = "installedSort"
    static let appearance = "appearance"
    static let settingsTab = "settingsTab"
    static let protectedApps = "protectedApps"
    /// Whether an Apple Account sign-in has completed on this Mac. Apple often skips the
    /// verification code on a Mac it has seen, so the sheet suggests checking the details sooner.
    static let signedInBefore = "appleAccountSignedInBefore"
}

extension ProtectedApps {
    /// The saved choice, read each time it matters.
    static func saved() -> ProtectedApps {
        ProtectedApps(UserDefaults.standard.stringArray(forKey: Preference.protectedApps) ?? [])
    }
}

/// Runs blocking library work away from the interface and passes cancellation through. It returns only after
/// the work has stopped, so callers can safely remove the files that work was using.
func background<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
    let worker = Task.detached(priority: .userInitiated, operation: body)
    return try await withTaskCancellationHandler {
        let result = try await worker.value
        try Task.checkCancellation()
        return result
    } onCancel: {
        worker.cancel()
    }
}
