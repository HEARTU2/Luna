import Darwin
import Foundation

/// A small private JSON file. Luna keeps its history and last update result on this Mac only.
public struct LocalStore<Value: Codable>: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// Returns nil when nothing is saved. An unreadable file is set aside, never silently overwritten.
    public func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let value = try? decoder.decode(Value.self, from: data) { return value }
        let aside = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    public func save(_ value: Value) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func remove() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public enum Event: String, Codable, Sendable {
        case sentToInstaller, installed, updated, unconfirmed, blocked, movedToTrash, repaired

        public var title: String {
            switch self {
            case .sentToInstaller: "Sent to Apple’s installer"
            case .installed: "Installed"
            case .updated: "Updated"
            case .unconfirmed: "Installation not confirmed"
            case .blocked: "Blocked"
            case .movedToTrash: "Moved to Trash"
            case .repaired: "Repaired to open on this Mac"
            }
        }
    }

    public enum Source: String, Codable, Sendable {
        case appStore, appleDownload, authorizedIPA, luna

        public var title: String {
            switch self {
            case .appStore: "App Store"
            case .appleDownload: "App Store download"
            case .authorizedIPA: "IPA file"
            case .luna: "Luna"
            }
        }
    }

    public let id: UUID
    public let date: Date
    public let name: String
    public let bundleID: String
    public let version: String?
    public let event: Event
    public let source: Source

    public init(name: String, bundleID: String, version: String?, event: Event, source: Source, date: Date = .now) {
        id = UUID()
        self.date = date
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.event = event
        self.source = source
    }
}

/// Newest first. It records app names and versions, never account details or file paths.
public struct InstallationHistory: Sendable {
    public static let limit = 500
    private let store: LocalStore<[HistoryEntry]>

    public init(url: URL) { store = LocalStore(url: url) }

    public func entries() -> [HistoryEntry] { store.load() ?? [] }

    public func record(_ entry: HistoryEntry) throws {
        try store.save(Array(([entry] + entries()).prefix(Self.limit)))
    }

    public func clear() throws { try store.remove() }
}

/// Apps Luna itself installed. Converted apps advertise `MacOSX` in their platform list, so this is
/// how the inventory recognises them without writing into a signed bundle.
public struct InstallRegistry: Sendable {
    struct BundleIdentity: Codable, Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let createdSeconds: Int
        let createdNanoseconds: Int

        init(_ entry: stat) {
            device = entry.st_dev
            inode = entry.st_ino
            createdSeconds = entry.st_birthtimespec.tv_sec
            createdNanoseconds = entry.st_birthtimespec.tv_nsec
        }

        init?(_ url: URL) {
            var entry = stat()
            guard lstat(url.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFDIR else { return nil }
            self.init(entry)
        }
    }

    public struct Record: Codable, Equatable, Sendable {
        public let path: String
        public let bundleID: String
        public let date: Date
        let identity: BundleIdentity?
        /// Whether Luna downloaded this copy from the App Store, which always serves the current version.
        /// Records from before 1.0.0 don't say; `adoptingHistory` fills it in from the install history.
        public internal(set) var fromAppStore: Bool?
        /// The App Store's own version of the installed download, when the package carried it.
        public internal(set) var storeVersion: String?

        public init(path: String, bundleID: String, date: Date = .now, fromAppStore: Bool? = nil,
                    storeVersion: String? = nil) {
            self.init(path: path, bundleID: bundleID, date: date, identity: nil,
                      fromAppStore: fromAppStore, storeVersion: storeVersion)
        }

        init(path: String, bundleID: String, date: Date = .now, identity: BundleIdentity?,
             fromAppStore: Bool? = nil, storeVersion: String? = nil) {
            self.path = path
            self.bundleID = bundleID
            self.date = date
            self.identity = identity
            self.fromAppStore = fromAppStore
            self.storeVersion = storeVersion
        }

        func matches(bundleID: String, url: URL, entry: stat) -> Bool {
            guard self.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame else { return false }
            if let identity { return identity == BundleIdentity(entry) }
            // Earlier records did not include a file identity.
            return path == url.standardizedFileURL.path
        }
    }

    private let store: LocalStore<[Record]>

    public init(url: URL) { store = LocalStore(url: url) }

    public func records() -> [Record] { store.load() ?? [] }

    public func add(path: URL, bundleID: String, retaining priorCopy: URL? = nil, fromAppStore: Bool? = nil,
                    storeVersion: String? = nil) throws {
        let value = path.standardizedFileURL.path
        guard let identity = BundleIdentity(path) else { throw CocoaError(.fileReadNoSuchFile) }
        var kept = records().filter { existing in
            if let saved = existing.identity { return saved != identity }
            return existing.path != value && FileManager.default.fileExists(atPath: existing.path)
        }
        // After an authorized replacement, remember the file identity of the displaced copy.
        // A manual restore by moving that copy back remains visible without trusting the path.
        if let priorCopy, let previous = BundleIdentity(priorCopy), previous != identity,
           !kept.contains(where: { $0.identity == previous &&
               $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }) {
            // Its source is unknown and it isn't the current download, so it never counts as one.
            kept.append(Record(path: value, bundleID: bundleID, identity: previous, fromAppStore: false))
        }
        try store.save(kept + [Record(path: value, bundleID: bundleID, identity: identity,
                                      fromAppStore: fromAppStore, storeVersion: storeVersion)])
    }

    /// Older records don't say whether the copy came from the App Store. The install history does:
    /// a record whose bundle has an App Store download logged within five minutes of it came from the
    /// store. Records the history doesn't explain stay unknown.
    public func adoptHistory(_ entries: [HistoryEntry]) throws {
        let saved = records()
        let updated = saved.enumerated().map { index, record -> Record in
            guard record.fromAppStore == nil else { return record }
            // Before 1.0.0 an update also saved a record for the copy it displaced, just ahead of the new
            // copy's and within the same moment. That one isn't the download, so leave it unknown.
            let displaced = saved[(index + 1)...].contains {
                $0.bundleID.caseInsensitiveCompare(record.bundleID) == .orderedSame && $0.date >= record.date &&
                    $0.date.timeIntervalSince(record.date) < 300
            }
            if displaced { return record }
            var record = record
            let downloads = entries.filter {
                $0.bundleID.caseInsensitiveCompare(record.bundleID) == .orderedSame &&
                    ($0.event == .installed || $0.event == .updated) && abs($0.date.timeIntervalSince(record.date)) < 300
            }
            if downloads.contains(where: { $0.source == .appleDownload }) { record.fromAppStore = true }
            else if downloads.contains(where: { $0.source == .authorizedIPA }) { record.fromAppStore = false }
            return record
        }
        if updated != saved { try store.save(updated) }
    }

    /// Gives a repaired copy the record of the original it replaced, so the app keeps its install date,
    /// source and App Store version. The repaired bundle is a new file and wouldn't match otherwise.
    public func transfer(from original: URL, to replacement: URL, bundleID: String) throws {
        guard let identity = BundleIdentity(replacement) else { throw CocoaError(.fileReadNoSuchFile) }
        let path = replacement.standardizedFileURL.path
        let previous = BundleIdentity(original)
        var all = records()
        func isSameApp(_ record: Record) -> Bool { record.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
        // A backup on another disk is a copy with its own identity, so the newest record for the path decides.
        guard let index = all.lastIndex(where: { isSameApp($0) && $0.identity != nil && $0.identity == previous })
            ?? all.indices.filter({ isSameApp(all[$0]) && all[$0].path == path }).max(by: { all[$0].date < all[$1].date })
        else { return }
        let record = all[index]
        all[index] = Record(path: path, bundleID: record.bundleID, date: record.date, identity: identity,
                            fromAppStore: record.fromAppStore, storeVersion: record.storeVersion)
        try store.save(all)
    }

    public func remove(path: URL) throws {
        let value = path.standardizedFileURL.path
        let kept = (store.load() ?? []).filter { $0.path != value }
        try store.save(kept)
    }
}
