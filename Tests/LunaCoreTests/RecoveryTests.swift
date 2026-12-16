import Darwin
import Foundation
import Testing
@testable import LunaCore

// Transaction and recovery behaviour, exercised only on throwaway folders.

@Test func unfairPlayRefusesAHelperThatNoLongerMatchesItsPin() throws {
    try withScratch { folder in
        let marker = folder.appendingPathComponent("ran")
        let helper = folder.appendingPathComponent("unfairplay")
        try Data("#!/bin/sh\n/usr/bin/touch '\(marker.path)'\necho 'unfairplay version v0.4.0'\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        #expect(throws: UnfairPlayError.unverifiedHelper) { try UnfairPlay(executable: helper).checkVersion() }
        #expect(!FileManager.default.fileExists(atPath: marker.path), "an unverified helper was executed")
    }
}

private final class FakeApp: QuittableApp {
    private(set) var hasExited = false
    private(set) var requests = 0
    let obeys: Bool
    init(obeys: Bool) { self.obeys = obeys }
    func terminate() -> Bool {
        requests += 1
        if obeys { hasExited = true }
        return obeys
    }
}

@Test func runningAppsAreAskedToQuitAndReportedWhenTheyStayOpen() {
    let willing = FakeApp(obeys: true)
    let busy = FakeApp(obeys: false)
    #expect(ApplicationInstall.requestQuit([willing], grace: .milliseconds(50)))
    #expect(!ApplicationInstall.requestQuit([willing, busy], grace: .milliseconds(50)))
    // One polite request. The protocol offers no way to force an app closed.
    #expect(busy.requests == 1)
    #expect(ApplicationInstall.requestQuit([], grace: .zero))
}

@Test func failedPlacementRestoresThePreviousCopyAndRecordsIt() throws {
    try withTransaction { transaction in
        let before = try snapshot(transaction.previous)
        let journal = transaction.journal { receipt, url in
            try persist(receipt, url)
            if receipt.stage == "previous displaced" { try transaction.removeStagedCopy() }
        }
        #expect(throws: ApplicationInstallError.copyFailed) { try transaction.replace(journal: journal) }
        #expect(try snapshot(transaction.previous) == before)
        let saved = try #require(journal.load())
        #expect(saved.stage == "previous copy restored")
        #expect(saved.outcome == "failed")
        #expect(saved.backup == nil)
        #expect(try transaction.hiddenCopies().isEmpty)
        // The app is exactly as it was, so nothing needs inspecting and the app isn't blocked.
        #expect(!saved.needsInspection)
        #expect(OperationReconciliation.concerns(directory: journal.url.deletingLastPathComponent(),
                                                 applicationFolders: [transaction.applications]).isEmpty)
    }
}

/// A failure before the installed copy is touched, such as a full disk or an app that was reopened,
/// must not leave the app marked as needing recovery.
@Test(arguments: ["source missing", "verification refused", "target running"], [true, false])
func aFailureBeforePlacementNeedsNoRecovery(reason: String, replacing: Bool) throws {
    try withTransaction { transaction in
        let before = try snapshot(transaction.previous)
        let journal = transaction.journal(persist)
        let source = reason == "source missing" ? transaction.root.appendingPathComponent("Absent.app") : transaction.source
        let expected: ApplicationInstallError = switch reason {
        case "source missing": .copyFailed
        case "verification refused": .invalidApp
        default: .targetRunning
        }
        #expect(throws: expected) {
            try ApplicationInstall.install(source, named: "Fresh", replacing: replacing ? transaction.previous : nil,
                                           in: transaction.applications, journal: journal, receipt: transaction.receipt,
                                           beforePlacement: {
                if reason == "target running" { throw ApplicationInstallError.targetRunning }
            }) { _ in
                if reason == "verification refused" { throw ApplicationInstallError.invalidApp }
            }
        }
        let saved = try #require(journal.load())
        #expect(!saved.needsInspection)
        #expect(saved.backup == nil)
        #expect(!OperationReceipt.closing(saved: saved, current: transaction.receipt, placementStarted: true).reachedApplications)
        #expect(OperationReconciliation.concerns(directory: journal.url.deletingLastPathComponent(),
                                                 applicationFolders: [transaction.applications]).isEmpty)
        #expect(try snapshot(transaction.previous) == before)
    }
}

@Test func failedRestoreKeepsTheBackupAndSaysSo() throws {
    try withTransaction { transaction in
        let before = try snapshot(transaction.previous)
        let journal = transaction.journal { receipt, url in
            try persist(receipt, url)
            guard receipt.stage == "previous displaced" else { return }
            // Something else takes the destination, so neither the new nor the old copy can move there.
            try FileManager.default.createDirectory(at: transaction.previous.appendingPathComponent("intruder"),
                                                    withIntermediateDirectories: true)
        }
        #expect(throws: ApplicationInstallError.restoreFailed) { try transaction.replace(journal: journal) }
        let saved = try #require(journal.load())
        #expect(saved.stage == "restore failed")
        #expect(saved.needsInspection)
        let backup = URL(fileURLWithPath: try #require(saved.backup))
        #expect(try snapshot(backup) == before)
    }
}

@Test(arguments: ["prepared", "setup or import", "downloading", "validating package", "preparing app"])
func anInterruptionBeforePlacementNeedsNoInspection(stage: String) throws {
    try withScratch { folder in
        var receipt = OperationReceipt(bundleID: "example.early", name: "Example", previous: nil,
                                       version: "", build: "")
        receipt.stage = stage
        let journal = OperationJournal(directory: folder, id: receipt.id)
        try journal.save(receipt)
        #expect(!receipt.needsInspection)
        #expect(receipt.interruptedBeforePlacement)
        #expect(OperationReconciliation.concerns(directory: folder, applicationFolders: []).isEmpty)
    }
}

@Test func anUnreadableRecordAfterPlacementBeganStillNeedsInspection() {
    let current = OperationReceipt(bundleID: "example.app", name: "Example", previous: nil, version: "2", build: "2")
    let lost = OperationReceipt.closing(saved: nil, current: current, placementStarted: true)
    #expect(lost.reachedApplications)
    #expect(lost.receipt.needsInspection)

    let early = OperationReceipt.closing(saved: current, current: current, placementStarted: true)
    #expect(!early.reachedApplications)

    var placed = current
    placed.destination = "/example/Applications/Example.app"
    #expect(OperationReceipt.closing(saved: placed, current: current, placementStarted: true).reachedApplications)
    #expect(!OperationReceipt.closing(saved: nil, current: current, placementStarted: false).reachedApplications)
}

@Test func reconciliationSaysWhenARecordedCopyIsMissing() throws {
    try withScratch { folder in
        let present = folder.appendingPathComponent("Example.app")
        try FileManager.default.createDirectory(at: present, withIntermediateDirectories: false)
        var receipt = OperationReceipt(bundleID: "example.app", name: "Example", previous: nil, version: "2", build: "2")
        receipt.destination = present.path
        receipt.backup = folder.appendingPathComponent(".luna-old-gone-Example.app").path
        receipt.stage = "replacement placed"
        let operations = folder.appendingPathComponent("operations")
        try OperationJournal(directory: operations, id: receipt.id).save(receipt)
        let concern = try #require(OperationReconciliation.concerns(directory: operations,
                                                                    applicationFolders: [folder]).first)
        #expect(concern.contains("Example.app (present)"))
        #expect(concern.contains(".luna-old-gone-Example.app (not found)"))
    }
}

// MARK: Acceptance of failures

/// Fails one particular receipt write. Whatever happens, the earlier copy must survive intact.
@Test(arguments: ["prepared", "staged and verified", "previous displaced", "replacement placed"])
func aFailedReceiptWriteNeverLosesThePreviousCopy(stage: String) throws {
    try withTransaction { transaction in
        let before = try snapshot(transaction.previous)
        let new = try snapshot(transaction.source)
        let journal = transaction.journal { receipt, url in
            if receipt.stage == stage { throw CocoaError(.fileWriteOutOfSpace) }
            try persist(receipt, url)
        }
        #expect(throws: (any Error).self) { try transaction.replace(journal: journal) }
        if stage == "replacement placed" {
            // The new copy is already in place. The old one is retained and the receipt stays open.
            #expect(try snapshot(transaction.previous) == new)
            let saved = try #require(journal.load())
            #expect(saved.needsInspection)
            #expect(try snapshot(URL(fileURLWithPath: try #require(saved.backup))) == before)
        } else {
            #expect(try snapshot(transaction.previous) == before)
            #expect(try transaction.hiddenCopies().isEmpty)
        }
    }
}

@Test func aFailedFinalReceiptWriteKeepsTheBackupAndFlagsTheNextLaunch() throws {
    try withTransaction { transaction in
        let before = try snapshot(transaction.previous)
        let journal = transaction.journal { receipt, url in
            if receipt.stage == "confirmed" { throw CocoaError(.fileWriteOutOfSpace) }
            try persist(receipt, url)
        }
        try transaction.replace(journal: journal)
        var confirmed = try #require(journal.load())
        confirmed.stage = "confirmed"
        confirmed.outcome = "replacement confirmed"
        #expect(throws: (any Error).self) { try journal.save(confirmed) }
        let saved = try #require(journal.load())
        #expect(saved.stage == "replacement placed")
        #expect(saved.needsInspection)
        let concerns = OperationReconciliation.concerns(directory: journal.url.deletingLastPathComponent(),
                                                        applicationFolders: [transaction.applications])
        #expect(concerns.count == 1)
        #expect(try snapshot(URL(fileURLWithPath: try #require(saved.backup))) == before)
    }
}

@Test(arguments: ["source missing", "verification refused", "folder not writable", "protected at placement"])
func aReplacementThatCannotProceedLeavesTheInstalledCopy(reason: String) throws {
    try withTransaction { transaction in
        let before = try snapshot(transaction.previous)
        let manager = FileManager.default
        let source = reason == "source missing" ? transaction.root.appendingPathComponent("Absent.app") : transaction.source
        if reason == "folder not writable" {
            try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: transaction.applications.path)
        }
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: transaction.applications.path) }
        #expect(throws: (any Error).self) {
            try ApplicationInstall.install(source, named: "Control", replacing: transaction.previous,
                                           beforePlacement: {
                if reason == "protected at placement" { throw IPAError.protectedApp }
            }, verify: { _ in
                if reason == "verification refused" { throw ApplicationInstallError.invalidApp }
            })
        }
        #expect(try snapshot(transaction.previous) == before)
        #expect(try transaction.hiddenCopies().isEmpty)
    }
}

@Test func aSecondCopyStopsAnUpdateAndARetainedBackupIsNotACopy() throws {
    try withTransaction { transaction in
        for (app, version) in [(transaction.previous, "1.0"), (transaction.source, "2.0")] {
            try markAsMobile(app, version: version)
        }
        let scanner = InstalledAppScanner(roots: [transaction.applications])
        let first = try #require(scanner.scan().apps.first)
        #expect(scanner.isUniqueCurrentCopy(first, requiringCompleteInventory: true))
        try transaction.replace(journal: transaction.journal(persist))
        // The hidden backup stays on disk without appearing as a second installation.
        #expect(try transaction.hiddenCopies().count == 1)
        let current = try #require(scanner.scan().apps.first)
        #expect(scanner.scan().apps.count == 1)
        #expect(current.version == "2.0")
        #expect(scanner.isUniqueCurrentCopy(current, requiringCompleteInventory: true))
        try FileManager.default.copyItem(at: transaction.previous,
                                         to: transaction.applications.appendingPathComponent("Control copy.app"))
        #expect(!scanner.isUniqueCurrentCopy(current, requiringCompleteInventory: true))
    }
}

@Test func aPlacedBundleWithAContentsFolderCanBeConfirmed() throws {
    try withTransaction { transaction in
        try markAsMobile(transaction.previous, version: "1.0")
        let executable = transaction.previous.appendingPathComponent("Contents/MacOS/Control")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let scanner = InstalledAppScanner(roots: [transaction.applications])
        let app = try #require(scanner.scan().apps.first)
        #expect(app.layout == .contents)
        let digest = try FileDigest.regularFile(executable, limit: 1024)
        #expect(scanner.confirm(app, bundleID: "example.control", executableName: "Control",
                                executableDigest: digest, limit: 1024))
        #expect(!scanner.confirm(app, bundleID: "example.control", executableName: "Other",
                                 executableDigest: digest, limit: 1024))
    }
}

#if compiler(>=6.2)
/// `kill` can return before the signal is delivered, so nothing else may run afterwards.
private func endNow() -> Never {
    kill(getpid(), SIGKILL)
    while true { pause() }
}

/// Ends a real child process at each point of a replacement, then restores by hand and compares bytes.
@Test func aKilledProcessLeavesARecoverablePreviousCopy() async throws {
    for point in ["copied", "prepared", "staged and verified", "displaced, unrecorded", "previous displaced",
                  "replacement placed"] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("luna-kill-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let transaction = try Transaction(root: root)
        let before = try snapshot(transaction.previous)
        setenv("LUNA_TEST_KILL_ROOT", root.path, 1)
        setenv("LUNA_TEST_KILL_POINT", point, 1)

        await #expect(processExitsWith: .signal(SIGKILL)) {
            let environment = ProcessInfo.processInfo.environment
            let root = URL(fileURLWithPath: environment["LUNA_TEST_KILL_ROOT"]!)
            let point = environment["LUNA_TEST_KILL_POINT"]!
            // The parent already built the two bundles. Reuse them with a fixed receipt.
            let applications = root.appendingPathComponent("Applications")
            let receipt = OperationReceipt(bundleID: "example.control", name: "Control", previous: nil,
                                           version: "2.0", build: "1")
            let journal = OperationJournal(directory: root.appendingPathComponent("receipts"), id: receipt.id) {
                if point == "displaced, unrecorded", $0.stage == "previous displaced" { endNow() }
                try LocalStore<OperationReceipt>(url: $1).save($0)
                if point == $0.stage { endNow() }
            }
            _ = try? ApplicationInstall.install(root.appendingPathComponent("Source.app"), named: "Control",
                                                replacing: applications.appendingPathComponent("Control.app"),
                                                journal: journal, receipt: receipt) { _ in
                if point == "copied" { endNow() }
            }
        }

        let operations = root.appendingPathComponent("receipts")
        let concerns = OperationReconciliation.concerns(directory: operations,
                                                        applicationFolders: [transaction.applications])
        #expect(!concerns.isEmpty, "\(point): restart reported nothing")
        // Reconciliation reads only.
        let survivors = try ([transaction.previous.lastPathComponent] + transaction.hiddenCopies())
            .map { transaction.applications.appendingPathComponent($0) }
            .filter { (try? snapshot($0)) == before }
        #expect(survivors.count == 1, "\(point): the previous copy is not intact exactly once")

        // Manual recovery: move whatever holds the destination aside, then move the previous copy back.
        let survivor = try #require(survivors.first)
        if survivor != transaction.previous {
            if FileManager.default.fileExists(atPath: transaction.previous.path) {
                try FileManager.default.moveItem(at: transaction.previous,
                                                 to: root.appendingPathComponent("set-aside.app"))
            }
            try FileManager.default.moveItem(at: survivor, to: transaction.previous)
        }
        #expect(try snapshot(transaction.previous) == before, "\(point): restore differs")
    }
}
#endif

@Test func longFileNamesAreCutBetweenCharacters() {
    let name = ApplicationInstall.sanitize("a" + String(repeating: "界", count: 60))
    #expect(name.utf8.count <= 120)
    #expect(name == "a" + String(repeating: "界", count: 39))
    #expect(ApplicationInstall.sanitize("  ..A/B:C ") == "ABC")
}

// MARK: Fixtures

private func persist(_ receipt: OperationReceipt, _ url: URL) throws {
    try LocalStore<OperationReceipt>(url: url).save(receipt)
}

private func withScratch(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

/// Relative path to contents, so two copies can be compared byte for byte.
private func snapshot(_ app: URL) throws -> [String: Data] {
    var files: [String: Data] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: app.path) {
        let url = app.appendingPathComponent(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { continue }
        files[path] = try Data(contentsOf: url)
    }
    return files
}

private struct Transaction: Sendable {
    let root: URL
    let applications: URL
    let previous: URL
    let source: URL
    let receipt: OperationReceipt

    init(root: URL) throws {
        self.root = root
        applications = root.appendingPathComponent("Applications", isDirectory: true)
        previous = applications.appendingPathComponent("Control.app", isDirectory: true)
        source = root.appendingPathComponent("Source.app", isDirectory: true)
        for (app, version) in [(previous, "1.0"), (source, "2.0")] {
            let macos = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
            try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
            try Data("executable \(version)".utf8).write(to: macos.appendingPathComponent("Control"))
            try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": "example.control", "CFBundleExecutable": "Control",
                "CFBundleShortVersionString": version, "CFBundleVersion": "1", "CFBundlePackageType": "APPL",
            ], format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        }
        receipt = OperationReceipt(bundleID: "example.control", name: "Control", previous: nil,
                                   version: "2.0", build: "1")
    }

    func journal(_ write: @escaping @Sendable (OperationReceipt, URL) throws -> Void) -> OperationJournal {
        OperationJournal(directory: root.appendingPathComponent("receipts"), id: receipt.id, write: write)
    }

    @discardableResult
    func replace(journal: OperationJournal) throws -> URL {
        try ApplicationInstall.install(source, named: "Control", replacing: previous,
                                       journal: journal, receipt: receipt) { _ in }
    }

    func hiddenCopies() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: applications.path).filter { $0.hasPrefix(".luna-") }
    }

    func removeStagedCopy() throws {
        for name in try hiddenCopies() where name.hasPrefix(".luna-new-") {
            try FileManager.default.removeItem(at: applications.appendingPathComponent(name))
        }
    }
}

/// Adds the metadata that makes Luna's inventory treat a fixture as an iPhone app.
private func markAsMobile(_ app: URL, version: String) throws {
    try PropertyListSerialization.data(fromPropertyList: [
        "CFBundleIdentifier": "example.control", "CFBundleExecutable": "Control",
        "CFBundleShortVersionString": version, "CFBundleVersion": "1", "CFBundlePackageType": "APPL",
        "LSRequiresIPhoneOS": true,
    ], format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
}

private func withTransaction(_ body: (Transaction) throws -> Void) throws {
    try withScratch { try body(try Transaction(root: $0)) }
}

@Test func sessionLockExcludesTheSameStateAndAllowsIsolatedState() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    do {
        let original = root.appendingPathComponent("Luna")
        let fixture = root.appendingPathComponent("Fixture")
        var first: LunaSessionLock? = try LunaSessionLock(support: original)
        let independent = try LunaSessionLock(support: fixture)
        // A plain Bool: handing the lock itself to #expect can keep it alive past `first = nil`.
        let held = first != nil
        withExtendedLifetime(independent) {
            #expect(held)
            #expect(throws: LunaSessionLock.Failure.inUse) { try LunaSessionLock(support: original) }
        }
        first = nil
        let next = try LunaSessionLock(support: original)
        withExtendedLifetime(next) {
            #expect(throws: LunaSessionLock.Failure.inUse) { try LunaSessionLock(support: original) }
        }
    }
}

@Test func recoveryScopeBlocksTheRecordedAppOrPathAndFailsClosedWithoutIdentity() throws {
    var receipt = OperationReceipt(bundleID: "example.recovery", name: "Example", previous: nil,
                                   version: "2", build: "20")
    receipt.destination = "/Applications/Example.app"
    receipt.stage = "confirmation failed"
    receipt.outcome = "recovery required"
    let scoped = try #require(RecoveryConcern(receipt: receipt))
    #expect(!scoped.blocksAll)
    #expect(scoped.blocks(bundleID: "EXAMPLE.RECOVERY"))
    #expect(scoped.blocks(bundleID: "example.other", path: URL(fileURLWithPath: "/Applications/Example.app")))
    #expect(!scoped.blocks(bundleID: "example.other"))
    receipt.bundleID = ""
    #expect(RecoveryConcern(receipt: receipt)?.blocksAll == true)
}
