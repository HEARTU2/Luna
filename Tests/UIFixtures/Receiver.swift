import AppKit

@MainActor
final class Receiver: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.object(forInfoDictionaryKey: "LunaFixtureRole") as? String == "open" {
            record("opened")
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard Bundle.main.object(forInfoDictionaryKey: "LunaFixtureRole") as? String == "handoff" else { return }
        let expected = "macappstore://apps.apple.com/us/app/id640199958"
        record(urls.map(\.absoluteString) == [expected] ? "listing-matched" : "listing-mismatch")
    }

    private func record(_ observation: String) {
        guard let folder = Bundle.main.object(forInfoDictionaryKey: "LunaEvidenceFolder") as? String else { return }
        let receipt = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(observation)
        do {
            try Data((observation + "\n").utf8).write(to: receipt, options: .atomic)
            NSApp.terminate(nil)
        } catch {
            exit(1)
        }
    }
}

@main
enum FixtureMain {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let receiver = Receiver()
        application.delegate = receiver
        withExtendedLifetime(receiver) { application.run() }
    }
}
