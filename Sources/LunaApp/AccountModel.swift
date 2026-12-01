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
    static let notifications = "notifyUpdates"
    static let announced = "announcedUpdates"
    static let sort = "installedSort"
    static let appearance = "appearance"
    static let settingsTab = "settingsTab"
    static let protectedApps = "protectedApps"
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

/// The interactive ipatool sign-in. Credentials stay in ipatool's own prompt and storage; Luna sees
/// only whether a session exists.
@MainActor
enum AccountHelper {
    /// Opens ipatool's own interactive sign-in in Terminal with input hidden and output discarded.
    static func signIn(with helper: AppleAcquisition) async throws {
        let executable = try await background { try AppleAcquisition.verify(helper.executable) }
        let commandDirectory = try InstallationPackage()
        let script = commandDirectory.directory.appendingPathComponent("Connect Apple Account.command")
        let quote = { (value: String) in "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let content = """
        #!/bin/sh
        original=$(/bin/stty -g) || exit 1
        trap '/bin/stty "$original"; /bin/rm -f -- "$0"; /bin/rmdir -- "${0%/*}"' EXIT
        trap 'exit 1' HUP INT TERM
        helper=\(quote(executable.path))
        digest=$(/usr/bin/shasum -a 256 < "$helper") || exit 1
        if [ "${digest%% *}" != '\(AppleAcquisition.pinnedDigest)' ]; then
            printf '%s\\n' 'ipatool could not be verified. Return to Luna.'
            exit 1
        fi
        printf '%s\\n' 'Connect directly to ipatool. Input is hidden. Return to Luna after sign-in.'
        /bin/stty -echo
        if /usr/bin/env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin "$helper" --format json auth login >/dev/null; then
            printf '\\n%s\\n' 'Return to Luna. It checks the account by itself.'
        else
            printf '\\n%s\\n' 'Sign-in failed. Try again in Luna.'
        fi
        """
        do {
            try Data(content.utf8).write(to: script, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
                throw AcquisitionError.unavailable
            }
            try Task.checkCancellation()
            _ = try await NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: .init())
        } catch {
            commandDirectory.remove()
            throw error
        }
    }
}
