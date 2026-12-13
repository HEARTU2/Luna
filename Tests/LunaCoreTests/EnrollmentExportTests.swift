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

    init(failing message: String? = nil) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        helper = folder.appendingPathComponent("unfairplay")
        marker = folder.appendingPathComponent("helper-ran")
        let failure = message.map { "printf 'error: %s\\n' '\($0)' >&2; exit 1" } ?? ""
        let text = """
        #!/bin/sh
        /usr/bin/touch '\(marker.path)'
        \(failure)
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
    #expect(EnrollmentExport.failure("execution error: The command exited with a non-zero status. (87)")
        == .helperFailed(details: ""))
}

@Test func enrollmentFailuresNameUnfairPlaysOwnCause() {
    let missing = EnrollmentExport.failure("0:120: execution error: no enrollment SIDB found (87)")
    #expect(missing == .notEnrolled(details: "no enrollment SIDB found"))
    #expect(missing.suggestsAppStore)
    #expect(missing.steps.contains { $0.contains("iPhone & iPad Apps") })
    #expect(EnrollmentExport.failure("execution error: unsupported exported SIDB version (87)")
        == .unsupportedState(details: "unsupported exported SIDB version"))
    #expect(EnrollmentExport.failure("execution error: enrollment export requires a six-byte hardware identity (87)")
        == .noHardwareIdentity(details: "enrollment export requires a six-byte hardware identity"))
    // do shell script turns line feeds into carriage returns; the last lines are kept.
    let multi = EnrollmentExport.failure("execution error: warning one\rsomething else broke (87)")
    #expect(multi == .helperFailed(details: "warning one\nsomething else broke"))
    // A failure before UnfairPlay ran is macOS's, not UnfairPlay's.
    #expect(EnrollmentExport.failure("execution error: cp: permission denied (1)")
        == .couldNotRun(details: "cp: permission denied"))
    #expect(EnrollmentExport.failure("execution error: \(NSHomeDirectory())/x is missing (87)")
        == .helperFailed(details: "~/x is missing"))
}

@Test func enrollmentScriptPassesTheHelpersErrorBack() throws {
    let fixture = try Fixture(failing: "no enrollment SIDB found")
    defer { fixture.remove() }
    let script = EnrollmentExport.script(helper: fixture.helper, digest: fixture.digest, uid: getuid(), gid: getgid(),
                                         workRoot: fixture.folder.path)
    let apple = EnrollmentExport.appleScript(script, prompt: "Test", administrator: false)
    let result = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/osascript"), arguments: ["-e", apple],
                                       environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(30))
    #expect(result.status != 0)
    #expect(EnrollmentExport.failure(String(decoding: result.errors, as: UTF8.self))
        == .notEnrolled(details: "no enrollment SIDB found"))
    #expect(fixture.leftovers.isEmpty)
}

@Test func enrollmentLogNamesTheFailureAndNothingPrivate() throws {
    let log = EnrollmentLog(date: Date(timeIntervalSince1970: 0), lunaVersion: "1.1.2 (14)", macOSVersion: "27.2 (27C10)",
                            macModel: "Mac14,2", unfairPlayVersion: "0.4.0", accountState: "signed in",
                            error: .notEnrolled(details: "no enrollment SIDB found in \(NSHomeDirectory())"))
    let text = log.text
    #expect(text.contains("Result: This Mac isn’t enrolled with the App Store yet"))
    #expect(text.contains("    no enrollment SIDB found in ~"))
    #expect(text.contains("1. Open the App Store"))
    #expect(text.contains("macOS: 27.2 (27C10)"))
    #expect(!text.contains(NSHomeDirectory()))
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = try log.save(in: folder)
    let mode = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
    #expect(mode == 0o600)
    #expect(!EnrollmentLog.systemVersion.isEmpty && !EnrollmentLog.model.isEmpty)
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
