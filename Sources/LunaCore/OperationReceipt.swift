import Darwin
import Foundation

/// A private, per-operation record. Paths identify recovery copies; no account material is stored.
public struct OperationReceipt: Codable, Sendable {
    public let id: UUID
    public let type: String
    public var bundleID: String
    public var name: String
    public let previousPath: String?
    public let previousVersion: String?
    public let previousBuild: String?
    public var expectedVersion: String
    public var expectedBuild: String
    public var destination: String?
    public var backup: String?
    public var stage: String
    public var verification: String
    public var cleanup: String
    public var recovery: String
    public var outcome: String
    public var startedAt: Date?
    public var finishedAt: Date?
    public var source: HistoryEntry.Source?
    public var explanation: String?

    /// The operation ended before anything in an Applications folder moved.
    static let stoppedStage = "stopped before installation"
    /// Placement failed and the previous copy was moved back and identified.
    static let restoredStage = "previous copy restored"

    /// Luna records the destination before it first writes to an Applications folder. An unfinished
    /// operation without one stopped while it was still working on temporary files.
    public var interruptedBeforePlacement: Bool {
        destination == nil && backup == nil && outcome == "in progress"
    }

    /// The record to close an operation with, and whether an Applications folder may have changed.
    /// If placement began and the saved record can't be read, assume it did and ask for inspection.
    public static func closing(saved: OperationReceipt?, current: OperationReceipt,
                               placementStarted: Bool) -> (receipt: OperationReceipt, reachedApplications: Bool) {
        var receipt = saved ?? current
        guard placementStarted else { return (receipt, false) }
        if saved == nil {
            receipt.stage = "record unreadable"
            receipt.outcome = "recovery required"
        }
        return (receipt, saved == nil || (receipt.destination != nil && receipt.stage != stoppedStage))
    }

    public var needsInspection: Bool {
        if interruptedBeforePlacement { return false }
        return switch (stage, outcome) {
        case ("confirmed", "installation confirmed"), ("confirmed", "replacement confirmed"),
             (Self.stoppedStage, "cancelled"), (Self.stoppedStage, "failed"), (Self.stoppedStage, "setup required"),
             (Self.stoppedStage, "approval needed"),
             (Self.restoredStage, "failed"), ("App Store handoff", "finish in App Store"):
            false
        default:
            true
        }
    }

    public init(bundleID: String, name: String, previous: InstalledApp?, version: String, build: String) {
        id = UUID(); type = previous == nil ? "install" : "replacement"
        self.bundleID = bundleID; self.name = name
        previousPath = previous?.bundleURL.path; previousVersion = previous?.version; previousBuild = previous?.build
        expectedVersion = version; expectedBuild = build
        stage = "prepared"; verification = "pending"; cleanup = "pending"
        recovery = "not assessed"; outcome = "in progress"
    }
}

public struct OperationJournal: Sendable {
    public let url: URL
    private let write: @Sendable (OperationReceipt, URL) throws -> Void

    public init(directory: URL, id: UUID) {
        self.init(directory: directory, id: id, write: Self.writeDurably)
    }

    /// Tests replace the writer to reproduce a failure at a particular point in a transaction.
    init(directory: URL, id: UUID, write: @escaping @Sendable (OperationReceipt, URL) throws -> Void) {
        url = directory.appendingPathComponent(id.uuidString + ".json")
        self.write = write
    }

    private static func writeDurably(_ receipt: OperationReceipt, _ url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw ReceiptWriteError.posix(errno) }
        defer { close(directory) }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(receipt)
        guard data.count <= 64 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        let pending = ".receipt-" + UUID().uuidString
        let descriptor = openat(directory, pending, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw ReceiptWriteError.posix(errno) }
        defer {
            close(descriptor)
            unlinkat(directory, pending, 0)
        }
        try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).write(contentsOf: data)
        if fcntl(descriptor, F_FULLFSYNC) != 0 {
            let error = errno
            guard [EINVAL, ENOTSUP, ENOTTY].contains(error) else { throw ReceiptWriteError.posix(error) }
            guard fsync(descriptor) == 0 else { throw ReceiptWriteError.posix(errno) }
        }
        guard renameat(directory, pending, directory, url.lastPathComponent) == 0 else {
            throw ReceiptWriteError.posix(errno)
        }
        if fsync(directory) != 0 {
            let error = errno
            guard [EINVAL, ENOTSUP].contains(error) else { throw ReceiptWriteError.posix(error) }
        }
    }

    private enum ReceiptWriteError: Error { case posix(Int32) }

    public func save(_ receipt: OperationReceipt) throws { try write(receipt, url) }
    public func load() -> OperationReceipt? { Self.read(url) }

    public static func recent(in directory: URL) -> [OperationReceipt] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                         includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { left, right in
            let date: (URL) -> Date = { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
            return date(left) > date(right)
        }.prefix(100).compactMap(read)
    }

    fileprivate static func read(_ url: URL) -> OperationReceipt? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink == false, let size = values.fileSize,
              size > 0, size <= 64 * 1024, let data = try? Data(contentsOf: url), data.count <= 64 * 1024 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let receipt = try? decoder.decode(OperationReceipt.self, from: data),
              url.deletingPathExtension().lastPathComponent == receipt.id.uuidString else { return nil }
        return receipt
    }
}

public struct RecoveryConcern: Identifiable, Sendable {
    public let id: String
    public let receiptID: UUID?
    public let bundleID: String?
    public let affectedPaths: [String]
    public let message: String
    public let revealURL: URL?

    public var blocksAll: Bool { bundleID == nil }

    public func blocks(bundleID: String, path: URL? = nil) -> Bool {
        guard let known = self.bundleID else { return true }
        if known.caseInsensitiveCompare(bundleID) == .orderedSame { return true }
        return path.map { affectedPaths.contains($0.standardizedFileURL.path) } ?? false
    }

    public init?(receipt: OperationReceipt) {
        guard receipt.needsInspection else { return nil }
        let paths = [receipt.previousPath, receipt.destination].compactMap { $0 }
        id = receipt.id.uuidString
        receiptID = receipt.id
        bundleID = !paths.isEmpty && paths.allSatisfy({ $0.hasPrefix("/") }) &&
            isBundleIdentifier(receipt.bundleID) ? receipt.bundleID : nil
        affectedPaths = paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        revealURL = receipt.backup.map { URL(fileURLWithPath: $0) }
        func describe(_ path: String?, absent: String) -> String {
            guard let path else { return absent }
            return "\(path) (\(FileManager.default.fileExists(atPath: path) ? "present" : "not found"))"
        }
        let destination = describe(receipt.destination, absent: "not recorded")
        let backup = describe(receipt.backup, absent: "none recorded")
        message = "\(receipt.name): \(receipt.stage). Destination: \(destination). Backup: \(backup). Inspect both before making changes."
    }

    init(message: String, url: URL) {
        id = url.standardizedFileURL.path
        receiptID = nil
        bundleID = nil
        affectedPaths = []
        self.message = message
        revealURL = url
    }
}

/// Read-only startup inspection. It never moves, deletes, or declares a bundle verified.
public enum OperationReconciliation {
    public static func concerns(directory: URL, applicationFolders: [URL]) -> [String] {
        issues(directory: directory, applicationFolders: applicationFolders).map(\.message)
    }

    public static func issues(directory: URL, applicationFolders: [URL]) -> [RecoveryConcern] {
        let manager = FileManager.default
        var concerns: [RecoveryConcern] = []
        var recordedBackups = Set<String>()
        if manager.fileExists(atPath: directory.path) {
            do {
                for url in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    where url.pathExtension == "json" {
                    guard let receipt = OperationJournal.read(url) else {
                        concerns.append(.init(message: "An unreadable operation record needs inspection: \(url.path)", url: url))
                        continue
                    }
                    if let backup = receipt.backup { recordedBackups.insert(URL(fileURLWithPath: backup).standardizedFileURL.path) }
                    if let concern = RecoveryConcern(receipt: receipt) { concerns.append(concern) }
                }
            } catch {
                concerns.append(.init(message: "Luna could not read operation records at \(directory.path). Inspect them before changing installed apps.", url: directory))
            }
        }
        for folder in applicationFolders {
            guard let entries = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            for url in entries where url.lastPathComponent.hasPrefix(".luna-old-") || url.lastPathComponent.hasPrefix(".luna-new-") {
                if !recordedBackups.contains(url.standardizedFileURL.path) {
                    concerns.append(.init(message: "Unmatched recovery artifact: \(url.path). Leave it in place until inspected.", url: url))
                }
            }
            // A repair that was cut short between its two moves: the original is in the backup folder and
            // the repaired copy still has its temporary name. With the app in place the copy is only a leftover.
            for url in entries {
                guard let name = CatalystLibraryRepair.repairedName(url.lastPathComponent),
                      !manager.fileExists(atPath: folder.appendingPathComponent(name).path) else { continue }
                concerns.append(.init(message: "A repair of \(name) was interrupted. The original is in \(CatalystLibraryRepair.backupFolder.path) and the repaired copy is \(url.path). Move one of them back to \(folder.path) as \(name).", url: url))
            }
        }
        return concerns.sorted { $0.message < $1.message }
    }
}
