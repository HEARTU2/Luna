import Darwin
import Foundation

public enum EnrollmentExportError: LocalizedError, Equatable {
    case cancelled, unverifiedHelper, exists, timeout, unexpectedOutput
    /// macOS has no App Store enrollment record (`SC Info.sidb`) yet.
    case notEnrolled(details: String)
    /// The record exists but is in a layout this UnfairPlay doesn't read.
    case unsupportedState(details: String)
    /// UnfairPlay couldn't read the Mac's built-in hardware identity.
    case noHardwareIdentity(details: String)
    /// Any other UnfairPlay failure, with its own message.
    case helperFailed(details: String)
    /// macOS couldn't run the administrator step at all.
    case couldNotRun(details: String)
    /// The snapshot was read but couldn't be written to Luna's private folder.
    case couldNotSave(details: String)

    /// A short headline for the failure.
    public var title: String {
        switch self {
        case .cancelled: "Creating the enrollment was cancelled"
        case .unverifiedHelper: "UnfairPlay didn’t match its pinned release"
        case .exists: "This Mac already has an enrollment"
        case .timeout: "Creating the enrollment took too long"
        case .unexpectedOutput: "The enrollment didn’t pass Luna’s checks"
        case .notEnrolled: "This Mac isn’t enrolled with the App Store yet"
        case .unsupportedState: "This Mac’s enrollment uses a format UnfairPlay can’t read"
        case .noHardwareIdentity: "UnfairPlay couldn’t read this Mac’s hardware identity"
        case .helperFailed: "UnfairPlay stopped with an error"
        case .couldNotRun: "macOS couldn’t run the administrator step"
        case .couldNotSave: "Luna couldn’t save the enrollment"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .cancelled: "Creating the enrollment was cancelled. Nothing changed."
        case .unverifiedHelper: "The UnfairPlay copy didn’t match the pinned release, so Luna didn’t run it as administrator. Nothing was saved."
        case .exists: "This Mac already has a saved enrollment."
        case .timeout: "The administrator step didn’t finish within five minutes. Nothing was saved."
        case .unexpectedOutput: "UnfairPlay finished, but its enrollment didn’t pass Luna’s checks. Nothing was saved."
        case .notEnrolled: "macOS writes its App Store enrollment record only after an iPhone or iPad app from the Mac App Store has been installed and opened on this Mac. Regular Mac apps don’t create it. UnfairPlay found no record, so nothing was saved."
        case .unsupportedState: "UnfairPlay found this Mac’s enrollment record, but it’s in a layout the pinned UnfairPlay doesn’t read. This usually follows a macOS update. Nothing was saved or changed."
        case .noHardwareIdentity: "UnfairPlay reads the built-in network adapter’s hardware identity as part of the enrollment and couldn’t find it. Nothing was saved."
        case .helperFailed: "UnfairPlay couldn’t read this Mac’s App Store enrollment. Nothing was saved."
        case .couldNotRun: "Luna asked macOS to run UnfairPlay as administrator, but the request didn’t start. Nothing was saved."
        case .couldNotSave: "UnfairPlay read the enrollment, but Luna couldn’t write it into its private folder. Nothing was replaced."
        }
    }

    /// What to try, in order.
    public var steps: [String] {
        let sendLog = "If it still fails, click Export Log… and send the file to whoever helps you with Luna. It holds no password, Apple Account or enrollment data."
        switch self {
        case .cancelled, .exists:
            return []
        case .notEnrolled:
            return [
                "Open the App Store and check you’re signed in: your name appears at the bottom of its sidebar. Use the same Apple Account you use in Luna.",
                "Get a small free iPhone app. Click Get \(SetupReadiness.suggestedApp.name) (\(SetupReadiness.suggestedApp.size)), or search for any free app and choose “iPhone & iPad Apps” above the results. A regular Mac app won’t work.",
                "Click Get, wait for it to finish, then open the app from Applications and let it reach its first screen.",
                "Quit that app, then click Create Enrollment… again.",
                "Still failing? Restart the Mac, open the iPhone or iPad app once more, then try again. " + sendLog,
            ]
        case .unsupportedState:
            return [
                "Check for a newer Luna in Settings › Software Update. A newer UnfairPlay may read this format.",
                sendLog,
            ]
        case .noHardwareIdentity:
            return [
                "Restart the Mac and try again.",
                "If you use a network adapter tool or a VPN that changes the hardware address, turn it off and try again.",
                sendLog,
            ]
        case .unverifiedHelper:
            return [
                "In Settings › Installation, click Choose… next to UnfairPlay and pick a fresh copy, or remove ~/Library/Application Support/Luna/Preparation/Helpers/unfairplay and reopen Luna to download it again.",
                sendLog,
            ]
        case .timeout:
            return [
                "Enter the administrator password soon after macOS asks for it.",
                "Restart the Mac, then try again.",
                sendLog,
            ]
        case .couldNotRun:
            return [
                "Make sure you’re signed in to macOS as an administrator, or have an administrator’s name and password ready.",
                "Restart the Mac, then try again.",
                sendLog,
            ]
        case .couldNotSave:
            return [
                "Check the startup disk has free space, then try again.",
                sendLog,
            ]
        case .unexpectedOutput, .helperFailed:
            return [
                "Restart the Mac, then try again.",
                "Make sure the App Store is signed in and an iPhone or iPad app from it has been opened once on this Mac.",
                sendLog,
            ]
        }
    }

    /// The helper's or macOS's own words, if any.
    public var details: String? {
        switch self {
        case .notEnrolled(let text), .unsupportedState(let text), .noHardwareIdentity(let text),
             .helperFailed(let text), .couldNotRun(let text), .couldNotSave(let text):
            text.isEmpty ? nil : text
        default: nil
        }
    }

    /// Whether opening the App Store is the next step.
    public var suggestsAppStore: Bool {
        if case .notEnrolled = self { return true }
        return false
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
        >/dev/null 2>"$work/errors" || { /usr/bin/tail -c 2000 "$work/errors" >&2; exit \(exportStatus); }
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
            throw EnrollmentExportError.couldNotRun(details: redact(error.localizedDescription))
        }
        guard result.status == 0 else { throw failure(String(decoding: result.errors, as: UTF8.self)) }
        var snapshot = try decode(result.output)
        defer { snapshot.resetBytes(in: 0..<snapshot.count) }
        try save(snapshot, paths: paths)
    }

    /// osascript reports the script's exit status as "(86)" and a cancelled prompt as "(-128)". The
    /// script passes UnfairPlay's last error lines through, so the message names the real cause.
    static func failure(_ errors: String) -> EnrollmentExportError {
        if errors.contains("(-128)") { return .cancelled }
        if errors.contains("(\(unverifiedStatus))") { return .unverifiedHelper }
        let message = helperMessage(errors)
        let lower = message.lowercased()
        if lower.contains("no enrollment sidb") { return .notEnrolled(details: message) }
        // Every other SIDB message means the record is there but UnfairPlay can't use its layout.
        if lower.contains("sidb") { return .unsupportedState(details: message) }
        if lower.contains("hardware identity") || lower.contains("ioregistry") || lower.contains("iomacaddress") {
            return .noHardwareIdentity(details: message)
        }
        if errors.contains("(\(exportStatus))") { return .helperFailed(details: message) }
        return .couldNotRun(details: message)
    }

    /// The text between osascript's "execution error:" and its trailing "(status)", on one line per
    /// message, without the person's home folder.
    static func helperMessage(_ errors: String) -> String {
        var text = errors.replacingOccurrences(of: "\r", with: "\n")
        if let range = text.range(of: "execution error:") { text = String(text[range.upperBound...]) }
        if let range = text.range(of: #"\s*\(-?\d+\)\s*$"#, options: .regularExpression) {
            text.removeSubrange(range)
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == "The command exited with a non-zero status." {
            text = ""
        }
        let lines = text.split(whereSeparator: \.isNewline)
            .map { line -> String in
                // UnfairPlay prints "error: <cause>".
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.lowercased().hasPrefix("error: ") ? String(trimmed.dropFirst(7)) : trimmed
            }
            .filter { !$0.isEmpty }
        return redact(String(lines.suffix(6).joined(separator: "\n").prefix(2000)))
    }

    public static func redact(_ text: String) -> String {
        text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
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
        guard descriptor >= 0 else { throw EnrollmentExportError.couldNotSave(details: String(cString: strerror(errno))) }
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
            guard rename(paths.snapshot.path, aside.path) == 0 else {
            throw EnrollmentExportError.couldNotSave(details: String(cString: strerror(errno)))
        }
        }
        guard renamex_np(staging.path, paths.snapshot.path, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? EnrollmentExportError.exists
                : EnrollmentExportError.couldNotSave(details: String(cString: strerror(errno)))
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
