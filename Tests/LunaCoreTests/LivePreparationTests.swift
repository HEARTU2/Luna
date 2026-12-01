import CryptoKit
import Foundation
import Testing
@testable import LunaCore

/// Set `LUNA_LIVE_APP` to a converted `.app` to exercise the transaction against real bytes.
/// The suite is otherwise account-free and offline.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LUNA_LIVE_APP"] != nil))
func liveConvertedAppInstallsReplacesAndConfirms() throws {
    let environment = ProcessInfo.processInfo.environment
    let source = URL(fileURLWithPath: try #require(environment["LUNA_LIVE_APP"]))
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }

    let bundleID = try environment["LUNA_LIVE_BUNDLE_ID"] ?? ApplicationInstall.infoValue("CFBundleIdentifier", in: source)
    let version = try ApplicationInstall.infoValue("CFBundleShortVersionString", in: source)
    let build = try ApplicationInstall.infoValue("CFBundleVersion", in: source)
    let report = IPAPreflight(bundleID: bundleID, version: version, build: build,
                              bundleName: "Live.app", displayName: "Live", executableName: "Live",
                              executableSize: 1, executableDigest: SHA256.hash(data: Data([1])),
                              encrypted: true, memberCount: 1, executableCount: 1)

    let registry = InstallRegistry(url: folder.appendingPathComponent("Support/installs.json"))
    let scanner = InstalledAppScanner(roots: [folder], registered: { registry.records() })
    let final = try ApplicationInstall.install(source, named: "Live", in: folder) { copy in
        try ApplicationInstall.verifyCopy(copy, against: source, report: report)
    }
    try registry.add(path: final, bundleID: bundleID)
    let app = try #require(scanner.scan().apps.first)
    let executable = try ApplicationInstall.executableURL(in: final)
    let digest = try FileDigest.regularFile(executable, limit: 512 * 1024 * 1024)
    let size = (try executable.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    #expect(scanner.confirm(app, bundleID: bundleID,
                            executableName: executable.lastPathComponent, executableDigest: digest, limit: size))

    let again = try ApplicationInstall.install(source, named: "Live", replacing: final) { copy in
        try ApplicationInstall.verifyCopy(copy, against: source, report: report)
    }
    #expect(again == final)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".luna-") }
    #expect(leftovers.isEmpty)
}
