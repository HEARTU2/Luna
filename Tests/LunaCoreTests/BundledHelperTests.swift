import CryptoKit
import Darwin
import Foundation
import Testing
@testable import LunaCore

private let toolBytes = Data("pretend executable".utf8)

private func standIn(_ bytes: Data = toolBytes) -> HelperTool {
    HelperTool(id: "standin", displayName: "Stand-in", version: "1.0.0", archiveMember: "bin/standin",
               archiveDigest: String(repeating: "0", count: 64),
               binaryDigest: SHA256.hash(data: bytes).hex)
}

private func withFolders(_ body: (_ bundled: URL, _ private: URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let bundled = root.appendingPathComponent("Helpers", isDirectory: true)
    let folder = root.appendingPathComponent("Private", isDirectory: true)
    try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try body(bundled, folder)
}

private func put(_ bytes: Data, at url: URL, mode: mode_t = 0o755) throws {
    try bytes.write(to: url)
    try #require(chmod(url.path, mode) == 0)
}

private func quarantine(_ url: URL) -> Bool {
    getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
}

@Test func aBundledToolBecomesAFreshPrivateCopy() throws {
    try withFolders { bundled, folder in
        let source = bundled.appendingPathComponent("standin")
        try put(toolBytes, at: source)
        // A tool copied out of a downloaded disk image can carry the download mark.
        let mark = Array("0081;00000000;Safari;".utf8)
        try #require(setxattr(source.path, "com.apple.quarantine", mark, mark.count, 0, 0) == 0)

        let installed = try Helpers.installBundled(standIn(), from: bundled, into: folder)
        #expect(installed.lastPathComponent == "standin")
        #expect(try Data(contentsOf: installed) == toolBytes)
        var entry = stat()
        try #require(lstat(installed.path, &entry) == 0)
        #expect(entry.st_mode & 0o777 == 0o700)
        // Luna wrote a new file from verified bytes. Nothing was copied across, so no download mark came with it.
        #expect(!quarantine(installed))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".luna-") }.isEmpty)
    }
}

@Test func aTamperedBundledToolIsRefused() throws {
    try withFolders { bundled, folder in
        try put(Data("something else".utf8), at: bundled.appendingPathComponent("standin"))
        #expect(throws: HelperError.unverified("Stand-in")) {
            try Helpers.installBundled(standIn(), from: bundled, into: folder)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("standin").path))
    }
}

@Test func aMissingBundledToolIsRefused() throws {
    try withFolders { bundled, folder in
        #expect(throws: HelperError.unverified("Stand-in")) {
            try Helpers.installBundled(standIn(), from: bundled, into: folder)
        }
    }
}

@Test func preparingUsesTheBundledToolWhenNothingElseIsFound() throws {
    try withFolders { bundled, folder in
        try put(toolBytes, at: bundled.appendingPathComponent("standin"))
        let found = try Helpers.prepare(standIn(), selected: nil, in: folder, bundled: bundled)
        #expect(found == folder.appendingPathComponent("standin").resolvingSymlinksInPath())
        #expect(try Data(contentsOf: found) == toolBytes)
    }
}

@Test func preparingReplacesAnOutdatedPrivateCopy() throws {
    try withFolders { bundled, folder in
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try put(Data("an older release".utf8), at: folder.appendingPathComponent("standin"), mode: 0o700)
        try put(toolBytes, at: bundled.appendingPathComponent("standin"))
        let found = try Helpers.prepare(standIn(), selected: nil, in: folder, bundled: bundled)
        #expect(try Data(contentsOf: found) == toolBytes)
    }
}

@Test func preparingLeavesAVerifiedCopyAlone() throws {
    try withFolders { _, folder in
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = folder.appendingPathComponent("standin")
        try put(toolBytes, at: existing, mode: 0o700)
        let before = try FileManager.default.attributesOfItem(atPath: existing.path)[.modificationDate] as? Date
        let found = try Helpers.prepare(standIn(), selected: nil, in: folder, bundled: nil)
        #expect(found == existing.resolvingSymlinksInPath())
        #expect(try FileManager.default.attributesOfItem(atPath: existing.path)[.modificationDate] as? Date == before)
    }
}

@Test func withoutABundledCopyAMissingToolStaysMissing() throws {
    try withFolders { _, folder in
        #expect(throws: HelperError.missing("Stand-in")) {
            try Helpers.prepare(standIn(), selected: nil, in: folder, bundled: nil)
        }
    }
}

@Test func aBadBundledCopyReportsTheOriginalProblem() throws {
    try withFolders { bundled, folder in
        try put(Data("tampered".utf8), at: bundled.appendingPathComponent("standin"))
        #expect(throws: HelperError.missing("Stand-in")) {
            try Helpers.prepare(standIn(), selected: nil, in: folder, bundled: bundled)
        }
    }
}

@Test func theBundledFolderExistsOnlyInsideABundleThatHasIt() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let app = root.appendingPathComponent("Sample.app", isDirectory: true)
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources", isDirectory: true),
                                            withIntermediateDirectories: true)
    try Data(#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>example.sample</string></dict></plist>"#.utf8)
        .write(to: contents.appendingPathComponent("Info.plist"))
    let bundle = try #require(Bundle(url: app))
    #expect(Helpers.bundledDirectory(in: bundle) == nil)
    try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources/Helpers"),
                                            withIntermediateDirectories: true)
    #expect(Helpers.bundledDirectory(in: bundle)?.lastPathComponent == "Helpers")
}

@Test func everyPinnedToolCanBeFetchedAndBundled() throws {
    #expect(Helpers.all.map(\.id) == ["ipatool", "unfairplay"])
    let hex = try Regex("^[0-9a-f]{64}$")
    for tool in Helpers.all {
        #expect(tool.archiveURL.scheme == "https" && tool.archiveURL.host == "github.com")
        #expect(tool.licenseURL.scheme == "https" && tool.licenseURL.host == "raw.githubusercontent.com")
        #expect(tool.licenseURL.path.hasSuffix("/v\(tool.version)/LICENSE"))
        for digest in [tool.archiveDigest, tool.binaryDigest, tool.licenseDigest] {
            #expect(digest.wholeMatch(of: hex) != nil, "\(tool.id) has a malformed digest")
        }
    }
}

/// Opt in with `LUNA_BUNDLED_HELPERS=<path to Luna.app/Contents/Resources/Helpers>`. Sets up the real
/// shipped tools in a temporary folder and runs each one.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LUNA_BUNDLED_HELPERS"] != nil))
func theShippedToolsSetThemselvesUpAndRun() throws {
    let source = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LUNA_BUNDLED_HELPERS"]),
                     isDirectory: true)
    try Helpers.verifyBundle(in: source)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for tool in Helpers.all {
        let installed = try Helpers.installBundled(tool, from: source, into: folder)
        #expect(!quarantine(installed))
        let process = Process()
        process.executableURL = installed
        process.arguments = ["--version"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitForExit(limit: .seconds(120))
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(process.terminationStatus == 0, "\(tool.id) exited \(process.terminationStatus)")
        #expect(text.contains(tool.version), "\(tool.id) printed \(text)")
    }
}
