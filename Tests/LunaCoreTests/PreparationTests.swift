import CryptoKit
import Foundation
import Testing
@testable import LunaCore

@Test func enrollmentIsReadyOnlyWithAPrivateOwnedSnapshot() throws {
    try withFolder { folder in
        let paths = PreparationPaths(support: folder)
        try paths.make()
        #expect(Enrollment.state(paths).status == .missing)
        try (Data("UFENRS1\0".utf8) + Data(repeating: 7, count: 56)).write(to: paths.snapshot)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.snapshot.path)
        #expect(Enrollment.state(paths).status == .ready)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: paths.snapshot.path)
        #expect(Enrollment.state(paths).status == .unusable)
        try Enrollment.remove(paths)
        #expect(Enrollment.state(paths).status == .missing)
    }
}

@Test func installRegistryKeepsOnlyPresentPaths() throws {
    try withFolder { folder in
        let app = folder.appendingPathComponent("One.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)
        let registry = InstallRegistry(url: folder.appendingPathComponent("Support/installs.json"))
        try registry.add(path: app, bundleID: "example.one")
        #expect(registry.records().map(\.path) == [app.standardizedFileURL.path])
        try registry.add(path: app, bundleID: "example.one")
        #expect(registry.records().count == 1)
        try registry.remove(path: app)
        #expect(registry.records().isEmpty)
    }
}

@Test func inventoryFindsAConvertedMacLayoutOnlyWhenRegistered() throws {
    try withFolder { folder in
        let app = try makeMacApp(named: "Converted", id: "example.converted", version: "1.0", in: folder)
        #expect(InstalledAppScanner(roots: [folder]).scan().apps.isEmpty)
        let registry = InstallRegistry(url: folder.appendingPathComponent("Support/installs.json"))
        // Existing registries still load and require the same identifier and path.
        let legacy = InstallRegistry.Record(path: app.standardizedFileURL.path, bundleID: "example.converted")
        try LocalStore(url: folder.appendingPathComponent("Support/installs.json")).save([legacy])
        let scanner = InstalledAppScanner(roots: [folder], registered: { registry.records() })
        let found = try #require(scanner.scan().apps.first)
        #expect(found.bundleID == "example.converted")
        #expect(found.layout == .contents)
        #expect(scanner.revalidate(found))
        try registry.add(path: app, bundleID: "example.converted")
        let renamed = folder.appendingPathComponent("Renamed.app")
        try FileManager.default.moveItem(at: app, to: renamed)
        _ = try makeMacApp(named: "Converted", id: "example.converted", version: "1.0", in: folder)
        #expect(scanner.scan().apps.map { $0.bundleURL.lastPathComponent } == ["Renamed.app"])
    }
}

@Test func installsUseSanitizedUniqueNamesAndReplaceInPlace() throws {
    try withFolder { folder in
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Control.app"),
                                                withIntermediateDirectories: false)
        let first = try makeMacApp(named: "Source One", id: "example.control", version: "1.0", in: folder)
        let final = try ApplicationInstall.install(first, named: "Control: App", in: folder) { _ in }
        #expect(final.lastPathComponent == "Control App.app")
        let secondInstall = try ApplicationInstall.install(first, named: "Control: App", in: folder) { _ in }
        #expect(secondInstall.lastPathComponent == "Control App 2.app")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix(".luna-") }.isEmpty)

        let second = try makeMacApp(named: "Source Two", id: "example.control", version: "2.0", in: folder)
        let replaced = try ApplicationInstall.install(second, named: "Control App", replacing: final) { _ in }
        #expect(replaced == final)
        try Data("2.0".utf8).write(to: final.appendingPathComponent("Contents/MacOS/Control"))
        let executable = try String(contentsOf: final.appendingPathComponent("Contents/MacOS/Control"), encoding: .utf8)
        #expect(executable == "2.0")
        #expect(FileManager.default.fileExists(atPath: first.path))
    }
}

@Test func extractInstallsOnlyThePinnedMember() throws {
    try withFolder { folder in
        let source = folder.appendingPathComponent("source/root", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("binary".utf8).write(to: source.appendingPathComponent("tool"))
        let archive = folder.appendingPathComponent("release.tar.gz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.currentDirectoryURL = folder.appendingPathComponent("source")
        tar.arguments = ["-czf", archive.path, "root/tool"]
        try tar.run()
        tar.waitForExit(limit: .seconds(120))
        try #require(tar.terminationStatus == 0)
        let output = folder.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        try Helpers.extract(archive, member: "root/tool", to: output)
        #expect(try Data(contentsOf: output.appendingPathComponent("tool")) == Data("binary".utf8))
    }
}

@Test func unfairPlayReceivesExplicitPrivatePathsAndReportsJSON() throws {
    try withFolder { folder in
        let log = folder.appendingPathComponent("arguments")
        let helper = folder.appendingPathComponent("unfairplay")
        try Data("""
        #!/bin/sh
        if [ "$1" = "--version" ]; then printf '%s\\n' 'unfairplay version v0.4.0'; exit 0; fi
        printf '%s\\n' "$@" >> '\(log.path)'
        case "$1" in
        decrypt) printf '%s\\n' '{"success":true,"plaintext_verified":true}'; exit 0 ;;
        convert-decrypted-ipa-macos) printf '%s\\n' '{"signature_verified":true,"converted_images":2}'; exit 0 ;;
        setup) printf '%s\\n' '{"success":true}'; exit 0 ;;
        esac
        exit 1
        """.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let tool = UnfairPlay(executable: helper, check: { _ in })
        let ipa = folder.appendingPathComponent("input.ipa")
        let output = folder.appendingPathComponent("output.ipa")
        try Data([1]).write(to: ipa)
        try Data([1]).write(to: output)
        let report = folder.appendingPathComponent("report.json")
        let models = folder.appendingPathComponent("models")
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: false)
        #expect(try tool.decrypt(ipa, models: models, to: output, report: report).plaintextVerified)
        let app = folder.appendingPathComponent("App.app")
        #expect(try tool.convert(decrypted: output, to: app).signatureVerified)
        try tool.setUp(snapshot: ipa, ipa: ipa, models: models)
        let calls = try String(contentsOf: log, encoding: .utf8)
        #expect(calls.contains("--model\n\(models.path)"))
        #expect(calls.contains("--report\n\(report.path)"))
        #expect(calls.contains("--output\n\(app.path)"))
        #expect(calls.contains("--enrollment\n\(ipa.path)"))
    }
}

@Test func unfairPlayNamesMissingModelsAndEnrollment() throws {
    try withFolder { folder in
        let helper = folder.appendingPathComponent("unfairplay")
        func make(_ message: String) throws -> UnfairPlay {
            try Data("""
            #!/bin/sh
            if [ "$1" = "--version" ]; then printf '%s\\n' 'unfairplay version v0.4.0'; exit 0; fi
            printf '%s\\n' 'error: \(message)' >&2
            exit 1
            """.utf8).write(to: helper)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
            return UnfairPlay(executable: helper, check: { _ in })
        }
        let models = folder.appendingPathComponent("models")
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: false)
        let output = folder.appendingPathComponent("out.ipa")
        #expect(throws: UnfairPlayError.missingModel) {
            try make("FairPlay model registry has no model for selector 1").decrypt(
                folder.appendingPathComponent("in.ipa"), models: models, to: output,
                report: folder.appendingPathComponent("report.json"))
        }
        #expect(throws: UnfairPlayError.missingEnrollment) {
            try make("no saved enrollment models; run unfairplay setup").decrypt(
                folder.appendingPathComponent("in.ipa"), models: models, to: output,
                report: folder.appendingPathComponent("report.json"))
        }
    }
}

@Test func interruptedSwapsPreservePreviousAndAmbiguousCopies() throws {
    try withFolder { folder in
        let manager = FileManager.default
        func stage(_ name: String, _ contents: String) throws -> URL {
            let url = folder.appendingPathComponent(name, isDirectory: true)
            try manager.createDirectory(at: url, withIntermediateDirectories: false)
            try Data(contents.utf8).write(to: url.appendingPathComponent("marker"))
            return url
        }
        let final = folder.appendingPathComponent("Final.app")
        let token = UUID().uuidString
        let old = try stage(".luna-old-\(token)-Final.app", "old")
        let new = try stage(".luna-new-\(token)-Final.app", "new")
        #expect(ApplicationInstall.recover(in: folder) == 1)
        #expect(try String(contentsOf: final.appendingPathComponent("marker"), encoding: .utf8) == "old")
        #expect(!manager.fileExists(atPath: old.path))
        #expect(manager.fileExists(atPath: new.path))
        let retained = try stage(".luna-old-\(UUID().uuidString)-Final.app", "backup")
        #expect(ApplicationInstall.recover(in: folder) == 0)
        #expect(manager.fileExists(atPath: retained.path))
        try manager.removeItem(at: final)
        let second = try stage(".luna-old-\(UUID().uuidString)-Final.app", "other")
        #expect(ApplicationInstall.recover(in: folder) == 0)
        #expect(manager.fileExists(atPath: retained.path))
        #expect(manager.fileExists(atPath: second.path))
        #expect(!manager.fileExists(atPath: final.path))
    }
}

@Test func journaledReplacementRetainsBackupAndReceipt() throws {
    try withFolder { folder in
        let old = try makeMacApp(named: "Old", id: "example.control", version: "1.0", in: folder)
        let source = try makeMacApp(named: "New", id: "example.control", version: "2.0", in: folder)
        let receipt = OperationReceipt(bundleID: "example.control", name: "Control", previous: nil,
                                       version: "2.0", build: "2")
        let journal = OperationJournal(directory: folder.appendingPathComponent("receipts"), id: receipt.id)
        _ = try ApplicationInstall.install(source, named: "Control", replacing: old,
                                           journal: journal, receipt: receipt) { _ in }
        let saved = try #require(journal.load())
        #expect(saved.stage == "replacement placed")
        #expect(saved.outcome == "confirmation pending")
        let backup = try #require(saved.backup)
        #expect(FileManager.default.fileExists(atPath: backup))
        #expect(try ApplicationInstall.infoValue("CFBundleShortVersionString", in: URL(fileURLWithPath: backup)) == "1.0")
    }
}

@Test func receiptWriteFailureStopsBeforeReplacement() throws {
    try withFolder { folder in
        let old = try makeMacApp(named: "Old", id: "example.control", version: "1.0", in: folder)
        let source = try makeMacApp(named: "New", id: "example.control", version: "2.0", in: folder)
        let blockingFile = folder.appendingPathComponent("not-a-directory")
        try Data().write(to: blockingFile)
        let receipt = OperationReceipt(bundleID: "example.control", name: "Control", previous: nil,
                                       version: "2.0", build: "2")
        let journal = OperationJournal(directory: blockingFile, id: receipt.id)
        #expect(throws: (any Error).self) {
            try ApplicationInstall.install(source, named: "Control", replacing: old,
                                           journal: journal, receipt: receipt) { _ in }
        }
        #expect(try ApplicationInstall.infoValue("CFBundleShortVersionString", in: old) == "1.0")
    }
}

@Test func purchaseUsesTheStoreAndReportsRefusal() throws {
    try withFolder { folder in
        let log = folder.appendingPathComponent("arguments")
        let helper = folder.appendingPathComponent("ipatool")
        try Data("""
        #!/bin/sh
        printf '%s\\n' "$@" >> '\(log.path)'
        printf '%s\\n' '{"success":true,"alreadyOwned":false}'
        """.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        try AppleAcquisition(executable: helper, check: { _ in })
            .purchase(appID: 42, bundleID: "example.paid", preferPad: true)
        let calls = try String(contentsOf: log, encoding: .utf8)
        #expect(calls.contains("purchase"))
        #expect(calls.contains("--app-id\n42"))
        #expect(calls.contains("--platform\nipad"))

        try Data("""
        #!/bin/sh
        printf '%s\\n' '{"error":"purchase required","success":false}' >&2
        exit 1
        """.utf8).write(to: helper)
        #expect(throws: AcquisitionError.license) {
            try AppleAcquisition(executable: helper, check: { _ in })
                .purchase(appID: 42, bundleID: "example.paid", preferPad: true)
        }
    }
}

@Test func licensePolicyOnlyAddsConfirmedFreeApps() {
    #expect(LicensePolicy(price: 0) == .free)
    #expect(LicensePolicy(price: 4.99) == .paid)
    #expect(LicensePolicy(price: nil) == .unknown)
    #expect(LicensePolicy(price: -1) == .unknown)
    #expect(LicensePolicy(price: .infinity) == .unknown)
}

@Test func listingPriceSeparatesFreeFromPaid() async throws {
    let records: [[String: Any]] = [
        ["kind": "software", "trackId": 1, "bundleId": "example.free", "trackName": "Free", "price": 0.0],
        ["kind": "software", "trackId": 2, "bundleId": "example.paid", "trackName": "Paid", "price": 7.99],
    ]
    let payload = try JSONSerialization.data(withJSONObject: ["resultCount": records.count, "results": records])
    let fetch: @Sendable (URL) async throws -> Data = { _ in payload }
    let apps = try await AppleCatalog(fetch: fetch).find(CatalogQuery("fixture"))
    #expect(!apps[0].details.isPaid)
    #expect(apps[1].details.isPaid)
}

private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

private func makeMacApp(named name: String, id: String, version: String, in folder: URL) throws -> URL {
    let app = folder.appendingPathComponent(name + ".app", isDirectory: true)
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    let macos = contents.appendingPathComponent("MacOS", isDirectory: true)
    try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: [
        "CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": "Control",
        "CFBundleShortVersionString": version, "CFBundleVersion": "1",
        "CFBundlePackageType": "APPL", "CFBundleSupportedPlatforms": ["MacOSX"],
    ], format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
    let executable = macos.appendingPathComponent("Control")
    try Data(version.utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    return app
}

@Test func reconciliationPreservesInterruptedAndUnmatchedArtifacts() throws {
    try withFolder { folder in
        let manager = FileManager.default
        let operations = folder.appendingPathComponent("operations")
        let backup = folder.appendingPathComponent(".luna-old-\(UUID().uuidString)-Example.app")
        let orphan = folder.appendingPathComponent(".luna-new-\(UUID().uuidString)-Example.app")
        try manager.createDirectory(at: backup, withIntermediateDirectories: true)
        try manager.createDirectory(at: orphan, withIntermediateDirectories: true)
        var receipt = OperationReceipt(bundleID: "example.app", name: "Example", previous: nil, version: "2", build: "2")
        receipt.destination = folder.appendingPathComponent("Example.app").path
        receipt.backup = backup.path
        receipt.stage = "previous displaced"
        try OperationJournal(directory: operations, id: receipt.id).save(receipt)
        let concerns = OperationReconciliation.concerns(directory: operations, applicationFolders: [folder])
        #expect(concerns.count == 2)
        #expect(concerns.contains { $0.contains("previous displaced") })
        #expect(concerns.contains { $0.contains("Unmatched recovery artifact") })
        #expect(manager.fileExists(atPath: backup.path))
        #expect(manager.fileExists(atPath: orphan.path))
        #expect(!manager.fileExists(atPath: receipt.destination!))
        let corrupt = operations.appendingPathComponent("bad.json")
        try Data("not json".utf8).write(to: corrupt)
        #expect(OperationReconciliation.concerns(directory: operations, applicationFolders: [folder]).count == 3)
        #expect(manager.fileExists(atPath: corrupt.path))
    }
}
