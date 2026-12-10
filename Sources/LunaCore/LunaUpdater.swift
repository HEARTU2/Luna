import CryptoKit
import Darwin
import Foundation

public enum LunaUpdateError: LocalizedError, Equatable {
    case notInstallable, download, tooLarge, signature, image, wrongApp, unsigned, replace, rolledBack

    public var errorDescription: String? {
        switch self {
        case .notInstallable: "This Luna release can’t be installed from inside Luna. Download it from GitHub instead."
        case .download: "Luna couldn’t download the update. Check the connection and try again."
        case .tooLarge: "The update is larger than expected, so Luna stopped downloading it."
        case .signature: "The update’s signature didn’t match Luna’s release key, so Luna didn’t open it."
        case .image: "Luna couldn’t open the update’s disk image."
        case .wrongApp: "The disk image didn’t contain the expected Luna version."
        case .unsigned: "The Luna inside the update failed its code signature check."
        case .replace: "Luna couldn’t replace itself. Your current copy is unchanged."
        case .rolledBack: "Luna couldn’t finish replacing itself and put the previous copy back."
        }
    }
}

/// Installs a newer Luna from its GitHub release. Nothing is opened before the Ed25519 signature made
/// with the release key checks out, and the signature names the tag, so an older image can't be
/// passed off as a newer one.
public enum LunaUpdater {
    /// The release key's public half. The private half stays on the release Mac
    /// (`scripts/sign-update.swift`).
    public static let publicKey = "tsqNtwJ16lO+9amrfOYKsK12Ul9dhyOVdG8RzEpfIRc="
    static let sizeLimit: Int64 = 200 * 1024 * 1024
    static let downloadHosts: Set<String> = ["github.com", "objects.githubusercontent.com",
                                             "release-assets.githubusercontent.com"]

    public enum Phase: Equatable, Sendable { case downloading(ByteProgress), verifying, installing }

    public static func message(tag: String, digest: String) -> Data {
        Data("luna-update-v1\n\(tag)\n\(digest)".utf8)
    }

    /// Both asset addresses come from the repository and tag, never from the release listing.
    static func assets(repository: ReleaseRepository, tag: String) -> (image: URL, signature: URL)? {
        guard SemanticVersion(tag) != nil else { return nil }
        let name = "Luna-\(tag.hasPrefix("v") ? String(tag.dropFirst()) : tag).dmg"
        var link = URLComponents()
        link.scheme = "https"
        link.host = "github.com"
        link.path = "/\(repository.slug)/releases/download/\(tag)/\(name)"
        guard let image = link.url else { return nil }
        link.path += ".sig"
        guard let signature = link.url else { return nil }
        return (image, signature)
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func verify(image: URL, signature: Data, tag: String, key: String = publicKey) throws {
        guard let raw = Data(base64Encoded: key), let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let text = String(data: signature, encoding: .utf8),
              let bytes = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              publicKey.isValidSignature(bytes, for: message(tag: tag, digest: try sha256(of: image)))
        else { throw LunaUpdateError.signature }
    }

    /// Downloads, verifies and installs `tag` over the running copy at `app`, keeping the previous
    /// copy in `backups`. Returns the installed bundle; the caller relaunches.
    public static func install(tag: String, repository: ReleaseRepository, replacing app: URL, backups: URL,
                               bundleIdentifier: String, phase: @escaping @Sendable (Phase) -> Void) async throws -> URL {
        guard let urls = assets(repository: repository, tag: tag) else { throw LunaUpdateError.notInstallable }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("luna-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        let image = work.appendingPathComponent("Luna.dmg")
        let signatureFile = work.appendingPathComponent("Luna.dmg.sig")
        phase(.downloading(ByteProgress(received: 0)))
        try await download(urls.signature, to: signatureFile, limit: 4096) { _ in }
        try await download(urls.image, to: image, limit: sizeLimit) { phase(.downloading($0)) }
        phase(.verifying)
        try verify(image: image, signature: try Data(contentsOf: signatureFile), tag: tag)
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let staged = try extract(image: image, version: version, bundleIdentifier: bundleIdentifier,
                                 beside: app, work: work)
        phase(.installing)
        try replace(app, with: staged, backups: backups)
        return app
    }

    // MARK: Download

    static func download(_ url: URL, to destination: URL, limit: Int64,
                         progress: @escaping @Sendable (ByteProgress) -> Void) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 15 * 60
        let session = URLSession(configuration: configuration, delegate: GitHubRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let file: URL
        let response: URLResponse
        do {
            (file, response) = try await session.download(from: url, delegate: Progress(progress))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LunaUpdateError.download
        }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let host = http.url?.host, downloadHosts.contains(host) else { throw LunaUpdateError.download }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? nil
        guard let size, size > 0 else { throw LunaUpdateError.download }
        guard size <= limit else { throw LunaUpdateError.tooLarge }
        do {
            try FileManager.default.moveItem(at: file, to: destination)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        } catch {
            throw LunaUpdateError.download
        }
        progress(ByteProgress(received: size, expected: size))
    }

    private final class Progress: NSObject, URLSessionDownloadDelegate {
        let report: @Sendable (ByteProgress) -> Void
        init(_ report: @escaping @Sendable (ByteProgress) -> Void) { self.report = report }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if totalBytesWritten > LunaUpdater.sizeLimit { downloadTask.cancel() }
            report(ByteProgress(written: totalBytesWritten, expectedToWrite: totalBytesExpectedToWrite))
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    // MARK: Disk image

    /// Mounts the verified image read-only, checks the app inside and copies it next to the running
    /// copy so the final move stays on one volume.
    static func extract(image: URL, version: String, bundleIdentifier: String, beside app: URL, work: URL) throws -> URL {
        let mount = work.appendingPathComponent("mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let attach = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/hdiutil"),
                                           arguments: ["attach", "-nobrowse", "-readonly", "-noautoopen",
                                                       "-mountpoint", mount.path, image.path],
                                           environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"], timeout: .seconds(120))
        guard attach.status == 0 else { throw LunaUpdateError.image }
        defer {
            _ = try? ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/hdiutil"), arguments: ["detach", "-force", mount.path],
                                       environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"], timeout: .seconds(60))
        }
        let source = mount.appendingPathComponent("Luna.app", isDirectory: true)
        try check(source, version: version, bundleIdentifier: bundleIdentifier)
        let staged = app.deletingLastPathComponent().appendingPathComponent(".Luna-update-\(UUID().uuidString).app")
        let copy = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: [source.path, staged.path],
                                         environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(300))
        guard copy.status == 0 else {
            try? FileManager.default.removeItem(at: staged)
            throw LunaUpdateError.replace
        }
        do {
            try check(staged, version: version, bundleIdentifier: bundleIdentifier)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        return staged
    }

    static func check(_ bundle: URL, version: String, bundleIdentifier: String) throws {
        var entry = stat()
        guard lstat(bundle.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFDIR,
              let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version else { throw LunaUpdateError.wrongApp }
        let result = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/codesign"),
                                           arguments: ["--verify", "--deep", "--strict", bundle.path],
                                           environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(120))
        guard result.status == 0 else { throw LunaUpdateError.unsigned }
    }

    // MARK: Replacement

    /// Moves the running copy into `backups`, then the staged copy into its place. If the second move
    /// fails, the first is undone.
    static func replace(_ app: URL, with staged: URL, backups: URL) throws {
        try? FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let old = (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String) ?? "previous"
        let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "")
        let backup = backups.appendingPathComponent("Luna-\(old)-\(stamp).app", isDirectory: true)
        do {
            try FileManager.default.moveItem(at: app, to: backup)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw LunaUpdateError.replace
        }
        do {
            try FileManager.default.moveItem(at: staged, to: app)
        } catch {
            try? FileManager.default.moveItem(at: backup, to: app)
            try? FileManager.default.removeItem(at: staged)
            throw LunaUpdateError.rolledBack
        }
    }

    /// Opens `app` once this process has exited.
    public static func relaunch(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$1\"",
                             String(getpid()), app.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

/// Follows GitHub's release download redirects to its own HTTPS hosts only.
private final class GitHubRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, url.scheme == "https", let host = url.host,
              LunaUpdater.downloadHosts.contains(host) else { return completionHandler(nil) }
        completionHandler(request)
    }
}
