import Darwin
import Foundation

public struct InstallationPackage: Sendable {
    public enum Source: Sendable {
        case appleMobileDownload
        case localFile
    }

    public struct Validated: Sendable {
        public let report: IPAPreflight
        fileprivate let url: URL
        fileprivate let fileState: FileState

        /// Recheck the working copy immediately before giving its path to the installer.
        public func checkUnchanged() throws {
            var entry = stat()
            guard lstat(url.path, &entry) == 0, FileState(entry) == fileState else {
                throw IPAError.stagedPackageChanged
            }
        }
    }

    fileprivate struct FileState: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let mode: mode_t
        let links: nlink_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let changedSeconds: Int
        let changedNanoseconds: Int

        init(_ entry: stat) {
            device = entry.st_dev
            inode = entry.st_ino
            size = entry.st_size
            mode = entry.st_mode
            links = entry.st_nlink
            modifiedSeconds = entry.st_mtimespec.tv_sec
            modifiedNanoseconds = entry.st_mtimespec.tv_nsec
            changedSeconds = entry.st_ctimespec.tv_sec
            changedNanoseconds = entry.st_ctimespec.tv_nsec
        }
    }

    public let directory: URL
    public var url: URL { directory.appendingPathComponent("Application.ipa") }
    /// Preparation output stays beside the package so one removal clears everything.
    public var decryptedURL: URL { directory.appendingPathComponent("Application.decrypted.ipa") }
    public var decryptionReportURL: URL { directory.appendingPathComponent("Application.decrypted.json") }
    public var appURL: URL { directory.appendingPathComponent("Application.app", isDirectory: true) }

    public init(parent: URL = FileManager.default.temporaryDirectory) throws {
        var template = Array(parent.appendingPathComponent("luna-install.XXXXXXXX").path.utf8CString)
        guard mkdtemp(&template) != nil else { throw IPAError.stagingStorage }
        directory = URL(fileURLWithPath: String(decoding: template.dropLast().map(UInt8.init(bitPattern:)), as: UTF8.self),
                        isDirectory: true)
    }

    public func stage(_ source: URL) throws {
        try Task.checkCancellation()
        guard source.isFileURL else { throw IPAError.unreadable }
        let fd = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw IPAError.unreadable }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var initial = stat()
        guard fstat(fd, &initial) == 0, initial.st_mode & S_IFMT == S_IFREG else { throw IPAError.unreadable }
        guard initial.st_size <= IPAArchive.fileLimit else { throw IPAError.limit }
        let destination = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard destination >= 0 else { throw IPAError.stagingStorage }
        let output = FileHandle(fileDescriptor: destination, closeOnDealloc: true)
        var total = 0
        while let data = try input.read(upToCount: 256 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            total += data.count
            guard total <= initial.st_size else { throw IPAError.unreadable }
            do { try output.write(contentsOf: data) } catch { throw IPAError.stagingStorage }
        }
        var final = stat()
        guard total == initial.st_size, fstat(fd, &final) == 0,
              initial.st_mtimespec.tv_sec == final.st_mtimespec.tv_sec,
              initial.st_mtimespec.tv_nsec == final.st_mtimespec.tv_nsec else { throw IPAError.unreadable }
        do { try output.close() } catch { throw IPAError.stagingStorage }

        // Preserve existing quarantine attribution when staging an imported file.
        let quarantine = "com.apple.quarantine"
        let size = fgetxattr(fd, quarantine, nil, 0, 0, 0)
        if size > 0 {
            guard size <= 4096 else { throw IPAError.unreadable }
            var value = [UInt8](repeating: 0, count: size)
            guard fgetxattr(fd, quarantine, &value, size, 0, 0) == size,
                  setxattr(url.path, quarantine, value, size, 0, XATTR_NOFOLLOW | XATTR_CREATE) == 0 else {
                throw IPAError.unreadable
            }
        } else if size < 0 && errno != ENOATTR {
            throw IPAError.unreadable
        }
    }

    public func prepare(from source: Source, expectedBundleID: String?,
                        protecting protected: ProtectedApps) throws -> Validated {
        try Task.checkCancellation()
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw IPAError.unreadable }
        defer { close(fd) }
        var entry = stat()
        guard fstat(fd, &entry) == 0, entry.st_mode & S_IFMT == S_IFREG,
              entry.st_uid == getuid(), entry.st_nlink == 1 else {
            throw IPAError.unreadable
        }
        if source == .appleMobileDownload {
            let value = Data("0081;\(String(time(nil), radix: 16));Luna;".utf8)
            let result = value.withUnsafeBytes {
                fsetxattr(fd, "com.apple.quarantine", $0.baseAddress, $0.count, 0, XATTR_CREATE)
            }
            guard result == 0 || errno == EEXIST else { throw IPAError.unreadable }
        }
        guard fchmod(fd, 0o400) == 0, fstat(fd, &entry) == 0 else { throw IPAError.unreadable }
        let report = try IPAPreflight.inspect(url, expectedBundleID: expectedBundleID)
        let validated = Validated(report: report, url: url, fileState: FileState(entry))
        try validated.checkUnchanged()
        guard !protected.contains(report.bundleID) else { throw IPAError.protectedApp }
        return validated
    }

    public func remove() { try? FileManager.default.removeItem(at: directory) }

    /// Clears working folders left behind by an earlier run, such as a quit during preparation. The
    /// age margin leaves a just-finished operation time to finish.
    @discardableResult
    public static func removeStale(in parent: URL = FileManager.default.temporaryDirectory,
                                   olderThan age: TimeInterval = 86_400, now: Date = .now) -> Int {
        let prefix = "luna-install."
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        return names.reduce(0) { removed, name in
            guard name.hasPrefix(prefix), name.count == prefix.count + 8 else { return removed }
            let url = parent.appendingPathComponent(name, isDirectory: true)
            var item = stat()
            guard lstat(parent.appendingPathComponent(name).path, &item) == 0,
                  item.st_mode & S_IFMT == S_IFDIR, item.st_uid == getuid(),
                  now.timeIntervalSince1970 - TimeInterval(item.st_mtimespec.tv_sec) >= age,
                  (try? FileManager.default.removeItem(at: url)) != nil else { return removed }
            return removed + 1
        }
    }
}

/// A rough guard against starting a download that can't fit.
public enum DiskSpace {
    /// ipatool briefly holds the package twice and validation needs a copy of the largest code file.
    public static func needed(forListedBytes listed: Int64?) -> Int64 {
        let floor: Int64 = 1 << 30
        guard let listed, listed > 0 else { return floor }
        return max(floor, min(listed, 4 << 30) * 5 / 2)
    }

    public static func available(at url: URL = FileManager.default.temporaryDirectory) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    public static func check(listedBytes: Int64?, available: Int64?) throws {
        let required = needed(forListedBytes: listedBytes)
        // An unknown or zero reading is not evidence of a full disk.
        if let available, available > 0, available < required {
            throw AcquisitionError.lowSpace(needed: required)
        }
    }
}
