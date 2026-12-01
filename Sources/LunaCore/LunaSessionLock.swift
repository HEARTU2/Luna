import Darwin
import Foundation

/// A process holds this lock before opening the model or touching operation state.
public final class LunaSessionLock {
    public enum Failure: Error, Equatable {
        case inUse
        case unavailable
    }

    private let descriptor: Int32

    public init(support: URL) throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let parent = open(support.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { throw Failure.unavailable }
        defer { close(parent) }
        let lock = openat(parent, "session.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw Failure.unavailable }
        var keep = false
        defer { if !keep { close(lock) } }
        var information = stat()
        guard fstat(lock, &information) == 0, information.st_mode & S_IFMT == S_IFREG,
              information.st_uid == geteuid(), information.st_nlink == 1 else { throw Failure.unavailable }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            throw errno == EWOULDBLOCK ? Failure.inUse : .unavailable
        }
        descriptor = lock
        keep = true
    }

    deinit { close(descriptor) }
}
