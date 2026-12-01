import Darwin
import Foundation
import Testing
@testable import LunaCore

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Luna runs helpers that live in folders the signed-in person, and so any of their processes, can
/// write. None of them may run with administrator rights. This reads source, so it never prompts.
@Test func noSourcePathRequestsAdministratorPrivileges() throws {
    let sources = repository.appendingPathComponent("Sources", isDirectory: true)
    let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    #expect(files.count > 10)
    let forbidden = ["with administrator privileges", "osascript", "AuthorizationExecuteWithPrivileges",
                     "SMJobBless", "SMAppService.daemon", "/usr/bin/sudo", "export-enrollment"]
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        for phrase in forbidden {
            #expect(!text.contains(phrase), "\(file.lastPathComponent) contains \(phrase)")
        }
    }
}

/// Gatekeeper decides what a quarantined app may do. Luna must not remove that attribution.
@Test func installationKeepsQuarantineAttribution() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("Source.app", isDirectory: true)
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
    let inner = source.appendingPathComponent("payload")
    try Data("payload".utf8).write(to: inner)
    let value = Array("0081;00000000;LunaTest;".utf8)
    for url in [source, inner] {
        try #require(setxattr(url.path, "com.apple.quarantine", value, value.count, 0, XATTR_NOFOLLOW) == 0)
    }

    let destination = folder.appendingPathComponent("Applications", isDirectory: true)
    let final = try ApplicationInstall.install(source, named: "Quarantined", in: destination) { _ in }

    for url in [final, final.appendingPathComponent("payload")] {
        #expect(getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) > 0,
                "quarantine removed from \(url.lastPathComponent)")
    }
}
