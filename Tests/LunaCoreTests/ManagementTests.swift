import CryptoKit
import Foundation
import Testing
@testable import LunaCore

@Test func scheduledChecksRunOnlyWhenDue() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    #expect(!CheckFrequency.manual.isDue(lastCheck: nil, now: now))
    #expect(CheckFrequency.daily.isDue(lastCheck: nil, now: now))
    #expect(!CheckFrequency.daily.isDue(lastCheck: now.addingTimeInterval(-86_000), now: now))
    #expect(CheckFrequency.daily.isDue(lastCheck: now.addingTimeInterval(-86_400), now: now))
    #expect(!CheckFrequency.weekly.isDue(lastCheck: now.addingTimeInterval(-6 * 86_400), now: now))
    #expect(CheckFrequency.weekly.isDue(lastCheck: now.addingTimeInterval(-7 * 86_400), now: now))
    #expect(CheckFrequency.weekly.isDue(lastCheck: now.addingTimeInterval(60), now: now))
}

@Test func updateReportListsNewerVersionsForTheComparedCopyOnly() async throws {
    try await withApplications { root, scanner in
        try install(in: root, name: "Old", id: "example.old", version: "1.0")
        try install(in: root, name: "Current", id: "example.current", version: "2.0")
        try install(in: root, name: "Unlisted", id: "example.unlisted", version: "1.0")
        let listing: @Sendable (URL) async throws -> Data = { _ in
            let records = [("example.old", 11), ("example.current", 12)].map { bundle, id in
                ["kind": "software", "trackId": id, "bundleId": bundle, "trackName": "Fixture", "version": "2.0"]
                    as [String: Any]
            }
            return try JSONSerialization.data(withJSONObject: ["resultCount": records.count, "results": records])
        }
        let catalog = AppleCatalog(fetch: listing, fetchProduct: { _ in throw CatalogError.offline })
        let apps = scanner.scan().apps
        let report = try await UpdateChecker(catalog: catalog, pause: .zero).check(apps, storefront: .us)
        #expect(report.checked == 3)
        #expect(report.unknown == 1)
        #expect(report.updates.map(\.bundleID) == ["example.old"])
        let update = try #require(report.updates.first)
        #expect(update.guidance == .unconfirmed)
        #expect(update.storeURL?.absoluteString == "macappstore://apps.apple.com/us/app/id11")
        let old = try #require(apps.first { $0.bundleID == "example.old" })
        #expect(report.update(for: old) == update)

        try FileManager.default.removeItem(at: old.bundleURL)
        try install(in: root, name: "Old", id: "example.old", version: "2.0")
        let replaced = try #require(scanner.scan().apps.first { $0.bundleID == "example.old" })
        #expect(report.update(for: replaced) == nil)
        #expect(report.summary(applicable: 0).hasPrefix("No newer versions"))
        #expect(report.summary(applicable: 1) == "1 app has a newer version in the US catalog. Unlisted isn’t in the US catalog, so it couldn’t be compared.")
    }
}

@Test func theSummaryNamesAppsThatCouldNotBeCompared() throws {
    let date = Date(timeIntervalSince1970: 2_000_000_000)
    let waymo = UncomparedApp(name: "Waymo", installedVersion: "2.0.0", listedVersion: "157", reason: .differentNumbering)
    let one = UpdateReport(checkedAt: date, storefront: "us", updates: [], checked: 4, unknown: 1, uncompared: [waymo])
    #expect(one.summary(applicable: 0) == "No newer versions apply from the US catalog. Waymo couldn’t be compared: the App Store lists version 157, but this copy says 2.0.0, and those use different numbering.")
    #expect(CatalogVersionStatus.compareCatalog(installed: "2.0.0", listed: "157") == .unknown)

    let other = UncomparedApp(name: "Atlas", installedVersion: "1.0", listedVersion: nil, reason: .ambiguous)
    let two = UpdateReport(checkedAt: date, storefront: "us", updates: [], checked: 4, unknown: 2, uncompared: [waymo, other])
    #expect(two.summary(applicable: 0).hasSuffix("Waymo and Atlas couldn’t be compared. Their App Store versions use different numbering or aren’t listed in the US catalog."))

    // A report saved by an older Luna has only the count; it asks for a fresh check instead of guessing.
    let saved = #"{"checkedAt":0,"storefront":"us","updates":[],"checked":4,"unknown":1}"#
    let old = try JSONDecoder().decode(UpdateReport.self, from: Data(saved.utf8))
    #expect(old.uncompared == nil)
    #expect(old.summary(applicable: 0).hasSuffix("1 of 4 apps couldn’t be compared. Check again to see which."))
    let encoded = try JSONDecoder().decode(UpdateReport.self, from: JSONEncoder().encode(one))
    #expect(encoded == one)
}

@Test func updateGuidanceFollowsMacAvailability() {
    #expect(UpdateGuidance(.listed) == .appStore)
    #expect(UpdateGuidance(.nativeMac) == .appStore)
    #expect(UpdateGuidance(.mobileOnly) == .notOfferedForMac)
    #expect(UpdateGuidance(.unknown) == .unconfirmed)
    #expect(UpdateGuidance.notOfferedForMac.summary.contains("prepares"))
}

@Test func updatesRequireANewerPackageForOneUnprotectedCopy() async throws {
    try await withApplications { root, _ in
        let scanner = InstalledAppScanner(roots: [root], protection: { ProtectedApps(["example.kept"]) })
        try install(in: root, name: "Control", id: "example.control", version: "1.2", build: "5")
        try install(in: root, name: "Kept", id: "example.kept", version: "1.0")
        let app = try #require(scanner.scan().apps.first { $0.bundleID == "example.control" })
        let kept = try #require(scanner.scan().apps.first { $0.name == "Kept" })
        #expect(app.canUpdateFromPackage)
        #expect(!kept.canUpdateFromPackage)
        try scanner.checkUpdate(package("example.control", "1.3", "1"), replacing: app)
        try scanner.checkUpdate(package("example.control", "1.2", "6"), replacing: app)
        for (version, build) in [("1.2", "5"), ("1.2", "4"), ("1.1", "9")] {
            #expect(throws: IPAError.notNewer) {
                try scanner.checkUpdate(package("example.control", version, build), replacing: app)
            }
        }
        #expect(throws: IPAError.wrongApp) {
            try scanner.checkUpdate(package("example.other", "9.0", "1"), replacing: app)
        }
        #expect(throws: IPAError.protectedApp) {
            try scanner.checkUpdate(package("example.kept", "9.0", "1"), replacing: kept)
        }
        #expect(!kept.canMoveToTrash)
        #expect(try #require(try scanner.size(of: app)) > 0)

        try install(in: root, name: "Copy", id: "example.control", version: "1.0")
        #expect(throws: IPAError.updateTargetChanged) {
            try scanner.checkUpdate(package("example.control", "1.3", "1"), replacing: app)
        }
    }
}

@Test func aNewProtectionChoiceInvalidatesEarlierReadings() async throws {
    try await withApplications { root, _ in
        let choice = Choice()
        let scanner = InstalledAppScanner(roots: [root], protection: { choice.value })
        try install(in: root, name: "Control", id: "example.control", version: "1.0")
        let before = try #require(scanner.scan().apps.first)
        #expect(!before.isProtected)
        #expect(scanner.revalidate(before))

        choice.value = ProtectedApps().setting("Example.Control", protected: true)
        #expect(!scanner.revalidate(before))
        #expect(scanner.scan().apps.first?.canMoveToTrash == false)
        #expect(throws: IPAError.protectedApp) {
            try scanner.checkUpdate(package("example.control", "2.0", "1"), replacing: before)
        }

        choice.value = choice.value.setting("example.control", protected: false)
        #expect(choice.value == ProtectedApps())
        #expect(scanner.revalidate(before))
    }
}

private final class Choice: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = ProtectedApps()
    var value: ProtectedApps {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@Test func historyIsPrivateNewestFirstAndBounded() throws {
    try withFolder { folder in
        let url = folder.appendingPathComponent("Support/history.json")
        let history = InstallationHistory(url: url)
        #expect(history.entries().isEmpty)
        for index in 0...InstallationHistory.limit {
            try history.record(HistoryEntry(name: "App \(index)", bundleID: "example.app", version: "1.0",
                                            event: .installed, source: .authorizedIPA,
                                            date: Date(timeIntervalSince1970: TimeInterval(index))))
        }
        let entries = history.entries()
        #expect(entries.count == InstallationHistory.limit)
        #expect(entries.first?.name == "App \(InstallationHistory.limit)")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(mode == 0o600)
        try history.clear()
        #expect(history.entries().isEmpty)

        try Data("not json".utf8).write(to: url)
        #expect(history.entries().isEmpty)
        let aside = url.appendingPathExtension("unreadable")
        #expect(try Data(contentsOf: aside) == Data("not json".utf8))
    }
}

@Test func cleanupRemovesOnlyOldWorkingFolders() throws {
    try withFolder { folder in
        let old = try InstallationPackage(parent: folder)
        try Data("package".utf8).write(to: old.url)
        let unrelated = folder.appendingPathComponent("luna-install.keep-this-longer-name")
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
        let outside = folder.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        let link = folder.appendingPathComponent("luna-install.LINKLINK")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        #expect(InstallationPackage.removeStale(in: folder) == 0)
        #expect(FileManager.default.fileExists(atPath: old.url.path))
        let later = Date.now.addingTimeInterval(2 * 86_400)
        #expect(InstallationPackage.removeStale(in: folder, now: later) == 1)
        #expect(!FileManager.default.fileExists(atPath: old.directory.path))
        for kept in [unrelated, outside, link] { #expect(FileManager.default.fileExists(atPath: kept.path)) }
    }
}

@Test func downloadsNeedRoomBeforeStarting() throws {
    #expect(DiskSpace.needed(forListedBytes: nil) == 1 << 30)
    #expect(DiskSpace.needed(forListedBytes: 1 << 30) == (1 << 30) * 5 / 2)
    #expect(DiskSpace.needed(forListedBytes: .max) == (4 << 30) * 5 / 2)
    try DiskSpace.check(listedBytes: 1 << 20, available: 2 << 30)
    try DiskSpace.check(listedBytes: 1 << 20, available: nil)
    try DiskSpace.check(listedBytes: 1 << 20, available: 0)
    #expect(throws: AcquisitionError.lowSpace(needed: 1 << 30)) {
        try DiskSpace.check(listedBytes: 1 << 20, available: 500)
    }
}

@Test func downloadProgressCountsPartFilesAndOnlyAStallTimesOut() throws {
    try withFolder { folder in
        let destination = folder.appendingPathComponent("fixture.ipa")
        let steady = try helper(in: folder, """
        parts='\(destination.path).tmp.ipatool-parts'
        /bin/mkdir -p "$parts"
        printf 'aaaa' > '\(destination.path).tmp'
        for step in 1 2 3 4 5 6; do
            printf 'bbbbbbbb' >> "$parts/0"
            /bin/sleep 0.3
        done
        /bin/cat "$parts/0" >> '\(destination.path).tmp'
        /bin/rm -r "$parts"
        /bin/mv '\(destination.path).tmp' '\(destination.path)'
        printf '%s\\n' '{"success":true}'
        """)
        var seen: [Int64] = []
        // No single pause comes near the stall limit. It leaves room for a slow start while the whole
        // suite runs in parallel.
        try steady.download(appID: 1, bundleID: "example.app", to: destination, preferPad: true,
                            limits: .init(total: .seconds(30), stall: .seconds(3))) { seen.append($0) }
        // Part files count toward progress. The figure may dip or rise briefly while they are merged.
        #expect((seen.first ?? 0) < (seen.max() ?? 0))
        #expect((seen.max() ?? 0) >= 44)

        try FileManager.default.removeItem(at: destination)
        let stalled = try helper(in: folder, "printf 'a' > '\(destination.path).tmp'\n/bin/sleep 20")
        #expect(throws: AcquisitionError.timeout) {
            try stalled.download(appID: 1, bundleID: "example.app", to: destination, preferPad: true,
                                 limits: .init(total: .seconds(30), stall: .milliseconds(600)))
        }
    }
}

@Test func signingOutRevokesTheHelperSession() throws {
    try withFolder { folder in
        let log = folder.appendingPathComponent("arguments")
        let working = try helper(in: folder, "printf '%s ' \"$@\" > '\(log.path)'\nprintf '%s\\n' '{\"success\":true}'")
        try working.signOut()
        #expect(try String(contentsOf: log, encoding: .utf8).hasSuffix("auth revoke "))
        let failing = try helper(in: folder, "exit 1")
        #expect(throws: AcquisitionError.unavailable) { try failing.signOut() }
    }
}

private func helper(in folder: URL, _ script: String) throws -> AppleAcquisition {
    let url = folder.appendingPathComponent("ipatool")
    try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    return AppleAcquisition(executable: url, check: { _ in })
}

private func package(_ id: String, _ version: String, _ build: String) -> IPAPreflight {
    IPAPreflight(bundleID: id, version: version, build: build, bundleName: "Control.app", displayName: "Control",
                 executableName: "Control", executableSize: 1, executableDigest: SHA256.hash(data: Data([1])),
                 encrypted: false, memberCount: 3, executableCount: 1)
}

@Test func updatesCompareAppsThatNumberThemselvesDifferentlyFromTheStore() async throws {
    try await withApplications { root, _ in
        // Like Waymo: the app says 2.0.0 while the App Store lists 157.
        try install(in: root, name: "Recorded", id: "example.recorded", version: "2.0.0")
        try install(in: root, name: "Dated", id: "example.dated", version: "2.0.0")
        try install(in: root, name: "Stale", id: "example.stale", version: "2.0.0")
        try install(in: root, name: "Sideloaded", id: "example.sideloaded", version: "2.0.0")
        let installed = Date(timeIntervalSince1970: 2_000_000_000)
        let path = { (name: String) in root.appendingPathComponent(name + ".app").path }
        let records = [
            InstallRegistry.Record(path: path("Recorded"), bundleID: "example.recorded", date: installed,
                                   fromAppStore: true, storeVersion: "157"),
            InstallRegistry.Record(path: path("Dated"), bundleID: "example.dated", date: installed, fromAppStore: true),
            InstallRegistry.Record(path: path("Stale"), bundleID: "example.stale",
                                   date: installed.addingTimeInterval(-30 * 86_400), fromAppStore: true),
            InstallRegistry.Record(path: path("Sideloaded"), bundleID: "example.sideloaded", date: installed,
                                   fromAppStore: false),
        ]
        let scanner = InstalledAppScanner(roots: [root], registered: { records })
        let released = ISO8601DateFormatter().string(from: installed.addingTimeInterval(-7 * 86_400))
        let listing: @Sendable (URL) async throws -> Data = { _ in
            let entries: [(String, Int, String)] = [("example.recorded", 1, "158"), ("example.dated", 2, "157"),
                                                    ("example.stale", 3, "157"), ("example.sideloaded", 4, "157")]
            let results = entries.map { bundle, id, version in
                ["kind": "software", "trackId": id, "bundleId": bundle, "trackName": bundle, "version": version,
                 "currentVersionReleaseDate": released] as [String: Any]
            }
            return try JSONSerialization.data(withJSONObject: ["resultCount": results.count, "results": results])
        }
        let catalog = AppleCatalog(fetch: listing, fetchProduct: { _ in throw CatalogError.offline })
        let apps = scanner.scan().apps
        #expect(apps.first { $0.bundleID == "example.recorded" }?.storeVersion == "157")
        let report = try await UpdateChecker(catalog: catalog, pause: .zero).check(apps, storefront: .us)

        // Recorded store version 157 vs listed 158: a real update, found like with like.
        // Stale: installed from the store a month before the current listing was released.
        #expect(report.updates.map(\.bundleID) == ["example.recorded", "example.stale"])
        #expect(report.updates.first?.basis == .storeVersion("157"))
        #expect(report.updates.last?.basis == .releasedAfterInstall)
        let recorded = try #require(apps.first { $0.bundleID == "example.recorded" })
        #expect(report.update(for: recorded) != nil)
        // Dated was installed from the store after 157 came out, so it is current.
        // Only the copy from an IPA file, with nothing to go on, can't be compared.
        #expect(report.unknown == 1)
        #expect(report.uncompared?.map(\.name) == ["Sideloaded"])

        // After Luna updates them, both still call themselves 2.0.0. The saved result must not
        // keep offering the update it just installed.
        let updatedAt = Date.now.addingTimeInterval(60)
        let afterUpdate = [
            InstallRegistry.Record(path: path("Recorded"), bundleID: "example.recorded", date: updatedAt,
                                   fromAppStore: true, storeVersion: "158"),
            InstallRegistry.Record(path: path("Stale"), bundleID: "example.stale", date: updatedAt, fromAppStore: true),
        ]
        let updated = InstalledAppScanner(roots: [root], registered: { afterUpdate }).scan().apps
        #expect(updated.allSatisfy { report.update(for: $0) == nil })
    }
}

@Test func aCopyDisplacedByAnUpdateNeverCountsAsTheStoreDownload() throws {
    try withFolder { folder in
        let registry = InstallRegistry(url: folder.appendingPathComponent("installs.json"))
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        let store = LocalStore<[InstallRegistry.Record]>(url: folder.appendingPathComponent("installs.json"))
        // As an update saved them before 1.0.0: the displaced copy, then the new one moments later.
        try store.save([
            InstallRegistry.Record(path: "/Applications/App.app", bundleID: "example.app", date: date),
            InstallRegistry.Record(path: "/Applications/App.app", bundleID: "example.app", date: date.addingTimeInterval(0.01)),
        ])
        try registry.adoptHistory([
            HistoryEntry(name: "App", bundleID: "example.app", version: "2", event: .updated,
                         source: .appleDownload, date: date.addingTimeInterval(1)),
        ])
        #expect(registry.records().map(\.fromAppStore) == [nil, true])
    }
}

@Test func olderInstallRecordsLearnTheirSourceFromHistory() throws {
    try withFolder { folder in
        let registry = InstallRegistry(url: folder.appendingPathComponent("installs.json"))
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        let store = LocalStore<[InstallRegistry.Record]>(url: folder.appendingPathComponent("installs.json"))
        try store.save([
            InstallRegistry.Record(path: "/Applications/Store.app", bundleID: "example.store", date: date),
            InstallRegistry.Record(path: "/Applications/File.app", bundleID: "example.file", date: date),
            InstallRegistry.Record(path: "/Applications/Other.app", bundleID: "example.other", date: date),
        ])
        try registry.adoptHistory([
            HistoryEntry(name: "Store", bundleID: "example.store", version: "1", event: .installed,
                         source: .appleDownload, date: date.addingTimeInterval(1)),
            HistoryEntry(name: "File", bundleID: "example.file", version: "1", event: .installed,
                         source: .authorizedIPA, date: date),
            HistoryEntry(name: "Other", bundleID: "example.other", version: "1", event: .installed,
                         source: .appleDownload, date: date.addingTimeInterval(-86_400)),
        ])
        let records = registry.records()
        #expect(records.map(\.fromAppStore) == [true, false, nil])
    }
}

private func install(in root: URL, name: String, id: String, version: String, build: String = "1") throws {
    let app = root.appendingPathComponent(name + ".app")
    let inner = app.appendingPathComponent("Wrapper/Inner.app")
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent("WrappedBundle").path,
                                               withDestinationPath: "Wrapper/Inner.app")
    try PropertyListSerialization.data(fromPropertyList: [
        "CFBundleIdentifier": id, "CFBundleName": name, "CFBundleShortVersionString": version,
        "CFBundleVersion": build, "CFBundlePackageType": "APPL", "CFBundleSupportedPlatforms": ["iPhoneOS"],
    ], format: .xml, options: 0).write(to: inner.appendingPathComponent("Info.plist"))
}

private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

private func withApplications(_ body: (URL, InstalledAppScanner) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder, InstalledAppScanner(roots: [folder]))
}

@Test func inventoryExportsUseAnAllowlistAndQuoteSpreadsheetFormulas() async throws {
    try await withApplications { root, _ in
        try install(in: root, name: "Example", id: "example.export", version: "1.2", build: "7")
        let scanner = InstalledAppScanner(roots: [root], protection: { ProtectedApps(["example.export"]) })
        let apps = scanner.scan().apps
        let note = "=1+1, \"quoted\"\nSecond line"
        let plain = try InventoryExport.csv.encode(apps)
        #expect(!String(decoding: plain, as: UTF8.self).contains("Compatibility Note"))
        let csv = String(decoding: try InventoryExport.csv.encode(apps, notes: ["example.export": note]), as: UTF8.self)
        #expect(csv.contains("\"Yes\""))
        #expect(csv.contains("\"'=1+1, \"\"quoted\"\"\nSecond line\""))
        let json = try InventoryExport.json.encode(apps, notes: ["example.export": note])
        let rows = try #require(JSONSerialization.jsonObject(with: json) as? [[String: Any]])
        #expect(rows.count == 1)
        #expect(rows[0]["compatibilityNote"] as? String == note)
        #expect(rows[0]["protected"] as? Bool == true)
        #expect(rows[0]["bundleURL"] == nil)
        #expect(!String(decoding: json, as: UTF8.self).contains(root.path))
    }
}

@Test func bundleStorageIgnoresLinksToOutsideFilesAndCountsHardLinksOnce() async throws {
    try await withApplications { root, scanner in
        try install(in: root, name: "Storage", id: "example.storage", version: "1.0")
        let app = try #require(scanner.scan().apps.first)
        let payload = app.bundleURL.appendingPathComponent("bytes")
        try Data(repeating: 59, count: 65_536).write(to: payload)
        let original = try #require(try scanner.size(of: app))
        let manager = FileManager.default
        try manager.linkItem(at: payload, to: app.bundleURL.appendingPathComponent("hard-link"))
        let outside = root.appendingPathComponent("Outside")
        try manager.createDirectory(at: outside, withIntermediateDirectories: false)
        try Data(repeating: 62, count: 524_288).write(to: outside.appendingPathComponent("private"))
        try manager.createSymbolicLink(at: app.bundleURL.appendingPathComponent("directory-link"), withDestinationURL: outside)
        try manager.createSymbolicLink(at: app.bundleURL.appendingPathComponent("file-link"),
                                       withDestinationURL: outside.appendingPathComponent("private"))
        #expect(try scanner.size(of: app) == original)
    }
}

@Test func releaseDiscoveryOrdersSemverAndUsesOnlyTheConfiguredGitHubRepository() throws {
    let stable = try #require(SemanticVersion("v0.4.0+build.01"))
    #expect(stable == SemanticVersion("0.4.0"))
    #expect(SemanticVersion("v") == nil)
    #expect(SemanticVersion("0.4.0-rc.01") == nil)
    #expect(SemanticVersion("0.4.0+/") == nil)
    #expect(SemanticVersion("0.4.0-rc.9")! < SemanticVersion("0.4.0-rc.10")!)
    #expect(SemanticVersion("0.4.0-rc.10")! < stable)
    #expect(ReleaseRepository("https://example.com/private") == nil)
    #expect(ReleaseRepository("sample/../private") == nil)
    let repository = try #require(ReleaseRepository("example/synthetic"))
    let data = Data("""
    [
      {"tag_name":"v1.0.0-rc.2","body":"Preview","prerelease":true,"draft":false},
      {"tag_name":"v9.0.0","body":"Draft","prerelease":false,"draft":true},
      {"tag_name":"v0.6.0","body":"Stable release","prerelease":false,"draft":false,"html_url":"https://example.invalid"},
      {"tag_name":"v1.0.0-rc.12","body":"Release candidate","prerelease":true,"draft":false}
    ]
    """.utf8)
    let stableResult = try #require(try repository.select(data, current: stable, includingPrereleases: false))
    #expect(stableResult.tag == "v0.6.0")
    #expect(stableResult.url.absoluteString == "https://github.com/example/synthetic/releases/tag/v0.6.0")
    let previewResult = try #require(try repository.select(data, current: stable, includingPrereleases: true))
    #expect(previewResult.isPrerelease)
    #expect(previewResult.notes == "Release candidate")
}

@Test func terminalEarlyReceiptsAndReceiptReadDoNotMoveFiles() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var receipt = OperationReceipt(bundleID: "example.early", name: "Example", previous: nil, version: "", build: "")
    receipt.startedAt = .now
    receipt.source = .authorizedIPA
    receipt.stage = "validating package"
    let journal = OperationJournal(directory: directory, id: receipt.id)
    try journal.save(receipt)
    #expect(journal.load()?.startedAt != nil)
    // No destination was recorded, so no application folder changed and there is nothing to inspect.
    #expect(OperationReconciliation.concerns(directory: directory, applicationFolders: []).isEmpty)
    receipt.stage = "stopped before installation"
    receipt.outcome = "cancelled"
    try journal.save(receipt)
    #expect(OperationReconciliation.concerns(directory: directory, applicationFolders: []).isEmpty)
    #expect(OperationJournal.recent(in: directory).first?.source == .authorizedIPA)
    try Data("broken".utf8).write(to: journal.url)
    #expect(journal.load() == nil)
    #expect(FileManager.default.fileExists(atPath: journal.url.path))
}

@Test func batchEligibilityRejectsProtectedIncomparableAndLegacyReports() async throws {
    try await withApplications { root, scanner in
        try install(in: root, name: "Fixture", id: "example.batch", version: "1.2")
        let app = try #require(scanner.scan().apps.first)
        func update(_ listed: String, supported: Bool?) -> AvailableUpdate {
            AvailableUpdate(bundleID: "example.batch", appID: 1, name: "Fixture", installedVersion: "1.2",
                            listedVersion: listed, storefront: "us", guidance: .appStore, supportsBatch: supported)
        }
        #expect(update("1.3", supported: true).isBatchCandidate(for: app))
        #expect(!update("12", supported: true).isBatchCandidate(for: app))
        #expect(!update("1.3", supported: nil).isBatchCandidate(for: app))
        #expect(!update("1.3", supported: false).isBatchCandidate(for: app))
        let protectedScanner = InstalledAppScanner(roots: [root], protection: { ProtectedApps(["example.batch"]) })
        let protectedApp = try #require(protectedScanner.scan().apps.first)
        #expect(!update("1.3", supported: true).isBatchCandidate(for: protectedApp))

        try install(in: root, name: "Second Copy", id: "example.batch", version: "1.2")
        #expect(!scanner.isUniqueCurrentCopy(app, requiringCompleteInventory: true))
    }
}

@Test func replacementVetoRunsAfterStagingBeforeThePreviousBundleIsMoved() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: root) }
    let previous = root.appendingPathComponent("Previous.app")
    let new = root.appendingPathComponent("New.app")
    try manager.createDirectory(at: previous, withIntermediateDirectories: true)
    try manager.createDirectory(at: new, withIntermediateDirectories: true)
    try Data("old".utf8).write(to: previous.appendingPathComponent("identity"))
    try Data("new".utf8).write(to: new.appendingPathComponent("identity"))
    var verified = false
    #expect(throws: IPAError.protectedApp) {
        try ApplicationInstall.install(new, named: "Previous", replacing: previous, beforePlacement: {
            #expect(verified)
            throw IPAError.protectedApp
        }, verify: { staged in
            #expect((try? String(contentsOf: staged.appendingPathComponent("identity"), encoding: .utf8)) == "new")
            verified = true
        })
    }
    #expect(try String(contentsOf: previous.appendingPathComponent("identity"), encoding: .utf8) == "old")
    #expect(try manager.contentsOfDirectory(atPath: root.path).sorted() == ["New.app", "Previous.app"])
}

@Test func lunaReleaseRateLimitsAndPreservesPublicationDate() throws {
    let now = Date(timeIntervalSince1970: 100)
    #expect(ReleaseCheckError.fromHTTP(status: 429, reset: nil, retryAfter: "30", remaining: nil, now: now)
            == .rateLimited(Date(timeIntervalSince1970: 130)))
    let source = Data("""
        [{"tag_name":"v1.1.0","body":"Notes","draft":false,"prerelease":false,
          "published_at":"2026-11-10T09:00:00Z"}]
        """.utf8)
    let repository = try #require(ReleaseRepository("sample/luna"))
    let current = try #require(SemanticVersion("1.0.0"))
    let found = try repository.select(source, current: current, includingPrereleases: false)
    #expect(found?.publishedAt != nil)
}
