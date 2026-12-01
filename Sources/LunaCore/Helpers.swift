import CryptoKit
import Darwin
import Foundation

/// The two external command line tools Luna needs. Each release archive and the binary it carries
/// are pinned by SHA-256, so a download or an existing copy is accepted only when it matches.
public struct HelperTool: Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let version: String
    /// File name inside the pinned release archive.
    let archiveMember: String
    public let archiveDigest: String
    public let binaryDigest: String

    var archiveURL: URL {
        switch id {
        case "unfairplay":
            URL(string: "https://github.com/DrWhax/unfairplay/releases/download/v\(version)/unfairplay-v\(version)-darwin-arm64.tar.gz")!
        default:
            URL(string: "https://github.com/majd/ipatool/releases/download/v\(version)/ipatool-\(version)-macos-arm64.tar.gz")!
        }
    }

    public static let ipatool = HelperTool(
        id: "ipatool",
        displayName: "ipatool",
        version: "2.8.1",
        archiveMember: "bin/ipatool-2.8.1-macos-arm64",
        archiveDigest: "3ad673375ea6bc479df0340df03950c3f6669ab554466b05e4bb99b3369d0dd2",
        binaryDigest: "3c84c92cb2fd9d733763decaae96b4199d394d03f0e299e600d16ae894f24b53"
    )

    public static let unfairplay = HelperTool(
        id: "unfairplay",
        displayName: "UnfairPlay",
        version: "0.4.0",
        archiveMember: "unfairplay-v0.4.0-darwin-arm64/unfairplay",
        archiveDigest: "98e7df0dfcc07f984bddf8afac7a260b8dbbf96646de529461c78d17d0d4bd51",
        binaryDigest: "af21629eca8df7c9c1a161759a2fcc30ccb2393374184e103f338e864aac37cf"
    )
}

public enum HelperError: LocalizedError, Equatable {    case missing(String), unverified(String), download(String), install(String)

    public var errorDescription: String? {
        switch self {
        case .missing(let name): "\(name) is needed before Luna can install an app."
        case .unverified(let name): "This \(name) copy doesn’t match the pinned release. Download it again or choose the official build."
        case .download(let name): "Luna couldn’t download \(name). Check the connection and try again."
        case .install(let name): "Luna couldn’t prepare \(name). Check free disk space and try again."
        }
    }
}

/// Downloading, verifying, extracting and locating the pinned helpers.
public enum Helpers {
    private static let archiveLimit = 150 * 1024 * 1024

    /// Standard places a person may already keep the tools. The private Luna folder is tried first by
    /// callers; these only make an existing installation reusable.
    public static func standardDirectories(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            home.appendingPathComponent(".local/bin", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/bin", isDirectory: true),
        ]
    }

    public static func verify(_ url: URL, as tool: HelperTool) throws -> URL {
        let resolved = url.resolvingSymlinksInPath()
        guard url.isFileURL, FileManager.default.isExecutableFile(atPath: resolved.path),
              let digest = try? FileDigest.regularFile(resolved, limit: 120 * 1024 * 1024),
              digest.hex == tool.binaryDigest else { throw HelperError.unverified(tool.displayName) }
        return resolved
    }

    /// Returns a verified copy. `selected` wins when it is present and valid.
    public static func find(_ tool: HelperTool, selected: URL?, in directory: URL) throws -> URL {
        var candidates: [URL] = []
        if let selected { candidates.append(selected) }
        candidates.append(directory.appendingPathComponent(tool.id))
        candidates += standardDirectories().map { $0.appendingPathComponent(tool.id) }
        var found = false
        for candidate in candidates where FileManager.default.fileExists(atPath: candidate.path) {
            found = true
            if let verified = try? verify(candidate, as: tool) { return verified }
        }
        throw found ? HelperError.unverified(tool.displayName) : HelperError.missing(tool.displayName)
    }

    /// Downloads the pinned archive, checks both the archive and the extracted binary, and installs
    /// it with private permissions. There is no fallback to a newer release.
    @discardableResult
    public static func install(_ tool: HelperTool, into directory: URL,
                               progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let scratch = directory.appendingPathComponent(".luna-helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: scratch) }

        let archive = scratch.appendingPathComponent("release.tar.gz")
        let (temporary, response) = try await download(tool.archiveURL, progress: progress)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw HelperError.download(tool.displayName)
        }
        let size = (try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0, size <= archiveLimit else { throw HelperError.download(tool.displayName) }
        guard let digest = try? FileDigest.regularFile(temporary, limit: archiveLimit),
              digest.hex == tool.archiveDigest else { throw HelperError.unverified(tool.displayName) }
        try? FileManager.default.moveItem(at: temporary, to: archive)

        let extracted = scratch.appendingPathComponent((tool.archiveMember as NSString).lastPathComponent)
        try extract(archive, member: tool.archiveMember, to: scratch)
        guard let verified = try? verify(extracted, as: tool) else {
            throw HelperError.unverified(tool.displayName)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: verified.path)

        let destination = directory.appendingPathComponent(tool.id)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: verified, to: destination)
        } catch {
            throw HelperError.install(tool.displayName)
        }
        return destination
    }

    private static func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> (URL, URLResponse) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            return try await URLSession.shared.download(for: request, delegate: DownloadProgress(progress))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw HelperError.download(url.lastPathComponent)
        }
    }

    static func extract(_ archive: URL, member: String, to directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        let depth = max(0, member.split(separator: "/").count - 1)
        process.arguments = ["-xzf", archive.path, "-C", directory.path, "--no-same-owner"]
            + (depth > 0 ? ["--strip-components", String(depth)] : [])
            + [member]
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        do {
            try process.run()
        } catch {
            throw HelperError.install(member)
        }
        process.waitUntilExit()
        _ = try? errors.fileHandleForReading.readToEnd()
        guard process.terminationStatus == 0 else { throw HelperError.install(member) }
    }

    private final class DownloadProgress: NSObject, URLSessionTaskDelegate, Sendable {
        let report: @Sendable (Int64) -> Void

        init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            report(totalBytesWritten)
        }
    }
}

/// A synchronous runner with separate bounded output, an overall deadline and cancellation. Helper
/// output never contains account data in Luna's commands, so keeping it in memory is enough.
enum ProcessRunner {
    struct Result: Sendable {
        let status: Int32
        let output: Data
        let errors: Data
    }

    static func run(_ executable: URL, arguments: [String], environment: [String: String],
                    timeout: Duration, outputLimit: Int = 1024 * 1024) throws -> Result {
        try Task.checkCancellation()
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        let outFD = stdout.fileHandleForReading.fileDescriptor
        let errFD = stderr.fileHandleForReading.fileDescriptor
        guard fcntl(outFD, F_SETFL, O_NONBLOCK) == 0, fcntl(errFD, F_SETFL, O_NONBLOCK) == 0 else {
            throw HelperError.install(executable.lastPathComponent)
        }
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
        } catch {
            throw HelperError.install(executable.lastPathComponent)
        }
        try? stdout.fileHandleForWriting.close()
        try? stderr.fileHandleForWriting.close()
        defer {
            if process.isRunning {
                process.terminate()
                let grace = ContinuousClock.now.advanced(by: .seconds(1))
                while process.isRunning && ContinuousClock.now < grace { usleep(20_000) }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                process.waitUntilExit()
            }
            try? stdout.fileHandleForReading.close()
            try? stderr.fileHandleForReading.close()
        }

        let deadline = ContinuousClock.now.advanced(by: timeout)
        var out = Data()
        var err = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw UnfairPlayError.timeout }
            var activity = false
            let outCount = read(outFD, &buffer, buffer.count)
            if outCount > 0 {
                activity = true
                if out.count + outCount <= outputLimit { out.append(contentsOf: buffer.prefix(outCount)) }
            }
            let errorCount = read(errFD, &buffer, buffer.count)
            if errorCount > 0 {
                activity = true
                if err.count + errorCount <= outputLimit { err.append(contentsOf: buffer.prefix(errorCount)) }
            }
            if !process.isRunning && !activity { break }
            if !activity { usleep(30_000) }
        }
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: out, errors: err)
    }

    static func environment(home: URL, temporary: URL) -> [String: String] {
        [
            "HOME": home.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": temporary.path,
        ]
    }
}
