import Darwin
import Foundation

/// Private files that belong to the one-time preparation and to every recovered model. Nothing here
/// is ever written into an app bundle.
public struct PreparationPaths: Sendable {
    public let root: URL

    public init(support: URL) {
        root = support.appendingPathComponent("Preparation", isDirectory: true)
    }

    public var helpers: URL { root.appendingPathComponent("Helpers", isDirectory: true) }
    public var models: URL { root.appendingPathComponent("models", isDirectory: true) }
    public var snapshot: URL { root.appendingPathComponent("enrollment.snapshot") }

    public func make() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        for folder in [root, helpers, models] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
    }
}

public struct EnrollmentState: Sendable, Equatable {
    public enum Status: Sendable, Equatable { case missing, ready, unusable }
    public let status: Status
    public let modelCount: Int

    public var isReady: Bool { status == .ready }
}

public enum Enrollment {
    public static func state(_ paths: PreparationPaths) -> EnrollmentState {
        let models = ((try? FileManager.default.contentsOfDirectory(atPath: paths.models.path)) ?? [])
            .filter { $0.lowercased().hasSuffix(".bin") }.count
        var entry = stat()
        guard lstat(paths.snapshot.path, &entry) == 0 else {
            return EnrollmentState(status: errno == ENOENT ? .missing : .unusable, modelCount: models)
        }
        let usable = snapshotIsUsable(at: paths.snapshot)
        return EnrollmentState(status: usable ? .ready : .unusable, modelCount: models)
    }

    public static func snapshotIsUsable(at url: URL) -> Bool {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var entry = stat()
        guard fstat(descriptor, &entry) == 0, entry.st_mode & S_IFMT == S_IFREG, entry.st_size > 30,
              entry.st_uid == getuid(), (entry.st_mode & 0o077) == 0 else { return false }
        let magic = Array("UFENRS1\u{0}".utf8)
        var bytes = [UInt8](repeating: 0, count: magic.count)
        let count = bytes.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
        return count == magic.count && bytes == magic
    }

    public static func remove(_ paths: PreparationPaths) throws {
        for url in [paths.snapshot, paths.models] {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        try paths.make()
    }
}
