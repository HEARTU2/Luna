import Darwin
import Foundation

public enum EnrollmentExportError: LocalizedError, Equatable {
    case cancelled, unverifiedHelper, exists, timeout, unexpectedOutput, failed

    public var errorDescription: String? {
        switch self {
        case .cancelled: "Creating the enrollment was cancelled. Nothing changed."
        case .unverifiedHelper: "The UnfairPlay copy didn’t match the pinned release, so Luna didn’t run it as administrator. Download it again in Settings › Installation."
        case .exists: "This Mac already has a saved enrollment."
        case .timeout: "Creating the enrollment took too long. Nothing was saved. Try again."
        case .unexpectedOutput: "UnfairPlay finished, but its enrollment didn’t pass Luna’s checks. Nothing was saved."
        case .failed: "UnfairPlay couldn’t read this Mac’s App Store enrollment. Nothing was saved. Sign in to the Mac App Store, open an app from it once, then try again."
        }
    }
}

/// Creates this Mac's enrollment snapshot. Reading the FairPlay state needs root, so this is Luna's
/// one administrator operation. It is built so that root never runs or writes anything in a folder the
/// signed-in person can change (security review F1):
///
/// - The script's text lives in Luna's executable and reaches the administrator prompt directly.
/// - Root copies UnfairPlay into a new folder only root can open, checks the pinned SHA-256 of that
///   copy and runs only that copy. A swapped file is refused before it runs.
/// - UnfairPlay writes only inside that folder. Root prints the snapshot as Base64 and removes the
///   folder; Luna, as the signed-in person, writes the file.
/// - Only a button the person clicks starts it, never an installation.
public enum EnrollmentExport {
    static let begin = "LUNA-ENROLLMENT-BEGIN"
    static let end = "LUNA-ENROLLMENT-END"
    static let unverifiedStatus: Int32 = 86
    static let exportStatus: Int32 = 87
    static let magic = Array("UFENRS1\u{0}".utf8)

    /// The shell script root runs. `workRoot` must be a sticky system folder; tests pass their own.
    static func script(helper: URL, digest: String, uid: uid_t, gid: gid_t,
                       workRoot: String = "/private/var/tmp") -> String {
        """
        set -eu
        umask 077
        PATH=/usr/bin:/bin:/usr/sbin:/sbin
        work=$(/usr/bin/mktemp -d \(shellQuote(workRoot + "/luna-enrollment.XXXXXXXX")))
        trap '/bin/rm -rf "$work"' EXIT HUP INT TERM
        /bin/cp \(shellQuote(helper.path)) "$work/unfairplay"
        /bin/chmod 0500 "$work/unfairplay"
        actual=$(/usr/bin/shasum -a 256 "$work/unfairplay" | /usr/bin/awk '{print $1}')
        [ "$actual" = \(shellQuote(digest)) ] || exit \(unverifiedStatus)
        /bin/mkdir -m 0700 "$work/out"
        /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$work" TMPDIR="$work" \
        SUDO_UID=\(uid) SUDO_GID=\(gid) \
        "$work/unfairplay" export-enrollment --output "$work/out/enrollment.snapshot" \
        >/dev/null 2>"$work/errors" || exit \(exportStatus)
        printf '%s\\n' \(begin)
        /usr/bin/base64 -i "$work/out/enrollment.snapshot"
        printf '%s\\n' \(end)
        """
    }

    /// Asks for administrator access once, then saves the snapshot. Blocks until the person answers
    /// the prompt or `timeout` passes.
    public static func create(helper: URL, paths: PreparationPaths, prompt: String,
                              timeout: Duration = .seconds(300)) throws {
        guard Enrollment.state(paths).status != .ready else { throw EnrollmentExportError.exists }
        // Refuse a copy that is already wrong without asking for a password. Root checks again.
        guard (try? Helpers.verify(helper, as: .unfairplay)) != nil else {
            throw EnrollmentExportError.unverifiedHelper
        }
        let text = script(helper: helper, digest: HelperTool.unfairplay.binaryDigest, uid: getuid(), gid: getgid())
        let apple = appleScript(text, prompt: prompt)
        let result: ProcessRunner.Result
        do {
            result = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/osascript"), arguments: ["-e", apple],
                                           environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"],
                                           timeout: timeout, outputLimit: 64 * 1024)
        } catch UnfairPlayError.timeout {
            throw EnrollmentExportError.timeout
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw EnrollmentExportError.failed
        }
        guard result.status == 0 else { throw failure(String(decoding: result.errors, as: UTF8.self)) }
        var snapshot = try decode(result.output)
        defer { snapshot.resetBytes(in: 0..<snapshot.count) }
        try save(snapshot, paths: paths)
    }

    /// osascript reports the script's exit status as "(86)" and a cancelled prompt as "(-128)".
    static func failure(_ errors: String) -> EnrollmentExportError {
        if errors.contains("(-128)") { return .cancelled }
        if errors.contains("(\(unverifiedStatus))") { return .unverifiedHelper }
        return .failed
    }

    /// Reads the Base64 snapshot between the markers. `do shell script` may turn line feeds into
    /// carriage returns, so any whitespace separates lines.
    static func decode(_ output: Data) throws -> Data {
        let text = String(decoding: output, as: UTF8.self)
        guard let start = text.range(of: begin), let stop = text.range(of: end, range: start.upperBound..<text.endIndex)
        else { throw EnrollmentExportError.unexpectedOutput }
        let body = text[start.upperBound..<stop.lowerBound].filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: String(body)), data.count > 30, data.count <= 1024 * 1024,
              Array(data.prefix(magic.count)) == magic else { throw EnrollmentExportError.unexpectedOutput }
        return data
    }

    /// Writes a new 0600 file beside the snapshot and moves it into place only if no snapshot exists.
    /// An unusable snapshot is kept beside it as `enrollment.snapshot.unusable`.
    static func save(_ snapshot: Data, paths: PreparationPaths) throws {
        try paths.make()
        let state = Enrollment.state(paths).status
        guard state != .ready else { throw EnrollmentExportError.exists }
        let staging = paths.root.appendingPathComponent(".enrollment-\(UUID().uuidString)")
        let descriptor = open(staging.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw EnrollmentExportError.failed }
        var placed = false
        defer { if !placed { unlink(staging.path) } }
        let written = snapshot.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        let synced = fsync(descriptor) == 0
        close(descriptor)
        guard written == snapshot.count, synced, Enrollment.snapshotIsUsable(at: staging) else {
            throw EnrollmentExportError.unexpectedOutput
        }
        if state == .unusable {
            let aside = paths.root.appendingPathComponent("enrollment.snapshot.unusable")
            unlink(aside.path)
            guard rename(paths.snapshot.path, aside.path) == 0 else { throw EnrollmentExportError.failed }
        }
        guard renamex_np(staging.path, paths.snapshot.path, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? EnrollmentExportError.exists : EnrollmentExportError.failed
        }
        placed = true
    }

    /// Tests pass `administrator: false` to run the same command without a prompt.
    static func appleScript(_ script: String, prompt: String, administrator: Bool = true) -> String {
        let privileges = administrator
            ? " with administrator privileges with prompt \"\(appleScriptQuote(prompt))\"" : ""
        return "do shell script \"\(appleScriptQuote(script))\"" + privileges
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptQuote(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}
