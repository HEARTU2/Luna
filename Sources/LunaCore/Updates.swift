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

    public func isBatchCandidate(for app: InstalledApp) -> Bool {
        app.bundleID == bundleID && !app.isProtected && app.version == installedVersion &&
            appID > 0 && Storefront(storefront) != nil && supportsBatch == true &&
            CatalogVersionStatus.compareCatalog(installed: app.version, listed: listedVersion) == .newer
    }

    public var id: String { bundleID + " " + installedVersion }
    /// Identifies one announcement, so the same newer version isn't announced twice.
    public var announcementKey: String { bundleID + " " + listedVersion }

    public var storeURL: URL? {
        guard appID > 0, let region = Storefront(storefront) else { return nil }
        return StoreApp.storeURL(id: appID, storefront: region)
    }
}

public struct UpdateReport: Codable, Equatable, Sendable {
    public let checkedAt: Date
    public let storefront: String
    public let updates: [AvailableUpdate]
    public let checked: Int
    public let unknown: Int

    /// A result applies only while the installed copy still has the version that was compared.
    public func update(for app: InstalledApp) -> AvailableUpdate? {
        updates.first { $0.bundleID == app.bundleID && $0.installedVersion == app.version &&
            CatalogVersionStatus.compareCatalog(installed: $0.installedVersion, listed: $0.listedVersion) == .newer }
    }

    /// Reclassify persisted reports created by older comparison rules without changing the store.
    public var usingCurrentComparison: UpdateReport {
        let safe = updates.filter { CatalogVersionStatus.compareCatalog(installed: $0.installedVersion, listed: $0.listedVersion) == .newer }
        return UpdateReport(checkedAt: checkedAt, storefront: storefront, updates: safe,
                            checked: checked, unknown: unknown + updates.count - safe.count)
    }

    /// `applicable` counts the results that still match an installed copy.
    public func summary(applicable: Int) -> String {
        let region = storefront.uppercased()
        var text = switch applicable {
        case 0: "No newer versions apply from the \(region) catalog."
        case 1: "1 app has a newer version in the \(region) catalog."
        default: "\(applicable) apps have newer versions in the \(region) catalog."
        }
        if unknown > 0 { text += " \(unknown) of \(checked) couldn’t be compared." }
        return text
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
        var unknown = 0
        for app in apps {
            guard let matches = byIdentifier[app.bundleID], matches.count == 1, let match = matches.first else {
                unknown += 1
                continue
            }
            switch CatalogVersionStatus.compareCatalog(installed: app.version, listed: match.version) {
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
                                             supportsBatch: availability == .listed || availability == .mobileOnly)
                updates[update.id] = update
            case .unknown: unknown += 1
            case .same, .older: break
            }
        }
        try Task.checkCancellation()
        return UpdateReport(checkedAt: now, storefront: storefront.code,
                            updates: updates.values.sorted { $0.id < $1.id }, checked: apps.count, unknown: unknown)
    }
}
