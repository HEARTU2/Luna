import AppKit
import LunaCore
import SwiftUI
import UserNotifications

private enum LunaDirectories {
    static var fixture: URL? {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        guard bundleID == "app.luna.local.ui-fixture" || bundleID.hasPrefix("app.luna.local.ui-fixture.") else {
            return nil
        }
        return Bundle.main.bundleURL.deletingLastPathComponent()
    }

    static var support: URL {
        fixture?.appendingPathComponent("Support", isDirectory: true)
            ?? URL.applicationSupportDirectory.appendingPathComponent("Luna", isDirectory: true)
    }
}

@main
enum LunaEntry {
    @MainActor static func main() {
        do {
            let lock = try LunaSessionLock(support: LunaDirectories.support)
            withExtendedLifetime(lock) { LunaApp.main() }
        } catch LunaSessionLock.Failure.inUse {
            if let id = Bundle.main.bundleIdentifier,
               let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
                running.activate()
                return
            }
            showLockError("Another Luna process is using this operation state.")
        } catch {
            showLockError("Luna couldn’t safely lock its operation state. Check access to its Application Support folder.")
        }
    }

    @MainActor private static func showLockError(_ advice: String) {
        NSApplication.shared.setActivationPolicy(.regular)
        let alert = NSAlert()
        alert.messageText = "Luna couldn’t open"
        alert.informativeText = advice
        alert.runModal()
    }
}

struct LunaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = LunaModel(fixtureDirectory: LunaDirectories.fixture)

    var body: some Scene {
        Window("Luna", id: "luna") {
            MainView(model: model)
                .frame(minWidth: 560, minHeight: 420)
                .task {
                    delegate.attach(model)
                    model.start()
                }
        }
        .defaultSize(width: 724, height: 562)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open IPA…") { model.chooseIPAFile() }
                    .keyboardShortcut("o")
                    .disabled(model.installation.busy || model.installationUnavailable)
                Button("Export Installed Apps…") { model.sheet = .export }
                    .disabled(!model.scanned || model.incompleteInventory || model.apps.isEmpty)
            }
            CommandGroup(after: .appInfo) {
                CheckForLunaUpdatesButton(model: model)
            }
            CommandGroup(after: .help) {
                Button("Luna Setup…") { model.showWelcome() }
                    .disabled(model.managementBusy)
            }
            CommandMenu("Apps") {
                Button("Find Apps") { model.focusSearch() }
                    .keyboardShortcut("k")
                Button("Refresh Installed Apps") { model.refreshInventory() }
                    .keyboardShortcut("r")
                Button("Check for App Updates") { model.checkVersions() }
                    .keyboardShortcut("u")
                    .disabled(model.isFixture || model.checkingVersions || model.apps.isEmpty || model.batchRunning)
                Button("Update All…") { model.sheet = .batch }
                    .disabled(model.batchCandidates.isEmpty || (!model.canStartBatch && !model.isFixture))
                Divider()
                Button("Operation Manager") { model.sheet = .operations }
                    .keyboardShortcut("j")
                Button("Installation History") { model.sheet = .history }
                    .keyboardShortcut("y")
                    .disabled(model.installation.busy)
            }
        }
        Settings {
            SettingsView(model: model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private weak var model: LunaModel?
    private var waitingFiles: [URL] = []

    /// Files that launched Luna arrive before the window exists.
    func attach(_ model: LunaModel) {
        self.model = model
        if !model.isFixture { UNUserNotificationCenter.current().delegate = self }
        if !waitingFiles.isEmpty {
            model.openIPA(waitingFiles)
            waitingFiles = []
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let model {
            model.openIPA(urls)
        } else {
            waitingFiles += urls
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.batchRunning || model.installation.placementStarted && model.installation.busy ||
            model.movingToTrash || model.repairingApps || model.preparation.busy {
            let alert = NSAlert()
            alert.messageText = "Luna is still working"
            alert.informativeText = "Wait for the current work to finish, or use Operation Manager to stop a cancellable operation."
            alert.runModal()
            return .terminateCancel
        }
        guard model.installation.blocksQuit else {
            model.installation.discard()
            return .terminateNow
        }
        let alert = NSAlert()
        alert.messageText = "Stop the current installation and quit?"
        alert.informativeText = "Luna will cancel its work and remove its temporary copy of the package."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Stop and Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        Task {
            await model.installation.cancelForQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
