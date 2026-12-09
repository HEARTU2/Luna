import CryptoKit
import Darwin
import Foundation
import Testing
@testable import LunaCore

/// The administrator script runs here as the signed-in person with a stand-in helper, so nothing
/// prompts and nothing reads this Mac's real enrollment.
private struct Fixture {
    let folder: URL
    let helper: URL
    let marker: URL
    let digest: String

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        helper = folder.appendingPathComponent("unfairplay")
        marker = folder.appendingPathComponent("helper-ran")
        let text = """
        #!/bin/sh
        /usr/bin/touch '\(marker.path)'
        out=""
        while [ $# -gt 0 ]; do [ "$1" = --output ] && out=$2; shift; done
        [ -n "$out" ] || exit 3
        [ ! -e "$out" ] || exit 4
        printf 'UFENRS1\\000' > "$out"
        /bin/dd if=/dev/zero bs=64 count=1 2>/dev/null >> "$out"
        """
        try Data(text.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        digest = SHA256.hash(data: try Data(contentsOf: helper)).map { String(format: "%02x", $0) }.joined()
    }

    func run(digest: String) throws -> (status: Int32, output: Data) {
        let script = EnrollmentExport.script(helper: helper, digest: digest, uid: getuid(), gid: getgid(),
                                             workRoot: folder.path)
        let result = try ProcessRunner.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
                                           environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(20))
        return (result.status, result.output)
    }

    var leftovers: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix("luna-enrollment.") }
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@Test func enrollmentScriptRunsOnlyTheVerifiedCopyAndReturnsTheSnapshot() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let result = try fixture.run(digest: fixture.digest)
    #expect(result.status == 0)
    #expect(FileManager.default.fileExists(atPath: fixture.marker.path))
    let snapshot = try EnrollmentExport.decode(result.output)
    #expect(Array(snapshot.prefix(8)) == Array("UFENRS1\u{0}".utf8))
    #expect(snapshot.count == 72)
    #expect(fixture.leftovers.isEmpty, "the private work folder must be removed")
}

@Test func enrollmentScriptRefusesAHelperThatDoesNotMatchThePin() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let result = try fixture.run(digest: String(repeating: "0", count: 64))
    #expect(result.status == EnrollmentExport.unverifiedStatus)
    #expect(!FileManager.default.fileExists(atPath: fixture.marker.path), "a mismatched helper must never run")
    #expect(fixture.leftovers.isEmpty)
}

@Test func enrollmentScriptQuotesPathsItIsGiven() throws {
    let script = EnrollmentExport.script(helper: URL(fileURLWithPath: "/tmp/it's $(here)/unfairplay"),
                                         digest: "abc", uid: 501, gid: 20)
    #expect(script.contains("/bin/cp '/tmp/it'\\''s $(here)/unfairplay' \"$work/unfairplay\""))
    // Root runs only the copy inside its own folder, after the digest check.
    let check = try #require(script.range(of: "[ \"$actual\" = 'abc' ] || exit 86"))
    let run = try #require(script.range(of: "\"$work/unfairplay\" export-enrollment"))
    #expect(check.upperBound < run.lowerBound)
    #expect(script.contains("mktemp -d '/private/var/tmp/luna-enrollment.XXXXXXXX'"))
}

@Test func enrollmentOutputMustCarryTheSnapshotMagic() {
    let good = "LUNA-ENROLLMENT-BEGIN\r" + Data("UFENRS1\u{0}".utf8 + [UInt8](repeating: 1, count: 40)).base64EncodedString()
        + "\rLUNA-ENROLLMENT-END\r"
    #expect((try? EnrollmentExport.decode(Data(good.utf8)))?.count == 48)
    let wrong = "LUNA-ENROLLMENT-BEGIN\n" + Data(repeating: 7, count: 48).base64EncodedString() + "\nLUNA-ENROLLMENT-END\n"
    #expect(throws: EnrollmentExportError.unexpectedOutput) { try EnrollmentExport.decode(Data(wrong.utf8)) }
    #expect(throws: EnrollmentExportError.unexpectedOutput) { try EnrollmentExport.decode(Data("nothing".utf8)) }
}

@Test func enrollmentPromptFailuresAreNamed() {
    #expect(EnrollmentExport.failure("execution error: User canceled. (-128)") == .cancelled)
    #expect(EnrollmentExport.failure("execution error: The command exited with a non-zero status. (86)") == .unverifiedHelper)
    #expect(EnrollmentExport.failure("execution error: (87)") == .failed)
}

@Test func savedEnrollmentIsPrivateAndNeverReplacesAUsableOne() throws {
    let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: support) }
    let paths = PreparationPaths(support: support)
    let snapshot = Data("UFENRS1\u{0}".utf8 + [UInt8](repeating: 2, count: 40))

    try EnrollmentExport.save(snapshot, paths: paths)
    #expect(Enrollment.state(paths).status == .ready)
    let mode = try #require(try FileManager.default.attributesOfItem(atPath: paths.snapshot.path)[.posixPermissions] as? Int)
    #expect(mode == 0o600)
    #expect(throws: EnrollmentExportError.exists) { try EnrollmentExport.save(snapshot, paths: paths) }

    // An unreadable snapshot is set aside, not deleted.
    try FileManager.default.removeItem(at: paths.snapshot)
    try Data("broken".utf8).write(to: paths.snapshot)
    #expect(Enrollment.state(paths).status == .unusable)
    try EnrollmentExport.save(snapshot, paths: paths)
    #expect(Enrollment.state(paths).status == .ready)
    #expect(FileManager.default.fileExists(atPath: paths.root.appendingPathComponent("enrollment.snapshot.unusable").path))
    let names = try FileManager.default.contentsOfDirectory(atPath: paths.root.path)
    #expect(!names.contains { $0.hasPrefix(".enrollment-") })
}

/// The same AppleScript Luna sends, run without administrator rights so nothing prompts: proves the
/// quoting survives osascript and that `do shell script` line endings still decode.
@Test func enrollmentScriptSurvivesAppleScriptQuoting() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let script = EnrollmentExport.script(helper: fixture.helper, digest: fixture.digest, uid: getuid(), gid: getgid(),
                                         workRoot: fixture.folder.path)
    let apple = EnrollmentExport.appleScript(script, prompt: "Test \"prompt\"", administrator: false)
    let result = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/osascript"), arguments: ["-e", apple],
                                       environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(30))
    #expect(result.status == 0, "\(String(decoding: result.errors, as: UTF8.self))")
    #expect(try EnrollmentExport.decode(result.output).count == 72)
    #expect(fixture.leftovers.isEmpty)
}

/// Real administrator export into a throwaway folder. Opt in with LUNA_LIVE_ENROLLMENT=1; the person
/// types the administrator password. The snapshot is checked, then deleted.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LUNA_LIVE_ENROLLMENT"] == "1"))
func liveEnrollmentExportCreatesAPrivateSnapshot() throws {
    let helper = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Luna/Preparation/Helpers/unfairplay")
    let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: support) }
    let paths = PreparationPaths(support: support)
    try EnrollmentExport.create(helper: helper, paths: paths,
                                prompt: "Luna test: read this Mac’s App Store enrollment into a temporary folder.")
    #expect(Enrollment.state(paths).status == .ready)
    let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: "/private/var/tmp")) ?? []
    #expect(!leftovers.contains { $0.hasPrefix("luna-enrollment.") })
}
