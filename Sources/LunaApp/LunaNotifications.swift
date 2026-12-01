import AppKit
import Observation
import UserNotifications

@MainActor
@Observable
final class LunaNotifications {
    enum Kind: String, CaseIterable, Identifiable {
        case updates, releases, completed, failures, attention

        var id: Self { self }
        var title: String {
            switch self {
            case .updates: "Available app updates"
            case .releases: "New Luna releases"
            case .completed: "Completed operations"
            case .failures: "Failed operations"
            case .attention: "Operations requiring attention"
            }
        }

        var key: String { self == .updates ? Preference.notifications : "notifyOperations.\(rawValue)" }
    }

    private(set) var enabled: Set<Kind>
    private(set) var requesting = false
    private(set) var message: String?
    private let isFixture: Bool
    private let defaults = UserDefaults.standard

    init(isFixture: Bool) {
        self.isFixture = isFixture
        enabled = Set(Kind.allCases.filter { UserDefaults.standard.bool(forKey: $0.key) })
    }

    func set(_ kind: Kind, enabled value: Bool) {
        guard !isFixture, !requesting else { return }
        message = nil
        guard value else {
            enabled.remove(kind)
            defaults.set(false, forKey: kind.key)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [kind.rawValue])
            return
        }
        requesting = true
        Task {
            defer { requesting = false }
            let center = UNUserNotificationCenter.current()
            let authorization = await Self.authorizationStatus()
            let granted: Bool
            switch authorization {
            case .denied: granted = false
            case .notDetermined:
                do {
                    granted = try await center.requestAuthorization(options: [.alert])
                } catch {
                    message = "macOS couldn’t authorize notifications for this Luna build."
                    return
                }
            default: granted = true
            }
            if granted {
                enabled.insert(kind)
                defaults.set(true, forKey: kind.key)
            } else {
                message = "Allow Luna notifications in System Settings to turn on alerts."
            }
        }
    }

    /// Reads the status where the non-Sendable settings object is created, so only the status crosses
    /// actors. Older Swift 6 compilers reject sending the object itself.
    nonisolated private static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @discardableResult
    func announce(_ kind: Kind, body: String) async -> Bool {
        guard !isFixture, enabled.contains(kind) else { return false }
        let content = UNMutableNotificationContent()
        content.title = kind.title
        content.body = body
        let request = UNNotificationRequest(identifier: kind.rawValue, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }
}
