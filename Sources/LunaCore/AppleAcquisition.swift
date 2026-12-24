import CryptoKit
import Darwin
import Foundation

public enum AcquisitionError: LocalizedError, Equatable {
    case missingHelper, unverifiedHelper, unavailable, timeout, signIn, license, paidApp, priceUnknown
    case appUnavailable, storage, terms, keychain
    case network, appleService, rateLimited, dependency
    case lowSpace(needed: Int64)

    public var errorDescription: String? {
        switch self {
        case .missingHelper: "Select the official ipatool \(HelperTool.ipatool.version) executable to connect an Apple Account."
        case .unverifiedHelper: "This executable doesn’t match the reviewed ipatool \(HelperTool.ipatool.version) Apple silicon release. Choose the official release build."
        case .unavailable: "Luna couldn’t complete the request with Apple. Check your connection and try again."
        case .timeout: "The Apple request timed out or stopped making progress. Retry on a stable connection."
        case .signIn: "The Apple Account session is missing or expired. Connect your account again, then retry."
        case .license: "Apple wouldn’t obtain a license for this app. Check the account, price and storefront, then try again."
        case .paidApp: "This is a paid app and the account doesn’t own it. Buy it in the App Store, then try again."
        case .priceUnknown: "Apple didn’t confirm the price. Open the App Store to check it, then try again."
        case .appUnavailable: "Apple couldn’t find this app in the connected account’s storefront. Check that the storefront matches the listing."
        case .terms: "Apple has new App Store terms. Open the App Store, accept them, then try again."
        case .keychain: "Luna couldn’t read your saved sign-in. Check again. If macOS asks about ipatool and the Keychain, enter your Mac password and choose Always Allow."
        case .storage: "The download ran out of disk space. Free up space and try again."
        case .network: "The connection to Apple failed. Check your network and try again."
        case .appleService: "Apple’s service returned an error. Wait and try again."
        case .rateLimited: "The request was rate limited. Wait before trying again."
        case .dependency: "ipatool couldn’t start. Check the selected helper and try again."
        case .lowSpace(let needed):
            "Free about \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) of disk space before downloading this app."
        }
    }
}

public struct AppleAcquisition: Sendable {
    public static let version = HelperTool.ipatool.version
    public static let releasePage = URL(string: "https://github.com/majd/ipatool/releases/tag/v\(version)")!
    public static let pinnedDigest = HelperTool.ipatool.binaryDigest

    public enum AccountStatus: Sendable, Equatable {
        case storedSession, needsSignIn
    }

    public let executable: URL
    private let check: @Sendable (URL) throws -> Void
    /// The wait before each quiet retry of a download or purchase.
    let retryDelays: [Duration]

    public init(executable: URL) {
        self.init(executable: executable, check: { _ = try Self.verify($0) })
    }

    init(executable: URL, retryDelays: [Duration] = [.seconds(2), .seconds(5)],
         check: @escaping @Sendable (URL) throws -> Void) {
        self.executable = executable.resolvingSymlinksInPath()
        self.retryDelays = retryDelays
        self.check = check
    }

    public static func locate(selected: URL?, in helpers: URL? = nil) throws -> Self {
        if let helpers {
            do {
                return Self(executable: try Helpers.prepare(.ipatool, selected: selected, in: helpers))
            } catch let error as HelperError {
                switch error {
                case .missing: throw AcquisitionError.missingHelper
                case .unverified: throw AcquisitionError.unverifiedHelper
                default: throw AcquisitionError.unavailable
                }
            }
        }
        // Without Luna's private folder, only a copy chosen explicitly is used.
        guard let selected, FileManager.default.fileExists(atPath: selected.path) else {
            throw AcquisitionError.missingHelper
        }
        guard let executable = try? verify(selected) else { throw AcquisitionError.unverifiedHelper }
        return Self(executable: executable)
    }

    public static func install(into helpers: URL,
                               progress: @escaping @Sendable (ByteProgress) -> Void = { _ in }) async throws -> Self {
        do {
            return Self(executable: try await Helpers.install(.ipatool, into: helpers, progress: progress))
        } catch let error as HelperError {
            switch error {
            case .download: throw AcquisitionError.network
            case .install: throw AcquisitionError.storage
            case .missing, .unverified: throw AcquisitionError.unverifiedHelper
            }
        }
    }

    @discardableResult public static func verify(_ url: URL) throws -> URL {
        do {
            return try Helpers.verify(url, as: .ipatool)
        } catch {
            throw AcquisitionError.unverifiedHelper
        }
    }

    /// The executable after the pinned-release check, for callers that start it themselves.
    func verifiedExecutable() throws -> URL {
        try check(executable)
        return executable
    }

    /// The environment ipatool runs with: what a normal Terminal launch provides, minus anything
    /// private. A bare HOME/PATH environment was the only setup in which a first-time two-factor
    /// sign-in was seen to fail while a normal Terminal launch succeeded (2026-12-07, macOS 15.6.1),
    /// so Luna passes the ordinary user and locale settings too. No secrets are ever placed here.
    static func helperEnvironment(_ base: [String: String] = ProcessInfo.processInfo.environment,
                                  terminal: Bool = false) -> [String: String] {
        var environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "TMPDIR": FileManager.default.temporaryDirectory.path,
            "USER": base["USER"] ?? NSUserName(),
            "LOGNAME": base["LOGNAME"] ?? NSUserName(),
            "SHELL": base["SHELL"] ?? "/bin/zsh",
            "LANG": base["LANG"] ?? Self.posixLocale(),
        ]
        if let encoding = base["__CF_USER_TEXT_ENCODING"] { environment["__CF_USER_TEXT_ENCODING"] = encoding }
        if terminal { environment["TERM"] = "xterm-256color" }
        return environment
    }

    private static func posixLocale() -> String {
        let identifier = Locale.current.identifier.split(separator: "@").first.map(String.init) ?? "en_US"
        let usable = identifier.range(of: #"^[a-z]{2,3}(_[A-Z]{2})?$"#, options: .regularExpression) != nil
        return (usable ? identifier : "en_US") + ".UTF-8"
    }

    /// After an update macOS asks whether the new ipatool may use the Keychain. Stopping ipatool while the
    /// person types their Mac password would lose the answer, so Luna waits as long as that can take.
    static let answerLimit = Duration.seconds(5 * 60)

    public func accountStatus() throws -> AccountStatus { try accountStatus(limit: Self.answerLimit) }

    func accountStatus(limit: Duration) throws -> AccountStatus {
        try check(executable)
        let response: Result
        do {
            response = try run(["auth", "info"], limits: Limits(total: limit))
        } catch AcquisitionError.timeout {
            // It only reads the saved session, so the wait was for the Keychain and not the network.
            throw AcquisitionError.keychain
        }
        if response.success { return .storedSession }
        if response.failure == .signIn { return .needsSignIn }
        throw response.failure
    }

    /// Removes the session ipatool stores. Luna holds no copy of it.
    public func signOut() throws {
        try check(executable)
        let response = try run(["auth", "revoke"], limits: Limits(total: .seconds(30)))
        guard response.success else { throw response.failure }
    }

    /// A download fails when it stops making progress, not merely because it is large or slow.
    public struct Limits: Sendable {
        public var total: Duration
        public var stall: Duration?

        public init(total: Duration = .seconds(4 * 60 * 60), stall: Duration? = nil) {
            self.total = total
            self.stall = stall
        }

        public static let download = Limits(stall: .seconds(180))
    }

    public func download(appID: Int64, bundleID: String, to destination: URL, preferPad: Bool,
                         limits: Limits = .download, progress: (Int64) -> Void = { _ in }) throws {
        guard appID > 0, isBundleIdentifier(bundleID), destination.isFileURL else {
            throw AcquisitionError.appUnavailable
        }
        try check(executable)
        let command = ["download", "--app-id", String(appID), "--bundle-identifier", bundleID,
                       "--output", destination.path, "--platform"]
        let primary = preferPad ? "ipad" : "iphone"
        try retrying {
            var result = try run(command + [primary], limits: limits, destination: destination, progress: progress)
            if result.failure == .appUnavailable && !FileManager.default.fileExists(atPath: destination.path) {
                result = try run(command + [preferPad ? "iphone" : "ipad"], limits: limits,
                                 destination: destination, progress: progress)
            }
            guard result.success, FileManager.default.fileExists(atPath: destination.path) else { throw result.failure }
        }
    }

    /// Obtains a store license for an app with the existing account. Free apps are added to the
    /// account; a paid app is bought at its listed price.
    public func purchase(appID: Int64, bundleID: String, preferPad: Bool) throws {
        guard appID > 0, isBundleIdentifier(bundleID) else { throw AcquisitionError.appUnavailable }
        try check(executable)
        let command = ["purchase", "--app-id", String(appID), "--bundle-identifier", bundleID, "--platform"]
        let primary = preferPad ? "ipad" : "iphone"
        try retrying {
            var result = try run(command + [primary], limits: Limits(total: .seconds(3 * 60)))
            if result.failure == .appUnavailable {
                result = try run(command + [preferPad ? "iphone" : "ipad"], limits: Limits(total: .seconds(3 * 60)))
            }
            guard result.success else { throw result.failure }
        }
    }

    /// A download that stopped making progress, kept apart from one that ran past its overall deadline.
    private struct Stalled: Error {}

    /// A dropped connection or a hiccup at Apple usually passes, so the request is made again before
    /// Luna reports it. Nothing else is repeated. A stall already took minutes, so it gets one retry.
    private func retrying(_ attempt: () throws -> Void) throws {
        var delays = retryDelays[...]
        var stalled = false
        while true {
            do {
                return try attempt()
            } catch {
                let passing = error is Stalled ? !stalled : [.network, .appleService].contains(error as? AcquisitionError)
                stalled = stalled || error is Stalled
                guard passing, let delay = delays.popFirst() else {
                    throw error is Stalled ? AcquisitionError.timeout : error
                }
                let end = SuspendingClock.now.advanced(by: delay)
                while SuspendingClock.now < end {
                    try Task.checkCancellation()
                    usleep(50_000)
                }
            }
        }
    }

    private struct Result {
        let success: Bool
        let failure: AcquisitionError
    }

    private func run(_ arguments: [String], limits: Limits, destination: URL? = nil,
                     progress: (Int64) -> Void = { _ in }) throws -> Result {
        try Task.checkCancellation()
        let process = Process()
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw AcquisitionError.unavailable }
        process.executableURL = executable
        process.arguments = ["--format", "json", "--non-interactive"] + arguments
        process.environment = Self.helperEnvironment()
        if let destination { process.currentDirectoryURL = destination.deletingLastPathComponent() }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw AcquisitionError.dependency
        }
        try? pipe.fileHandleForWriting.close()
        defer {
            if process.isRunning {
                process.terminate()
                let grace = ContinuousClock.now.advanced(by: .seconds(1))
                while process.isRunning && ContinuousClock.now < grace { usleep(20_000) }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                process.waitForExit(limit: .seconds(2))
            }
            try? reader.close()
        }

        // Time asleep doesn't count as a stalled download.
        let started = SuspendingClock.now
        let deadline = started.advanced(by: limits.total)
        var lastActivity = started
        var nextMeasure = started
        var buffer = [UInt8](repeating: 0, count: 8192)
        var output = Data()
        var written: Int64 = 0
        var reported: Int64 = 0
        while true {
            try Task.checkCancellation()
            let now = SuspendingClock.now
            guard now < deadline else { throw AcquisitionError.timeout }
            if let stall = limits.stall, now >= lastActivity.advanced(by: stall) { throw Stalled() }
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                guard output.count + count <= 65_536 else { throw AcquisitionError.unavailable }
                output.append(contentsOf: buffer.prefix(count))
            } else if count == 0 {
                // End of output: ipatool closed it by exiting. Don't wait for `isRunning`, which can
                // lag by seconds on a busy Mac and would look like a stall.
                break
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                throw AcquisitionError.unavailable
            }
            if let destination, now >= nextMeasure {
                nextMeasure = now.advanced(by: .milliseconds(200))
                let size = try Self.measure(destination)
                if size.all != written {
                    written = size.all
                    lastActivity = now
                }
                // Report the current figure, which may briefly dip or rise while part files are merged.
                if size.received > 0, size.received != reported {
                    reported = size.received
                    progress(reported)
                }
            }
            if count <= 0 { usleep(75_000) }
        }
        // Bounded: if ipatool closed its output but keeps running, the download didn't succeed.
        let status = process.exitStatus(limit: limits.stall ?? .seconds(30))
        var success = false
        var failure = AcquisitionError.unavailable
        for line in output.split(separator: 10) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            if object["success"] as? Bool == true { success = true }
            guard let error = object["error"] as? String else { continue }
            let detail = error.lowercased()
            if detail.contains("no space left on device") || detail.contains("disk quota exceeded") {
                failure = .storage
            } else if detail.contains("failed to accept app store terms") || detail.contains("requires terms acceptance") {
                // Before the license and sign-in words, which these messages can also carry.
                failure = .terms
            } else if detail.contains("license") || detail.contains("purchase required") {
                failure = .license
            } else if ["failed to get account", "password token", "not logged in", "unauthorized",
                       "authentication", "auth code", "sign in"].contains(where: detail.contains) ||
                        // A bare status code. Digits inside app identifiers or sizes don't count.
                        detail.range(of: #"\b401\b"#, options: .regularExpression) != nil {
                failure = .signIn
            } else if detail.contains("app not found") || detail.contains("failed to find app") {
                failure = .appUnavailable
            } else if detail.contains("too many requests") || detail.range(of: #"\b429\b"#, options: .regularExpression) != nil {
                failure = .rateLimited
            } else if detail.contains("purchasing paid apps is not supported") {
                failure = .paidApp
            } else if ["temporarily unavailable", "service unavailable", "bad gateway", "gateway timeout"]
                        .contains(where: detail.contains) {
                // Before the network words: a gateway timeout is Apple's end.
                failure = .appleService
            } else if ["no such host", "network is unreachable", "connection refused", "connection reset",
                       "timeout", "context deadline exceeded"].contains(where: detail.contains) ||
                        detail.range(of: #"\beof\b"#, options: .regularExpression) != nil {
                failure = .network
            }
        }
        return Result(success: success && status == 0, failure: failure)
    }

    /// `received` estimates downloaded bytes. ipatool fills `<name>.tmp` and sibling part folders, then
    /// rewrites that into the destination, so the two stages must not be added together. `all` counts every
    /// byte and shows whether anything is still happening.
    private static func measure(_ destination: URL) throws -> (received: Int64, all: Int64) {
        func size(_ url: URL) -> (bytes: Int64, mode: mode_t)? {
            var item = stat()
            return lstat(url.path, &item) == 0 ? (item.st_size, item.st_mode & S_IFMT) : nil
        }
        let folder = destination.deletingLastPathComponent()
        let temporary = destination.appendingPathExtension("tmp")
        var final: Int64 = 0
        var partial: Int64 = 0
        for url in [temporary, destination] {
            guard let item = size(url) else { continue }
            guard item.mode == S_IFREG, item.bytes <= IPAArchive.fileLimit else { throw IPAError.limit }
            if url == destination { final = item.bytes } else { partial = item.bytes }
        }
        let prefix = temporary.lastPathComponent + "."
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix(prefix) {
            let parts = folder.appendingPathComponent(name)
            guard size(parts)?.mode == S_IFDIR else { continue }
            for part in (try? FileManager.default.contentsOfDirectory(atPath: parts.path)) ?? [] {
                guard let item = size(parts.appendingPathComponent(part)), item.mode == S_IFREG else { continue }
                partial += item.bytes
            }
        }
        return (max(partial, final), partial + final)
    }
}

public enum FileDigest {
    public static func regularFile(_ url: URL, limit: Int) throws -> SHA256.Digest {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw IPAError.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        return try read(handle, limit: limit)
    }

    public static func read(_ handle: FileHandle, limit: Int) throws -> SHA256.Digest {
        var entry = stat()
        guard fstat(handle.fileDescriptor, &entry) == 0, entry.st_mode & S_IFMT == S_IFREG,
              entry.st_size > 0, entry.st_size <= limit else { throw IPAError.unreadable }
        var digest = SHA256()
        var total = 0
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            total += chunk.count
            guard total <= entry.st_size else { throw IPAError.unreadable }
            digest.update(data: chunk)
        }
        guard total == entry.st_size else { throw IPAError.unreadable }
        return digest.finalize()
    }
}

extension SHA256.Digest {
    public var hex: String { map { String(format: "%02x", $0) }.joined() }
}

/// What to do when Apple reports that the account has no license. Only a confirmed zero price is
/// added automatically; an unknown price stays a decision for the person.
public enum LicensePolicy: Equatable, Sendable {
    case free, paid, unknown

    public init(price: Double?) {
        guard let price, price.isFinite, price >= 0 else {
            self = .unknown
            return
        }
        self = price == 0 ? .free : .paid
    }
}
