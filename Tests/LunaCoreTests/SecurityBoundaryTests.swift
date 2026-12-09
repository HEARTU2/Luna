import Darwin
import Foundation
import Testing
@testable import LunaCore

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Luna runs helpers that live in folders the signed-in person, and so any of their processes, can
/// write. Only `EnrollmentExport.swift` may ask for administrator rights, and it runs a root-owned,
/// digest-checked copy (see EnrollmentExportTests). This reads source, so it never prompts.
@Test func onlyEnrollmentExportRequestsAdministratorPrivileges() throws {
    let sources = repository.appendingPathComponent("Sources", isDirectory: true)
    let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    #expect(files.count > 10)
    let neverAllowed = ["AuthorizationExecuteWithPrivileges", "SMJobBless", "SMAppService.daemon", "/usr/bin/sudo"]
    let exportOnly = ["with administrator privileges", "osascript", "export-enrollment"]
    var exportFiles = 0
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        for phrase in neverAllowed {
            #expect(!text.contains(phrase), "\(file.lastPathComponent) contains \(phrase)")
        }
        if file.lastPathComponent == "EnrollmentExport.swift" {
            exportFiles += 1
            #expect(text.components(separatedBy: "with administrator privileges").count == 2,
                    "exactly one administrator request")
            continue
        }
        for phrase in exportOnly {
            #expect(!text.contains(phrase), "\(file.lastPathComponent) contains \(phrase)")
        }
    }
    #expect(exportFiles == 1)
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

/// Settings' buttons are disabled while `PreparationModel.busy`. Its inputs must be observed, or the
/// window keeps the buttons grey after a check ends (Luna 1.1.1 on a Mac without an enrollment).
@Test func preparationBusyStateIsObserved() throws {
    let file = repository.appendingPathComponent("Sources/LunaApp/PreparationModel.swift")
    let text = try String(contentsOf: file, encoding: .utf8)
    for declaration in ["var task: Task<Void, Never>?", "var ipatool: AppleAcquisition?", "var unfairplay: UnfairPlay?"] {
        let line = try #require(text.components(separatedBy: "\n").first { $0.contains(declaration) })
        #expect(!line.contains("@ObservationIgnored"), "\(declaration) must be observed")
    }
}
