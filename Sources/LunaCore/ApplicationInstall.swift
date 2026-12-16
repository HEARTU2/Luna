import AppKit
import Darwin
import Foundation

public enum ApplicationInstallError: LocalizedError, Equatable {
    case noDestination, copyFailed, invalidApp, receiptUnavailable, targetRunning, restoreFailed

    public var errorDescription: String? {
        switch self {
        case .noDestination: "Luna couldn’t find a writable Applications folder."
        case .copyFailed: "Luna couldn’t copy the app into Applications. Check free space and permissions."
        case .invalidApp: "The prepared app doesn’t match the package Luna checked."
        case .restoreFailed: "Luna couldn’t put the previous copy back. It is kept beside the destination; open Operation Manager for its location."
        case .targetRunning: "The app is still running. Save your work, quit it, then try again."
        case .receiptUnavailable: "Luna couldn’t read the operation record. The installation is unconfirmed; inspect the destination and any retained backup."
        }
    }
}

/// What Luna may do to a running app. There is deliberately no way to force one closed.
protocol QuittableApp: AnyObject {
    var hasExited: Bool { get }
    func terminate() -> Bool
}

extension NSRunningApplication: QuittableApp {
    var hasExited: Bool { isTerminated || (kill(processIdentifier, 0) == -1 && errno == ESRCH) }
}

/// Moves a finished app into a writable Applications folder. The replacement is staged beside the
/// destination, verified there, and swapped in; a failure restores the previous copy.
public enum ApplicationInstall {
    /// `/Applications` when this account may write there, otherwise the user's own folder.
    public static func destination() throws -> URL {
        let manager = FileManager.default
        for candidate in ["/Applications", homeApplications.path] {
            let url = URL(fileURLWithPath: candidate, isDirectory: true)
            if access(url.path, W_OK) == 0 { return url }
        }
        let home = homeApplications
        do {
            try manager.createDirectory(at: home, withIntermediateDirectories: true)
        } catch {
            throw ApplicationInstallError.noDestination
        }
        guard access(home.path, W_OK) == 0 else { throw ApplicationInstallError.noDestination }
        return home
    }

    public static var homeApplications: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    }

    /// A bundle file name that doesn't collide with another app already in the folder.
    public static func filename(for name: String, in folder: URL) -> String {
        let base = sanitize(name)
        var candidate = base + ".app"
        var index = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = "\(base) \(index).app"
            index += 1
        }
        return candidate
    }

    public static func sanitize(_ name: String) -> String {
        let filtered = name.unicodeScalars.filter { scalar in
            scalar != "/" && scalar != ":" && !CharacterSet.controlCharacters.contains(scalar)
        }
        var text = String(String.UnicodeScalarView(filtered)).trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix(".") { text.removeFirst() }
        // Whole characters only: cutting inside one would leave a replacement mark in the file name.
        while text.utf8.count > 120 { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "App" : text
    }

    /// Sends one ordinary quit request to each app and waits. Returns whether all of them exited.
    static func requestQuit(_ apps: [any QuittableApp], grace: Duration) -> Bool {
        apps.filter { !$0.hasExited }.forEach { _ = $0.terminate() }
        let deadline = ContinuousClock.now.advanced(by: grace)
        while apps.contains(where: { !$0.hasExited }) {
            guard ContinuousClock.now < deadline else { return false }
            usleep(50_000)
        }
        return true
    }

    /// Asks running copies to quit so the bundle can be replaced. A copy that stays open, for
    /// example to ask about unsaved work, stops the operation.
    public static func stopRunning(_ bundleID: String) throws {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard requestQuit(running, grace: .seconds(10)) else { throw ApplicationInstallError.targetRunning }
    }

    public static func install(_ app: URL, named name: String, replacing target: URL? = nil,
                               in forcedFolder: URL? = nil, journal: OperationJournal? = nil,
                               receipt initialReceipt: OperationReceipt? = nil,
                               beforePlacement: () throws -> Void = {}, verify: (URL) throws -> Void) throws -> URL {
        let folder: URL
        if let target {
            guard FileManager.default.fileExists(atPath: target.path) else { throw ApplicationInstallError.copyFailed }
            folder = target.deletingLastPathComponent()
        } else if let forcedFolder {
            do {
                try FileManager.default.createDirectory(at: forcedFolder, withIntermediateDirectories: true)
            } catch {
                throw ApplicationInstallError.noDestination
            }
            folder = forcedFolder
        } else {
            folder = try destination()
        }
        let final = target ?? folder.appendingPathComponent(filename(for: name, in: folder), isDirectory: true)
        let token = UUID().uuidString
        let staged = folder.appendingPathComponent(".luna-new-\(token)-\(final.lastPathComponent)", isDirectory: true)
        let previous = folder.appendingPathComponent(".luna-old-\(token)-\(final.lastPathComponent)", isDirectory: true)
        let manager = FileManager.default
        var receipt = initialReceipt
        receipt?.destination = final.path
        receipt?.backup = target == nil ? nil : previous.path
        if let journal, let receipt { try journal.save(receipt) }

        var hadPrevious = false
        var placed = false
        defer {
            try? manager.removeItem(at: staged)
            // Nothing was moved, so the Applications folder is as it was. Say so: an operation left
            // "in progress" here would otherwise look interrupted and block the app until inspected.
            if !placed, !hadPrevious, !manager.fileExists(atPath: previous.path) {
                receipt?.stage = OperationReceipt.stoppedStage
                receipt?.outcome = "failed"
                receipt?.recovery = "not needed"
                receipt?.backup = nil
                if let journal, let receipt { try? journal.save(receipt) }
            }
        }
        do {
            try manager.copyItem(at: app, to: staged)
        } catch {
            throw ApplicationInstallError.copyFailed
        }
        try verify(staged)
        receipt?.stage = "staged and verified"
        if let journal, let receipt { try journal.save(receipt) }
        try beforePlacement()

        var current = stat()
        /// Puts the displaced copy back after a failed placement and records what actually happened.
        func restorePrevious() throws {
            guard hadPrevious else { return }
            var returned = stat()
            let restored = (try? manager.moveItem(at: previous, to: final)) != nil &&
                lstat(final.path, &returned) == 0 && returned.st_dev == current.st_dev &&
                returned.st_ino == current.st_ino
            receipt?.outcome = restored ? "failed" : "recovery required"
            receipt?.stage = restored ? OperationReceipt.restoredStage : "restore failed"
            receipt?.recovery = restored ? "previous copy restored" : "previous copy retained"
            if restored { receipt?.backup = nil }
            // The journal may be the thing that failed. The files are what matter.
            if let journal, let receipt { try? journal.save(receipt) }
            if !restored { throw ApplicationInstallError.restoreFailed }
        }
        let present = lstat(final.path, &current) == 0
        guard present || (target == nil && errno == ENOENT) else { throw ApplicationInstallError.copyFailed }
        if present {
            // A new install must never displace an app that appeared after name selection.
            guard target != nil, current.st_mode & S_IFMT == S_IFDIR else { throw ApplicationInstallError.copyFailed }
            do {
                try manager.moveItem(at: final, to: previous)
                hadPrevious = true
                receipt?.stage = "previous displaced"
                receipt?.recovery = "previous copy retained"
                if let journal, let receipt { try journal.save(receipt) }
            } catch {
                try restorePrevious()
                throw ApplicationInstallError.copyFailed
            }
        }
        do {
            try manager.moveItem(at: staged, to: final)
            placed = true
        } catch {
            try restorePrevious()
            throw ApplicationInstallError.copyFailed
        }
        // Keep the old copy until the caller has confirmed the installed bundle. If a
        // journal write or later confirmation fails, the recovery copy remains untouched.
        receipt?.stage = "replacement placed"
        receipt?.outcome = "confirmation pending"
        if let journal, let receipt { try journal.save(receipt) }
        if hadPrevious && journal == nil { try? manager.removeItem(at: previous) }
        return final
    }

    /// Restores a single displaced previous copy only when the destination is absent. Staged
    /// copies and ambiguous backups are preserved for inspection; their completeness is unknown.
    /// Luna does not call this at launch: successful replacements keep their backups, so doing so
    /// would bring back an app the person has since removed.
    @discardableResult
    static func recover(in folder: URL) -> Int {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { return 0 }
        var olds: [String: [URL]] = [:]
        for name in names where name.hasPrefix(".luna-old-") {
            guard let finalName = finalName(name), finalName.lowercased().hasSuffix(".app") else { continue }
            let url = folder.appendingPathComponent(name, isDirectory: true)
            var entry = stat()
            guard lstat(url.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFDIR else { continue }
            olds[finalName, default: []].append(url)
        }
        var restored = 0
        for (name, candidates) in olds where candidates.count == 1 {
            let final = folder.appendingPathComponent(name, isDirectory: true)
            var entry = stat()
            // lstat also detects dangling symlinks, which must never be replaced.
            guard lstat(final.path, &entry) != 0, errno == ENOENT else { continue }
            if (try? manager.moveItem(at: candidates[0], to: final)) != nil { restored += 1 }
        }
        return restored
    }

    /// `.luna-old-<UUID>-Final.app` → `Final.app`.
    private static func finalName(_ name: String) -> String? {
        let prefixes = [".luna-old-", ".luna-new-"]
        guard let prefix = prefixes.first(where: { name.hasPrefix($0) }) else { return nil }
        let rest = name.dropFirst(prefix.count)
        guard rest.count > 37, rest[rest.index(rest.startIndex, offsetBy: 36)] == "-",
              UUID(uuidString: String(rest.prefix(36))) != nil else { return nil }
        return String(rest.dropFirst(37))
    }

    /// Confirms the staged copy is genuinely the app Luna converted: same executable bytes, identity
    /// and version, and an intact deep signature.
    public static func verifyCopy(_ copy: URL, against source: URL, report: IPAPreflight) throws {
        let copyExecutable = try executableURL(in: copy)
        let sourceExecutable = try executableURL(in: source)
        guard try infoValue("CFBundleIdentifier", in: copy) == report.bundleID,
              try infoValue("CFBundleShortVersionString", in: copy) == report.version,
              try infoValue("CFBundleVersion", in: copy) == report.build,
              copyExecutable.lastPathComponent == sourceExecutable.lastPathComponent,
              let original = try? FileDigest.regularFile(sourceExecutable, limit: 512 * 1024 * 1024),
              let staged = try? FileDigest.regularFile(copyExecutable, limit: 512 * 1024 * 1024),
              original == staged else { throw ApplicationInstallError.invalidApp }
        let result = try? ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/codesign"),
                                            arguments: ["--verify", "--deep", "--strict", copy.path],
                                            environment: ProcessRunner.environment(
                                                home: FileManager.default.homeDirectoryForCurrentUser,
                                                temporary: FileManager.default.temporaryDirectory),
                                            timeout: .seconds(90))
        guard result?.status == 0 else { throw ApplicationInstallError.invalidApp }
    }

    /// The main executable of either a flat converted app or a conventional Contents bundle.
    public static func executableURL(in app: URL) throws -> URL {
        let name = try infoValue("CFBundleExecutable", in: app)
        let conventional = app.appendingPathComponent("Contents/MacOS/\(name)")
        if FileManager.default.fileExists(atPath: conventional.path) { return conventional }
        return app.appendingPathComponent(name)
    }

    public static func infoValue(_ key: String, in app: URL) throws -> String {
        let candidates = [app.appendingPathComponent("Contents/Info.plist"), app.appendingPathComponent("Info.plist")]
        for plist in candidates {
            guard let data = try? Data(contentsOf: plist),
                  let fields = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
                  let value = fields[key] as? String, !value.isEmpty else { continue }
            return value
        }
        throw ApplicationInstallError.invalidApp
    }
}
