import CryptoKit
import Foundation
import Testing
@testable import LunaCore

/// A small signed app in a real disk image, so the updater's checks run offline.
private struct UpdateFixture {
    let folder: URL
    let image: URL
    let key = Curve25519.Signing.PrivateKey()

    init(version: String = "9.9.9", identifier: String = "app.luna.updater-test") throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let content = folder.appendingPathComponent("content", isDirectory: true)
        let app = content.appendingPathComponent("Luna.app/Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let executable = app.appendingPathComponent("Luna")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info: NSDictionary = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version,
                                  "CFBundleExecutable": "Luna", "CFBundlePackageType": "APPL"]
        try info.write(to: content.appendingPathComponent("Luna.app/Contents/Info.plist"))
        let bundle = content.appendingPathComponent("Luna.app").path
        #expect(try Self.run("/usr/bin/codesign", ["--sign", "-", "--timestamp=none", bundle]) == 0)
        image = folder.appendingPathComponent("Luna.dmg")
        #expect(try Self.run("/usr/bin/hdiutil", ["create", "-quiet", "-fs", "HFS+", "-srcfolder", content.path,
                                             "-format", "UDZO", image.path]) == 0)
    }

    var publicKey: String { key.publicKey.rawRepresentation.base64EncodedString() }

    func signature(tag: String) throws -> Data {
        let message = LunaUpdater.message(tag: tag, digest: try LunaUpdater.sha256(of: image))
        return Data(try key.signature(for: message).base64EncodedString().utf8)
    }

    static func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        try ProcessRunner.run(URL(fileURLWithPath: tool), arguments: arguments,
                              environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"], timeout: .seconds(120)).status
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@Test func updateSignatureMustMatchTheKeyTheTagAndTheImage() throws {
    let fixture = try UpdateFixture()
    defer { fixture.remove() }
    let signature = try fixture.signature(tag: "v9.9.9")
    try LunaUpdater.verify(image: fixture.image, signature: signature, tag: "v9.9.9", key: fixture.publicKey)
    // The same image offered under another tag.
    #expect(throws: LunaUpdateError.signature) {
        try LunaUpdater.verify(image: fixture.image, signature: signature, tag: "v10.0.0", key: fixture.publicKey)
    }
    // Another key.
    let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
    #expect(throws: LunaUpdateError.signature) {
        try LunaUpdater.verify(image: fixture.image, signature: signature, tag: "v9.9.9", key: other)
    }
    // One changed byte.
    let handle = try FileHandle(forUpdating: fixture.image)
    try handle.seek(toOffset: 100)
    let byte = try #require(try handle.read(upToCount: 1)).first!
    try handle.seek(toOffset: 100)
    try handle.write(contentsOf: Data([byte ^ 0xFF]))
    try handle.close()
    #expect(throws: LunaUpdateError.signature) {
        try LunaUpdater.verify(image: fixture.image, signature: signature, tag: "v9.9.9", key: fixture.publicKey)
    }
    // The shipped key decodes.
    #expect(Data(base64Encoded: LunaUpdater.publicKey)?.count == 32)
}

@Test func updateExtractsOnlyTheExpectedVersionAndReplacesTheRunningCopy() throws {
    let fixture = try UpdateFixture()
    defer { fixture.remove() }
    let applications = fixture.folder.appendingPathComponent("Applications", isDirectory: true)
    let running = applications.appendingPathComponent("Luna.app", isDirectory: true)
    try FileManager.default.createDirectory(at: running.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try (["CFBundleShortVersionString": "1.0.0"] as NSDictionary)
        .write(to: running.appendingPathComponent("Contents/Info.plist"))
    let work = fixture.folder.appendingPathComponent("work", isDirectory: true)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)

    #expect(throws: LunaUpdateError.wrongApp) {
        try LunaUpdater.extract(image: fixture.image, version: "9.9.8", bundleIdentifier: "app.luna.updater-test",
                                beside: running, work: work)
    }
    try FileManager.default.removeItem(at: work)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
    #expect(throws: LunaUpdateError.wrongApp) {
        try LunaUpdater.extract(image: fixture.image, version: "9.9.9", bundleIdentifier: "app.other",
                                beside: running, work: work)
    }
    try FileManager.default.removeItem(at: work)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
    let staged = try LunaUpdater.extract(image: fixture.image, version: "9.9.9", bundleIdentifier: "app.luna.updater-test",
                                         beside: running, work: work)
    #expect(staged.deletingLastPathComponent() == applications)

    let backups = fixture.folder.appendingPathComponent("Previous Versions", isDirectory: true)
    try LunaUpdater.replace(running, with: staged, backups: backups)
    let installed = NSDictionary(contentsOf: running.appendingPathComponent("Contents/Info.plist"))
    #expect(installed?["CFBundleShortVersionString"] as? String == "9.9.9")
    let kept = try FileManager.default.contentsOfDirectory(atPath: backups.path)
    #expect(kept.count == 1 && kept[0].hasPrefix("Luna-1.0.0-"))
    #expect(!FileManager.default.fileExists(atPath: staged.path))
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: applications.path)
    #expect(leftovers == ["Luna.app"])
}

@Test func updateAssetsComeFromTheRepositoryAndTag() throws {
    let repository = try #require(ReleaseRepository("HEARTU2/Luna"))
    let urls = try #require(LunaUpdater.assets(repository: repository, tag: "v1.1.0"))
    #expect(urls.image.absoluteString == "https://github.com/HEARTU2/Luna/releases/download/v1.1.0/Luna-1.1.0.dmg")
    #expect(urls.signature.absoluteString == "https://github.com/HEARTU2/Luna/releases/download/v1.1.0/Luna-1.1.0.dmg.sig")
    #expect(LunaUpdater.assets(repository: repository, tag: "../evil") == nil)
}

/// Downloads the real release from GitHub and installs it over a copy of Luna at LUNA_LIVE_UPDATE_APP.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LUNA_LIVE_UPDATE_APP"] != nil))
func liveUpdateInstallsTheSignedRelease() async throws {
    let environment = ProcessInfo.processInfo.environment
    let app = URL(fileURLWithPath: try #require(environment["LUNA_LIVE_UPDATE_APP"]))
    let tag = environment["LUNA_LIVE_UPDATE_TAG"] ?? "v1.1.0"
    let backups = app.deletingLastPathComponent().appendingPathComponent("Previous Versions", isDirectory: true)
    let repository = try #require(ReleaseRepository("HEARTU2/Luna"))
    _ = try await LunaUpdater.install(tag: tag, repository: repository, replacing: app, backups: backups,
                                      bundleIdentifier: "app.luna.local") { _ in }
    let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    #expect(info?["CFBundleShortVersionString"] as? String == String(tag.dropFirst()))
}
