import Foundation

/// How often Luna looks for newer listings while it is open.
public enum CheckFrequency: String, CaseIterable, Identifiable, Sendable {
    case manual, daily, weekly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual: "Only when I ask"
        case .daily: "Daily"
        case .weekly: "Weekly"
        }
    }

    private var interval: TimeInterval? {
        switch self {
        case .manual: nil
        case .daily: 86_400
        case .weekly: 7 * 86_400
        }
    }

    public func isDue(lastCheck: Date?, now: Date = .now) -> Bool {
        guard let interval else { return false }
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        // A clock that moved backwards shouldn't postpone checks indefinitely.
        return elapsed >= interval || elapsed < 0
    }
}

/// What a newer catalog version means on this Mac. Luna can now prepare any protected-free App Store
/// package itself, so the guidance only describes the listing.
public enum UpdateGuidance: String, Codable, Sendable {
    case appStore, notOfferedForMac, unconfirmed

    public init(_ availability: AppleCatalog.MacAvailability) {
        switch availability {
        case .listed, .nativeMac: self = .appStore
        case .mobileOnly: self = .notOfferedForMac
        case .unknown: self = .unconfirmed
        }
    }

    public var summary: String {
        switch self {
        case .appStore: "A newer version is listed for Mac. Update downloads, prepares and relaunches it."
        case .notOfferedForMac: "Not listed for Mac. Update prepares the iPhone or iPad download for this Mac."
        case .unconfirmed: "Mac availability unconfirmed. Update tries the App Store download first."
        }
    }
}

public struct AvailableUpdate: Codable, Equatable, Identifiable, Sendable {
    public let bundleID: String
    public let appID: Int64
    public let name: String
    public let installedVersion: String
    public let listedVersion: String
    public let storefront: String
    public let guidance: UpdateGuidance
    /// Older cached reports lack this field and must be refreshed before batch review.
    public let supportsBatch: Bool?
    /// How the check knew the listing is newer when the app numbers itself differently from the store.
    public internal(set) var basis: ComparisonBasis? = nil

    public func isBatchCandidate(for app: InstalledApp) -> Bool {
        app.bundleID == bundleID && !app.isProtected && app.version == installedVersion &&
            appID > 0 && Storefront(storefront) != nil && supportsBatch == true && isNewer
    }

    /// Whether this result still says the listing is newer under the rules that produced it.
    var isNewer: Bool {
        switch basis {
        case .storeVersion(let version):
            CatalogVersionStatus.compareCatalog(installed: version, listed: listedVersion) == .newer
        case .releasedAfterInstall: true
        case nil: CatalogVersionStatus.compareCatalog(installed: installedVersion, listed: listedVersion) == .newer
        }
    }

    /// Whether `app` is still the copy this result compared. Apps that number themselves differently
    /// keep the same version after an update, so the store version or install date must match too.
    func stillDescribes(_ app: InstalledApp, checkedAt: Date) -> Bool {
        guard app.bundleID == bundleID, app.version == installedVersion else { return false }
        switch basis {
        case .storeVersion(let version): return app.storeVersion == version
        case .releasedAfterInstall: return app.storeInstallDate.map { $0 <= checkedAt } ?? false
        case nil: return true
        }
    }

    public var id: String { bundleID + " " + installedVersion }
    /// Identifies one announcement, so the same newer version isn't announced twice.
    public var announcementKey: String { bundleID + " " + listedVersion }

    public var storeURL: URL? {
        guard appID > 0, let region = Storefront(storefront) else { return nil }
        return StoreApp.storeURL(id: appID, storefront: region)
    }
}

/// What an update check compared when the app's own version can't be compared with the listing.
public enum ComparisonBasis: Codable, Equatable, Sendable {
    /// The App Store's version of the installed download, recorded when Luna installed it.
    case storeVersion(String)
    /// Luna installed the copy from the App Store, which serves the current version, before the
    /// listing's current version was released.
    case releasedAfterInstall
}

/// Compares an installed copy with its listing, like with like.
///
/// Apps often number their own builds differently from the App Store (Waymo calls itself 2.0.0
/// while the store lists 157), so a plain comparison can't decide. Luna then uses, in order:
/// 1. the store's own version of the download it installed, recorded from the package;
/// 2. for a copy Luna downloaded from the App Store, the listing's release date: released before the
///    install means this copy is current, released after means there's a newer version.
public enum UpdateComparison {
    public static func compare(_ app: InstalledApp, listedVersion: String?, listedReleaseDate: Date?)
        -> (status: CatalogVersionStatus, basis: ComparisonBasis?) {
        if let recorded = app.storeVersion {
            let status = CatalogVersionStatus.compareCatalog(installed: recorded, listed: listedVersion)
            if status != .unknown { return (status, .storeVersion(recorded)) }
        }
        let direct = CatalogVersionStatus.compareCatalog(installed: app.version, listed: listedVersion)
        if direct != .unknown { return (direct, nil) }
        if let installed = app.storeInstallDate, let released = listedReleaseDate {
            return released <= installed ? (.same, nil) : (.newer, .releasedAfterInstall)
        }
        return (.unknown, nil)
    }
}

/// An installed app the update check couldn't compare, and why, so the summary can name it.
public struct UncomparedApp: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable {
        /// The catalog has no listing for the bundle identifier in this storefront.
        case notListed
        /// More than one listing shares the bundle identifier.
        case ambiguous
        /// The installed and listed versions don't follow the same numbering, so neither can be called newer.
        case differentNumbering
    }

    public let name: String
    public let installedVersion: String?
    public let listedVersion: String?
    public let reason: Reason

    public init(name: String, installedVersion: String?, listedVersion: String?, reason: Reason) {
        self.name = name
        self.installedVersion = installedVersion
        self.listedVersion = listedVersion
        self.reason = reason
    }
}

public struct UpdateReport: Codable, Equatable, Sendable {
    public let checkedAt: Date
    public let storefront: String
    public let updates: [AvailableUpdate]
    public let checked: Int
    public let unknown: Int
    /// Reports saved before 1.0.0 have only the count.
    public let uncompared: [UncomparedApp]?

    public init(checkedAt: Date, storefront: String, updates: [AvailableUpdate], checked: Int, unknown: Int,
                uncompared: [UncomparedApp]? = nil) {
        self.checkedAt = checkedAt
        self.storefront = storefront
        self.updates = updates
        self.checked = checked
        self.unknown = unknown
        self.uncompared = uncompared
    }

    /// A result applies only while the installed copy still has the version that was compared.
    public func update(for app: InstalledApp) -> AvailableUpdate? {
        updates.first { $0.stillDescribes(app, checkedAt: checkedAt) && $0.isNewer }
    }

    /// Reclassify persisted reports created by older comparison rules without changing the store.
    public var usingCurrentComparison: UpdateReport {
        let safe = updates.filter(\.isNewer)
        let dropped = updates.filter { !safe.contains($0) }.map {
            UncomparedApp(name: $0.name, installedVersion: $0.installedVersion, listedVersion: $0.listedVersion,
                          reason: .differentNumbering)
        }
        return UpdateReport(checkedAt: checkedAt, storefront: storefront, updates: safe,
                            checked: checked, unknown: unknown + dropped.count,
                            uncompared: uncompared.map { $0 + dropped })
    }

    /// `applicable` counts the results that still match an installed copy.
    public func summary(applicable: Int) -> String {
        let region = storefront.uppercased()
        var text = switch applicable {
        case 0: "No newer versions apply from the \(region) catalog."
        case 1: "1 app has a newer version in the \(region) catalog."
        default: "\(applicable) apps have newer versions in the \(region) catalog."
        }
        if unknown > 0 { text += " " + uncomparedSummary }
        return text
    }

    /// Names the apps that couldn't be compared and why, in plain words.
    var uncomparedSummary: String {
        let region = storefront.uppercased()
        guard let apps = uncompared, apps.count == unknown, let first = apps.first else {
            return unknown == 1 ? "1 of \(checked) apps couldn’t be compared. Check again to see which."
                : "\(unknown) of \(checked) apps couldn’t be compared. Check again to see which."
        }
        if apps.count == 1 {
            switch first.reason {
            case .differentNumbering:
                if let listed = first.listedVersion, let installed = first.installedVersion {
                    return "\(first.name) couldn’t be compared: the App Store lists version \(listed), but this copy says \(installed), and those use different numbering."
                }
                return "\(first.name) couldn’t be compared because its version is missing or unusual."
            case .notListed:
                return "\(first.name) isn’t in the \(region) catalog, so it couldn’t be compared."
            case .ambiguous:
                return "\(first.name) matches more than one App Store listing, so it couldn’t be compared."
            }
        }
        let names = apps.map(\.name)
        let list = names.count <= 3
            ? ListFormatter.localizedString(byJoining: names)
            : names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) others"
        return "\(list) couldn’t be compared. Their App Store versions use different numbering or aren’t listed in the \(region) catalog."
    }
}

public struct UpdateChecker: Sendable {
    private let catalog: AppleCatalog
    private let pause: Duration

    public init(catalog: AppleCatalog = AppleCatalog()) {
        self.init(catalog: catalog, pause: .seconds(4))
    }

    init(catalog: AppleCatalog, pause: Duration) {
        self.catalog = catalog
        self.pause = pause
    }

    public func check(_ apps: [InstalledApp], storefront: Storefront, now: Date = .now) async throws -> UpdateReport {
        let identifiers = Set(apps.map(\.bundleID)).sorted()
        var listings: [StoreApp] = []
        for start in stride(from: 0, to: identifiers.count, by: 10) {
            // Spacing keeps large libraries within the public catalog's rate expectations.
            if start > 0 { try await Task.sleep(for: pause) }
            listings += try await catalog.lookup(
                bundleIDs: Array(identifiers[start..<min(start + 10, identifiers.count)]), storefront: storefront)
        }
        let byIdentifier = Dictionary(grouping: listings, by: \.bundleID)
        var updates: [String: AvailableUpdate] = [:]
        var uncompared: [UncomparedApp] = []
        for app in apps {
            guard let matches = byIdentifier[app.bundleID], matches.count == 1, let match = matches.first else {
                let reason: UncomparedApp.Reason = byIdentifier[app.bundleID] == nil ? .notListed : .ambiguous
                uncompared.append(UncomparedApp(name: app.name, installedVersion: app.version, listedVersion: nil,
                                                reason: reason))
                continue
            }
            let comparison = UpdateComparison.compare(app, listedVersion: match.version,
                                                      listedReleaseDate: match.details.updated)
            switch comparison.status {
            case .newer:
                guard let installed = app.version, let listed = match.version else { continue }
                let availability: AppleCatalog.MacAvailability
                do {
                    availability = try await catalog.macAvailability(for: match)
                } catch {
                    try Task.checkCancellation()
                    availability = .unknown
                }
                let update = AvailableUpdate(bundleID: app.bundleID, appID: match.id, name: app.name,
                                             installedVersion: installed, listedVersion: listed,
                                             storefront: storefront.code, guidance: UpdateGuidance(availability),
                                             supportsBatch: availability == .listed || availability == .mobileOnly,
                                             basis: comparison.basis)
                updates[update.id] = update
            case .unknown:
                uncompared.append(UncomparedApp(name: app.name, installedVersion: app.version,
                                                listedVersion: match.version, reason: .differentNumbering))
            case .same, .older: break
            }
        }
        try Task.checkCancellation()
        return UpdateReport(checkedAt: now, storefront: storefront.code,
                            updates: updates.values.sorted { $0.id < $1.id }, checked: apps.count,
                            unknown: uncompared.count, uncompared: uncompared)
    }
}
