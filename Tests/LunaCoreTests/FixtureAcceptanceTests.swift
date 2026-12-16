import AppKit
import Foundation
import Testing
@testable import LunaCore

// Opt-in acceptance with software built here: a real full disk and a two-version Mac app that is
// launched, updated and restored. Run with LUNA_FIXTURE_ACCEPTANCE=1 in a logged-in session.
private let enabled = ProcessInfo.processInfo.environment["LUNA_FIXTURE_ACCEPTANCE"] != nil

@Test(.enabled(if: enabled))
func aFullDiskStopsAReplacementBeforeTheInstalledCopyMoves() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("luna-full-\(UUID().uuidString)")
    try manager.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: root) }
    let image = root.appendingPathComponent("small.dmg")
    let volume = root.appendingPathComponent("volume")
    try manager.createDirectory(at: volume, withIntermediateDirectories: false)
    try tool("/usr/bin/hdiutil", ["create", "-size", "8m", "-fs", "HFS+", "-volname", "LunaFull", image.path])
    try tool("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-mountpoint", volume.path])
    defer { _ = try? tool("/usr/bin/hdiutil", ["detach", volume.path, "-force"]) }

    let previous = volume.appendingPathComponent("Control.app")
    try manager.createDirectory(at: previous, withIntermediateDirectories: false)
    try Data("previous".utf8).write(to: previous.appendingPathComponent("identity"))
    let source = root.appendingPathComponent("Large.app")
    try manager.createDirectory(at: source, withIntermediateDirectories: false)
    var noise = Data(count: 16 * 1024 * 1024)
    noise.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
    try noise.write(to: source.appendingPathComponent("payload"))

    let receipt = OperationReceipt(bundleID: "example.full", name: "Control", previous: nil, version: "2", build: "2")
    let journal = OperationJournal(directory: root.appendingPathComponent("receipts"), id: receipt.id)
    #expect(throws: ApplicationInstallError.copyFailed) {
        try ApplicationInstall.install(source, named: "Control", replacing: previous,
                                       journal: journal, receipt: receipt) { _ in }
    }
    #expect(try String(contentsOf: previous.appendingPathComponent("identity"), encoding: .utf8) == "previous")
    #expect(try manager.contentsOfDirectory(atPath: volume.path).filter { $0.hasPrefix(".luna-") }.isEmpty)

    // A journal that cannot be written, because its disk is full, stops before anything is copied.
    var filler = 0
    while (try? Data(count: 4096).write(to: volume.appendingPathComponent("fill-\(filler)"))) != nil { filler += 1 }
    let blocked = OperationJournal(directory: volume.appendingPathComponent("receipts"), id: receipt.id)
    #expect(throws: (any Error).self) {
        try ApplicationInstall.install(source, named: "Control", replacing: previous,
                                       journal: blocked, receipt: receipt) { _ in }
    }
    #expect(try String(contentsOf: previous.appendingPathComponent("identity"), encoding: .utf8) == "previous")
}

@Test(.enabled(if: enabled))
func aDeveloperBuiltAppKeepsItsDataThroughUpdateFailureAndRestore() async throws {
    let lab = try Lab()
    defer { lab.remove() }
    let manager = FileManager.default
    let first = try lab.build(version: "1.0")
    let second = try lab.build(version: "2.0")
    let registry = InstallRegistry(url: lab.root.appendingPathComponent("installs.json"))
    let applications = lab.applications
    func scanner(protecting: [String] = []) -> InstalledAppScanner {
        InstalledAppScanner(roots: [applications], protection: { ProtectedApps(protecting) },
                            registered: { registry.records() })
    }

    // Install version 1 and let it write preferences and a data file.
    let installed = try ApplicationInstall.install(first, named: "Continuity", in: applications) {
        try ApplicationInstall.verifyCopy($0, against: first, report: lab.report(first, version: "1.0"))
    }
    try registry.add(path: installed, bundleID: lab.bundleID)
    let one = try await lab.launch(installed)
    #expect(one == Observation(version: "1.0", launches: 1, ledger: ["1.0"]))

    // Detection against a stand-in catalog.
    let app = try #require(scanner().scan().apps.first)
    let report = try await UpdateChecker(catalog: lab.catalog(listing: "2.0"), pause: .zero)
        .check([app], storefront: .us)
    #expect(report.update(for: app)?.listedVersion == "2.0")
    #expect(report.update(for: app)?.isBatchCandidate(for: app) == true)

    // Protection and a second copy both refuse the update.
    let update = try lab.report(second, version: "2.0")
    let protected = scanner(protecting: [lab.bundleID])
    let guarded = try #require(protected.scan().apps.first)
    #expect(throws: IPAError.protectedApp) { try protected.checkUpdate(update, replacing: guarded) }
    let duplicate = applications.appendingPathComponent("Continuity copy.app")
    try manager.copyItem(at: installed, to: duplicate)
    try registry.add(path: duplicate, bundleID: lab.bundleID)
    #expect(throws: IPAError.updateTargetChanged) { try scanner().checkUpdate(update, replacing: app) }
    try manager.removeItem(at: duplicate)
    try scanner().checkUpdate(update, replacing: app)

    // A failed update leaves version 1 runnable with its data.
    #expect(throws: ApplicationInstallError.invalidApp) {
        try ApplicationInstall.install(second, named: "Continuity", replacing: installed) { _ in
            throw ApplicationInstallError.invalidApp
        }
    }
    let two = try await lab.launch(installed)
    #expect(two == Observation(version: "1.0", launches: 2, ledger: ["1.0", "1.0"]))

    // A running copy that refuses to quit stops the update. One that agrees is closed.
    try lab.setMarker("stay", true)
    try lab.setMarker("refuse", true)
    _ = try await lab.launch(installed)
    #expect(throws: ApplicationInstallError.targetRunning) { try ApplicationInstall.stopRunning(lab.bundleID) }
    #expect(!NSRunningApplication.runningApplications(withBundleIdentifier: lab.bundleID).isEmpty)
    try lab.setMarker("refuse", false)
    try ApplicationInstall.stopRunning(lab.bundleID)
    try lab.setMarker("stay", false)

    // Replace, verify the version and bytes, then launch.
    var receipt = OperationReceipt(bundleID: lab.bundleID, name: "Continuity", previous: app, version: "2.0", build: "1")
    receipt.startedAt = .now
    let journal = OperationJournal(directory: lab.root.appendingPathComponent("receipts"), id: receipt.id)
    _ = try ApplicationInstall.install(second, named: "Continuity", replacing: installed,
                                       journal: journal, receipt: receipt) {
        try ApplicationInstall.verifyCopy($0, against: second, report: update)
    }
    let backup = URL(fileURLWithPath: try #require(journal.load()?.backup))
    try registry.add(path: installed, bundleID: lab.bundleID, retaining: backup)
    let current = try #require(scanner().scan().apps.first)
    #expect(current.version == "2.0")
    let executable = try ApplicationInstall.executableURL(in: second)
    #expect(scanner().confirm(current, bundleID: lab.bundleID, executableName: executable.lastPathComponent,
                              executableDigest: try FileDigest.regularFile(executable, limit: 1 << 26),
                              limit: 1 << 26))
    let four = try await lab.launch(installed)
    #expect(four == Observation(version: "2.0", launches: 4, ledger: ["1.0", "1.0", "1.0", "2.0"]))

    // Manual restore from the retained backup, then launch version 1 against the newer data.
    try manager.moveItem(at: installed, to: lab.root.appendingPathComponent("set-aside.app"))
    try manager.moveItem(at: backup, to: installed)
    try ApplicationInstall.verifyCopy(installed, against: first, report: lab.report(first, version: "1.0"))
    #expect(scanner().scan().apps.first?.version == "1.0")
    let five = try await lab.launch(installed)
    #expect(five.version == "1.0")
    #expect(five.launches == 5)
}

private struct Observation: Codable, Equatable {
    let version: String
    let launches: Int
    let ledger: [String]
}

private struct Lab {
    let root: URL
    let applications: URL
    let bundleID: String
    private let binary: URL

    init() throws {
        let manager = FileManager.default
        let nonce = UUID().uuidString.prefix(8).lowercased()
        bundleID = "app.luna.local.fixture.continuity.\(nonce)"
        root = manager.temporaryDirectory.appendingPathComponent("luna-continuity-\(nonce)")
        applications = root.appendingPathComponent("Applications")
        try manager.createDirectory(at: applications, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("Continuity.swift")
        try Data(Self.program.utf8).write(to: source)
        binary = root.appendingPathComponent("Continuity")
        try tool("/usr/bin/swiftc", ["-parse-as-library", "-swift-version", "5", source.path, "-o", binary.path])
    }

    /// Removes only what this run created: the scratch folder and the fixture's own data.
    func remove() {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { _ = $0.forceTerminate() }
        _ = try? tool("/usr/bin/defaults", ["delete", bundleID])
        try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appendingPathComponent(bundleID))
        try? FileManager.default.removeItem(at: root)
    }

    func build(version: String) throws -> URL {
        let app = root.appendingPathComponent("Build \(version)/Continuity.app")
        let macos = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: binary, to: macos.appendingPathComponent("Continuity"))
        try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": bundleID, "CFBundleName": "Continuity", "CFBundleExecutable": "Continuity",
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version, "CFBundleVersion": "1",
            "LSBackgroundOnly": true, "LunaEvidenceFolder": root.path,
        ], format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try tool("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", app.path])
        return app
    }

    func report(_ app: URL, version: String) throws -> IPAPreflight {
        let executable = try ApplicationInstall.executableURL(in: app)
        return IPAPreflight(bundleID: bundleID, version: version, build: "1", bundleName: "Continuity.app",
                            displayName: "Continuity", executableName: "Continuity",
                            executableSize: try executable.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
                            executableDigest: try FileDigest.regularFile(executable, limit: 1 << 26),
                            encrypted: false, memberCount: 1, executableCount: 1)
    }

    func catalog(listing version: String) throws -> AppleCatalog {
        let search = try JSONSerialization.data(withJSONObject: ["resultCount": 1, "results": [[
            "kind": "software", "trackId": 1, "bundleId": bundleID, "trackName": "Continuity", "version": version,
        ]]])
        let page = #"<script type="application/json" id="serialized-server-data">{"data":[{"data":{"appPlatforms":["ios"],"lockup":{"adamId":"1","bundleId":"\#(bundleID)","isIOSBinaryMacOSCompatible":true}}}]}</script>"#
        return AppleCatalog(fetch: { _ in search }, fetchProduct: { _ in Data(page.utf8) })
    }

    func setMarker(_ name: String, _ present: Bool) throws {
        let url = root.appendingPathComponent(name)
        if present { try Data().write(to: url) } else { try FileManager.default.removeItem(at: url) }
    }

    func launch(_ app: URL) async throws -> Observation {
        let evidence = root.appendingPathComponent("observation.json")
        try? FileManager.default.removeItem(at: evidence)
        try tool("/usr/bin/open", ["-n", app.path])
        for _ in 0..<200 {
            if let data = try? Data(contentsOf: evidence),
               let value = try? JSONDecoder().decode(Observation.self, from: data) {
                // Let a copy that quits by itself finish before the next step.
                for _ in 0..<100 where !FileManager.default.fileExists(atPath: root.appendingPathComponent("stay").path)
                    && !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                        .allSatisfy(\.hasExited) {
                    try await Task.sleep(for: .milliseconds(50))
                }
                try await Task.sleep(for: .milliseconds(500))
                return value
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw IPAError.installUnconfirmed
    }

    private static let program = """
    import AppKit

    final class Delegate: NSObject, NSApplicationDelegate {
        let folder = URL(fileURLWithPath: Bundle.main.object(forInfoDictionaryKey: "LunaEvidenceFolder") as! String)
        func marker(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
        }
        func applicationDidFinishLaunching(_ notification: Notification) {
            let version = Bundle.main.infoDictionary!["CFBundleShortVersionString"] as! String
            let launches = UserDefaults.standard.integer(forKey: "launches") + 1
            UserDefaults.standard.set(launches, forKey: "launches")
            UserDefaults.standard.synchronize()
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(Bundle.main.bundleIdentifier!)
            try! FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let file = support.appendingPathComponent("ledger")
            let ledger = ((try? String(contentsOf: file, encoding: .utf8)) ?? "")
                .split(separator: "\\n").map(String.init) + [version]
            try! ledger.joined(separator: "\\n").write(to: file, atomically: true, encoding: .utf8)
            let value: [String: Any] = ["version": version, "launches": launches, "ledger": ledger]
            try! JSONSerialization.data(withJSONObject: value)
                .write(to: folder.appendingPathComponent("observation.json"), options: .atomic)
            if !marker("stay") { NSApp.terminate(nil) }
        }
        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            marker("refuse") ? .terminateCancel : .terminateNow
        }
    }

    @main enum Program {
        static func main() {
            let application = NSApplication.shared
            let delegate = Delegate()
            application.delegate = delegate
            withExtendedLifetime(delegate) { application.run() }
        }
    }
    """
}

@discardableResult
private func tool(_ path: String, _ arguments: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitForExit(limit: .seconds(120))
    guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
    return process.terminationStatus
}
