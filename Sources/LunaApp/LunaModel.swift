import AppKit
import SwiftUI
import Foundation
import LunaCore
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class LunaModel {
    enum SearchState {
        case idle, searching
        case results([StoreApp], Storefront)
        case failure(String)
    }

    /// One sheet at a time, so moving between them is predictable.
    enum Sheet: Identifiable {
        case welcome, installation, history, operations, batch, export
        case lunaUpdate(LunaRelease)
        case listing(StoreApp)
        case app(InstalledApp)

        var id: String {
            switch self {
            case .welcome: "welcome"
            case .installation: "installation"
            case .history: "history"
            case .operations: "operations"
            case .batch: "batch"
            case .export: "export"
            case .lunaUpdate(let release): "luna update \(release.tag)"
            case .listing(let app): "listing \(app.id)"
            case .app(let app): "app \(app.id.path)"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case name, recent, storage

        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: "Name"
            case .recent: "Recently Added"
            case .storage: "Bundle Storage"
            }
        }
    }

    var query = "" {
        didSet { if query != oldValue { resetSearch() } }
    }
    private(set) var search: SearchState = .idle
    private(set) var bundleSizes: [URL: Int64] = [:]
    private(set) var measuringStorage = false
    private(set) var apps: [InstalledApp] = []
    private(set) var scanned = false
    private(set) var incompleteInventory = false
    private(set) var report: UpdateReport?
    private(set) var checkingVersions = false
    private(set) var versionError: String?
    private(set) var movingToTrash = false
    private(set) var history: [HistoryEntry] = []
    private(set) var protectedApps = ProtectedApps.saved()
    private(set) var searchFocusRequest = 0
    private(set) var compatibilityNotes: [String: String]
    private(set) var observedLaunches: [URL: InstalledApp] = [:]
    let isFixture: Bool

    enum Appearance: String, CaseIterable, Identifiable {
        case system = "System", light = "Light", dark = "Dark"

        var id: Self { self }
        var macAppearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    var appearance: Appearance {
        didSet {
            NSApp.appearance = appearance.macAppearance
            defaults.set(appearance.rawValue, forKey: Preference.appearance)
        }
    }
    var actionError: String?
    var installedFilter = ""
    var sheet: Sheet? {
        didSet {
            if case .installation = oldValue, sheet?.id != oldValue?.id { installation.close() }
            // Closing the update alert in any way means "later" unless the version was skipped.
            if case .lunaUpdate = oldValue, sheet?.id != oldValue?.id { releases.remindLater() }
        }
    }
    var storefront: Storefront {
        didSet {
            guard storefront != oldValue else { return }
            defaults.set(storefront.code, forKey: Preference.storefront)
            cancelVersionCheck()
            resetSearch()
            lastAttempt = nil
            updateBadge()
        }
    }
    var frequency: CheckFrequency {
        didSet {
            defaults.set(frequency.rawValue, forKey: Preference.frequency)
            lastAttempt = nil
            checkIfDue()
        }
    }
    /// Checks installed apps for newer versions once per launch, after the library is read.
    var checksWhenOpened: Bool {
        didSet { defaults.set(checksWhenOpened, forKey: Preference.checkWhenOpened) }
    }
    @ObservationIgnored private var checkedSinceOpening = false
    var showsDockBadge: Bool {
        didSet {
            defaults.set(showsDockBadge, forKey: "showsAppUpdatesInDock")
            updateBadge()
        }
    }
    let notifications: LunaNotifications
    let releases: ReleaseMonitor
    private(set) var receipts: [OperationReceipt] = []
    private(set) var batchRunning = false
    private(set) var batchStopRequested = false
    private(set) var batchResults: [BatchResult] = []
    private(set) var batchTotal = 0
    private(set) var recoveryConcerns: [RecoveryConcern] = []
    private(set) var reviewedRecovery: Set<UUID> = []
    private var recoveryReady = false
    var hasRecoveryConcerns: Bool { !recoveryConcerns.isEmpty }
    var sort: Sort {
        didSet {
            defaults.set(sort.rawValue, forKey: Preference.sort)
            if sort == .storage { measureLibraryStorage() }
        }
    }

    let installation: InstallationFlow
    let preparation: PreparationModel
    let skipsWelcome: Bool
    @ObservationIgnored private let scanner: InstalledAppScanner
    @ObservationIgnored private let storeReceiver: URL?
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let catalog = AppleCatalog()
    @ObservationIgnored private let historyStore: InstallationHistory
    @ObservationIgnored private let registry: InstallRegistry
    @ObservationIgnored private let notesStore: LocalStore<[String: String]>
    @ObservationIgnored private let recoveryStore: LocalStore<[UUID]>
    @ObservationIgnored private let reportStore: LocalStore<UpdateReport>
    @ObservationIgnored private var activeCatalogQuery: CatalogQuery?
    @ObservationIgnored private var storageTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var versionTask: Task<Void, Never>?
    @ObservationIgnored private var inventoryTask: Task<Void, Never>?
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var waitingPackage: URL?
    /// Whether the launch check of Luna's own tools has ended. A package opened before that waits.
    @ObservationIgnored private var toolsChecked = false
    @ObservationIgnored private var receiptTask: Task<Void, Never>?

    /// A fixture folder confines the inventory, history and preparation to disposable test data.
    init(fixtureDirectory: URL?) {
        isFixture = fixtureDirectory != nil
        // The isolated copy skips onboarding unless a test explicitly asks to see it.
        let fixtureWelcome = Bundle.main.object(forInfoDictionaryKey: "LunaFixtureWelcome") as? Bool == true
        skipsWelcome = fixtureDirectory != nil && !fixtureWelcome
        let appearanceKey = fixtureDirectory == nil ? defaults.string(forKey: Preference.appearance)
            : Bundle.main.object(forInfoDictionaryKey: "LunaFixtureAppearance") as? String
        appearance = appearanceKey.flatMap(Appearance.init) ?? .system
        let support = fixtureDirectory?.appendingPathComponent("Support", isDirectory: true)
            ?? URL.applicationSupportDirectory.appendingPathComponent("Luna", isDirectory: true)
        let protection: @Sendable () -> ProtectedApps = { ProtectedApps.saved() }
        let registry = InstallRegistry(url: support.appendingPathComponent("installs.json"))
        let registered: @Sendable () -> [InstallRegistry.Record] = { registry.records() }
        let applicationRoot = fixtureDirectory?.appendingPathComponent("Applications", isDirectory: true)
        scanner = applicationRoot.map {
            InstalledAppScanner(roots: [$0], protection: protection, registered: registered)
        } ?? InstalledAppScanner(protection: protection, registered: registered)
        self.registry = registry
        storeReceiver = fixtureDirectory?.appendingPathComponent("Luna Handoff Fixture.app", isDirectory: true)
        historyStore = InstallationHistory(url: support.appendingPathComponent("history.json"))
        reportStore = LocalStore(url: support.appendingPathComponent("updates.json"))
        recoveryStore = LocalStore(url: support.appendingPathComponent("recovery-reviewed.json"))
        preparation = PreparationModel(support: support, isFixture: fixtureDirectory != nil)
        notesStore = LocalStore(url: support.appendingPathComponent("compatibility-notes.json"))
        compatibilityNotes = notesStore.load() ?? [:]
        storefront = defaults.string(forKey: Preference.storefront).flatMap(Storefront.init) ?? .system
        frequency = defaults.string(forKey: Preference.frequency).flatMap(CheckFrequency.init) ?? .manual
        checksWhenOpened = defaults.object(forKey: Preference.checkWhenOpened) as? Bool ?? true
        notifications = LunaNotifications(isFixture: fixtureDirectory != nil)
        showsDockBadge = defaults.object(forKey: "showsAppUpdatesInDock") as? Bool ?? true
        releases = LunaReleases.monitor(isFixture: fixtureDirectory != nil)
        sort = defaults.string(forKey: Preference.sort).flatMap(Sort.init) ?? .name
        installation = InstallationFlow(scanner: scanner, registry: registry, preparation: preparation,
                                        storeReceiver: storeReceiver, destinationFolder: applicationRoot)
        report = reportStore.load()
        reviewedRecovery = Set(recoveryStore.load() ?? [])
        history = historyStore.entries()
        // Installs recorded before 1.0.0 learn from the history whether they came from the App Store,
        // so update checks can compare apps whose own numbering differs from the store's.
        try? registry.adoptHistory(history)
        installation.inventoryChanged = { [weak self] in self?.refreshInventory() }
        installation.record = { [weak self] in self?.record($0) }
        installation.startUpdate = { [weak self] in self?.startUpdate($0) }
        installation.operationFinished = { [weak self] in self?.operationFinished($0) }
        releases.onAutomaticRelease = { [weak self] release in
            Task { await self?.announceRelease(release) }
        }
    }

    func start() {
        guard scheduleTask == nil else { return }
        // A package opened at first launch keeps its sheet. The welcome appears on the next launch.
        if sheet == nil, waitingPackage == nil, !skipsWelcome, isFixture || !defaults.bool(forKey: Preference.welcome) { sheet = .welcome }
        if isFixture, UIFixture.simulatesInstall, let app = UIFixture.listings(in: storefront).first {
            installation.simulateInstall(app)
            sheet = .installation
        }
        NSApp.appearance = appearance.macAppearance
        let applicationRoot = isFixture
            ? Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Applications", isDirectory: true)
            : nil
        Task { [weak self] in
            guard let self else { return }
            let operations = self.installation.operationsDirectory
            let folders = applicationRoot.map { [$0] } ?? [URL(fileURLWithPath: "/Applications", isDirectory: true), ApplicationInstall.homeApplications]
            let concerns = await Task.detached(priority: .utility) {
                let result = OperationReconciliation.issues(directory: operations, applicationFolders: folders)
                if applicationRoot == nil { InstallationPackage.removeStale() }
                return result
            }.value
            self.recoveryConcerns = concerns
            self.recoveryReady = true
            self.openWaitingPackage()
            if concerns.contains(where: { $0.receiptID.map { !self.reviewedRecovery.contains($0) } ?? true }) {
                self.actionError = "Luna found recovery evidence that needs review. Open Operation Manager to inspect the records and copies."
            }
            self.refreshReceipts()
            self.refreshInventory()
        }
        releases.checkAtLaunch()
        Task {
            await preparation.setUpIncludedTools()
            await preparation.refreshEnrollment()
            toolsChecked = true
            openWaitingPackage()
            // The repair also waits for the tools, so give it its chance now.
            if scanned { repairConvertedAppsOnce() }
        }
        scheduleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(900))
                self?.checkIfDue()
                self?.releases.checkIfDue()
            }
        }
    }

    func showWelcome() { sheet = .welcome }

    // MARK: Luna updates

    /// Whether the window is free to show something that nobody asked for.
    private var windowIsFree: Bool { sheet == nil && actionError == nil && recoveryReady && waitingPackage == nil }
    var canPresentUpdate: Bool { releases.pending != nil && windowIsFree && !managementBusy }
    var canPresentReleaseNotice: Bool { releases.notice != nil && windowIsFree }

    func presentPendingUpdate() {
        guard canPresentUpdate, let release = releases.pending else { return }
        sheet = .lunaUpdate(release)
    }

    func presentReleaseNotice() {
        guard canPresentReleaseNotice else { return }
        actionError = releases.notice
        releases.clearNotice()
    }

    func finishWelcome() {
        defaults.set(true, forKey: Preference.welcome)
        sheet = nil
    }

    // MARK: Inventory

    func refreshInventory() {
        inventoryTask?.cancel()
        let readInventory = Task.detached(priority: .userInitiated) { [scanner] in scanner.scan() }
        inventoryTask = Task {
            let inventory = await readInventory.value
            guard !Task.isCancelled else { return }
            apps = inventory.apps
            storageTask?.cancel()
            bundleSizes = [:]
            measuringStorage = false
            if sort == .storage { measureLibraryStorage() }
            incompleteInventory = !inventory.inaccessibleFolders.isEmpty
            scanned = true
            openWaitingPackage()
            updateBadge()
            checkWhenOpenedOrIfDue()
            repairConvertedAppsOnce()
            if isFixture, let result = UIFixture.installResult, sheet == nil {
                installation.showFixtureResult(result, app: apps.first { $0.name == "Field Atlas" } ?? apps.first)
                sheet = .installation
            }
        }
    }

    @ObservationIgnored private var repairedThisLaunch = false
    /// A converted app is being replaced by its repaired copy; nothing else may change apps meanwhile.
    private(set) var repairingApps = false
    /// What the launch repair did, shown once the window is free.
    private(set) var repairNotice: String?
    var canPresentRepairNotice: Bool { repairNotice != nil && windowIsFree }

    func presentRepairNotice() {
        guard canPresentRepairNotice else { return }
        actionError = repairNotice
        repairNotice = nil
    }

    /// Apps converted by earlier Luna versions may miss Swift libraries a Mac has only as Catalyst
    /// copies and close at launch. Checks each converted app once per launch and fixes it in place.
    private func repairConvertedAppsOnce() {
        guard !repairedThisLaunch, !isFixture, !managementBusy else { return }
        let candidates = apps.filter { $0.layout == .flat && !$0.isProtected }
        guard !candidates.isEmpty else { return }
        repairedThisLaunch = true
        Task {
            let damaged = await Task.detached(priority: .utility) {
                candidates.filter { CatalystLibraryRepair.needsRepair(app: $0.bundleURL) }
            }.value
            guard !damaged.isEmpty else { return }
            guard !managementBusy else {
                // Something else started meanwhile. Its closing refresh tries again.
                repairedThisLaunch = false
                return
            }
            repairingApps = true
            await repair(damaged)
            repairingApps = false
            refreshInventory()
        }
    }

    private func repair(_ damaged: [InstalledApp]) async {
        var repaired: [String] = []
        var failed: [String] = []
        for app in damaged {
            let result = await Task.detached(priority: .utility) { [scanner, registry] () -> Result<Bool, Error> in
                func checkStillSafe() throws {
                    guard !ProtectedApps.saved().contains(app.bundleID) else { throw IPAError.protectedApp }
                    guard !InstallationFlow.isRunning(bundleID: app.bundleID), scanner.revalidate(app) else {
                        throw ApplicationInstallError.targetRunning
                    }
                }
                return Result {
                    try checkStillSafe()
                    let (_, backup) = try CatalystLibraryRepair.repairInPlace(app: app.bundleURL, beforeSwap: checkStillSafe)
                    guard let backup else { return false }
                    try? registry.transfer(from: backup, to: app.bundleURL, bundleID: app.bundleID)
                    return true
                }
            }.value
            switch result {
            case .success(true):
                repaired.append(app.name)
                record(HistoryEntry(name: app.name, bundleID: app.bundleID, version: app.version, event: .repaired, source: .luna))
            case .success(false): break
            case .failure(ApplicationInstallError.targetRunning), .failure(IPAError.protectedApp):
                break // Open, changed or protected now. The next launch checks it again.
            case .failure: failed.append(app.name)
            }
        }
        var lines: [String] = []
        if !repaired.isEmpty {
            let names = ListFormatter.localizedString(byJoining: repaired)
            lines.append("Luna fixed \(names) so \(repaired.count == 1 ? "it opens" : "they open") on this Mac. "
                + "\(repaired.count == 1 ? "It needed" : "They needed") libraries that macOS keeps for iPhone and iPad apps, or ones this Mac doesn’t have. "
                + "The original \(repaired.count == 1 ? "copy is" : "copies are") kept in ~/Library/Application Support/Luna/Repair Backups.")
        }
        if !failed.isEmpty {
            lines.append("Luna couldn’t repair \(ListFormatter.localizedString(byJoining: failed)); \(failed.count == 1 ? "it was" : "they were") left unchanged. Installing again from Luna applies the fix.")
        }
        if !lines.isEmpty { repairNotice = lines.joined(separator: "\n\n") }
    }

    /// The first library read after launch checks versions when that's turned on; later reads (after
    /// an install, say) only run the schedule.
    private func checkWhenOpenedOrIfDue() {
        if checksWhenOpened, !checkedSinceOpening, !isFixture, !apps.isEmpty {
            checkedSinceOpening = true
            checkVersions(automatic: true)
        } else {
            checkIfDue()
        }
    }

    /// Installed apps in display order, narrowed by the filter.
    var visibleApps: [InstalledApp] {
        let needle = installedFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = needle.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(needle) || $0.bundleID.localizedCaseInsensitiveContains(needle)
        }
        switch sort {
        case .name: return matching
        case .recent: return matching.sorted { $0.added > $1.added }
        case .storage:
            return matching.sorted { bundleSizes[$0.id, default: -1] > bundleSizes[$1.id, default: -1] }
        }
    }

    private func measureLibraryStorage() {
        storageTask?.cancel()
        let installed = apps
        let scanner = self.scanner
        measuringStorage = !installed.isEmpty
        storageTask = Task {
            let sizes: [URL: Int64] = (try? await background {
                try installed.reduce(into: [:]) { sizes, app in
                    try Task.checkCancellation()
                    sizes[app.id] = try scanner.size(of: app)
                }
            }) ?? [:]
            guard !Task.isCancelled else { return }
            bundleSizes = sizes
            measuringStorage = false
        }
    }

    func size(of app: InstalledApp) async -> Int64? {
        (try? await background { [scanner] in try scanner.size(of: app) }) ?? nil
    }

    // MARK: Search

    func submitSearch() {
        do {
            let request = try CatalogQuery(query, storefront: storefront)
            guard activeCatalogQuery != request else { return }
            resetSearch()
            activeCatalogQuery = request
            if isFixture {
                let listings = UIFixture.listings(in: request.storefront)
                let matches = switch request.match {
                case .name(let name): listings.filter { $0.name.localizedCaseInsensitiveContains(name) }
                case .appID(let id): listings.filter { $0.id == id }
                }
                search = .results(matches, request.storefront)
                return
            }
            search = .searching
            AccessibilityNotification.Announcement("Searching the App Store").post()
            searchTask = Task {
                do {
                    let results = try await catalog.find(request)
                    guard !Task.isCancelled else { return }
                    search = .results(results, request.storefront)
                    AccessibilityNotification.Announcement("\(results.count) matching listings").post()
                } catch {
                    guard !Task.isCancelled else { return }
                    activeCatalogQuery = nil
                    search = .failure(error.localizedDescription)
                    AccessibilityNotification.Announcement("App Store search unavailable").post()
                }
                searchTask = nil
            }
        } catch {
            resetSearch()
            search = .failure(error.localizedDescription)
        }
    }

    func resetSearch() {
        searchTask?.cancel()
        searchTask = nil
        activeCatalogQuery = nil
        search = .idle
    }

    func focusSearch() { searchFocusRequest += 1 }

    func availability(of app: StoreApp) async -> AppleCatalog.MacAvailability? {
        if isFixture { return app.id == 102 ? .nativeMac : .listed }
        return try? await catalog.macAvailability(for: app)
    }

    func installedCopy(of app: StoreApp) -> InstalledApp? {
        apps.first { $0.bundleID == app.bundleID }
    }

    // MARK: Installation

    var installationUnavailable: Bool {
        isFixture || batchRunning || movingToTrash || repairingApps || preparation.cannotInstallHere
    }
    /// Why Install and Update are greyed out on a Mac that can't install, for their help tags.
    var installationHelp: String {
        preparation.cannotInstallHere
            ? "Create this Mac’s enrollment in Settings › Installation to install apps."
            : ""
    }
    var managementBusy: Bool { installation.busy || batchRunning || movingToTrash || repairingApps || preparation.busy }

    private var operationsReady: Bool {
        !installationUnavailable && !preparation.busy && scanned && recoveryReady
    }

    private func canBeginInstallation() -> Bool {
        guard operationsReady else {
            actionError = preparation.cannotInstallHere ? installationHelp
                : "Finish the current work before starting an installation."
            return false
        }
        return true
    }

    private func recoveryBlocks(bundleID: String, path: URL? = nil) -> Bool {
        recoveryConcerns.contains { $0.blocks(bundleID: bundleID, path: path) }
    }

    private func allowRecoverySafeChange(bundleID: String, path: URL? = nil) -> Bool {
        guard !recoveryBlocks(bundleID: bundleID, path: path) else {
            actionError = "Review the unresolved record in Operation Manager before changing this app."
            return false
        }
        return true
    }

    func startInstall(_ app: StoreApp?) {
        guard canBeginInstallation() else { return }
        guard let app else {
            chooseIPAFile()
            return
        }
        guard !installation.busy else {
            sheet = .installation
            return
        }
        guard allowRecoverySafeChange(bundleID: app.bundleID) else { return }
        sheet = .installation
        installation.begin(app)
    }

    /// The Update button: downloads the listed version when one is known, otherwise asks for an IPA.
    func startUpdate(_ app: InstalledApp) {
        guard canBeginInstallation() else { return }
        guard !installation.busy else {
            sheet = .installation
            return
        }
        guard allowRecoverySafeChange(bundleID: app.bundleID, path: app.bundleURL) else { return }
        guard !app.isProtected else {
            actionError = IPAError.protectedApp.localizedDescription
            return
        }
        if let update = update(for: app) {
            sheet = .installation
            installation.beginUpdate(of: app, appID: update.appID, storefront: storefront)
        } else {
            updateFromIPA(app)
        }
    }

    func updateFromIPA(_ app: InstalledApp) {
        guard canBeginInstallation(), !installation.busy else { return }
        guard allowRecoverySafeChange(bundleID: app.bundleID, path: app.bundleURL) else { return }
        guard !app.isProtected else {
            actionError = IPAError.protectedApp.localizedDescription
            return
        }
        guard let url = InstallationFlow.pickIPA() else { return }
        sheet = .installation
        installation.importIPA(url, replacing: app)
    }

    /// Handles packages dropped on the window, opened with Luna, or picked from the File menu.
    @discardableResult func openIPA(_ urls: [URL]) -> Bool {
        let packages = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "ipa" }
        guard packages.count == 1, urls.count == 1, let package = packages.first else {
            actionError = "Open one IPA at a time."
            return false
        }
        if !readyForPackages, !isFixture, waitingPackage == nil {
            waitingPackage = package
            return true
        }
        guard canBeginInstallation(), !installation.busy else {
            if actionError == nil { actionError = "Finish or cancel the current installation first." }
            return false
        }
        sheet = .installation
        installation.importIPA(package)
        return true
    }

    private var readyForPackages: Bool { scanned && recoveryReady && toolsChecked }

    /// Opens a package that arrived while Luna was still starting.
    private func openWaitingPackage() {
        guard readyForPackages, let package = waitingPackage else { return }
        waitingPackage = nil
        openIPA([package])
    }

    func chooseIPAFile() {
        guard canBeginInstallation(), !installation.busy, let url = InstallationFlow.pickIPA() else { return }
        sheet = .installation
        installation.importIPA(url)
    }

    // MARK: Updates

    func update(for app: InstalledApp) -> AvailableUpdate? {
        guard !app.isProtected, let report, report.storefront == storefront.code,
              apps.count(where: { $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame }) == 1 else { return nil }
        return report.update(for: app)
    }

    var updatableCount: Int { apps.count { update(for: $0) != nil } }

    /// The report for the selected country, if one exists.
    var currentReport: UpdateReport? {
        report?.storefront == storefront.code ? report?.usingCurrentComparison : nil
    }

    func checkIfDue() {
        guard !isFixture, scanned, !apps.isEmpty, !checkingVersions,
              frequency.isDue(lastCheck: currentReport?.checkedAt),
              lastAttempt.map({ Date.now.timeIntervalSince($0) > 3600 }) ?? true else { return }
        checkVersions(automatic: true)
    }

    func checkVersions(automatic: Bool = false) {
        guard !isFixture, !checkingVersions, !apps.isEmpty, !batchRunning else { return }
        checkingVersions = true
        versionError = nil
        lastAttempt = .now
        let installed = apps
        let region = storefront
        versionTask = Task {
            do {
                let result = try await UpdateChecker(catalog: catalog).check(installed, storefront: region)
                guard !Task.isCancelled else { return }
                report = result
                try? reportStore.save(result)
                updateBadge()
                if automatic { await announce(result) }
            } catch {
                guard !Task.isCancelled else { return }
                versionError = error.localizedDescription
            }
            checkingVersions = false
        }
    }

    private func cancelVersionCheck() {
        versionTask?.cancel()
        checkingVersions = false
        versionError = nil
    }

    private func updateBadge() {
        let count = updatableCount
        guard let tile = NSApp?.dockTile else { return }
        tile.badgeLabel = showsDockBadge && count > 0 ? String(count) : nil
        if isFixture {
            let evidence = Bundle.main.bundleURL.deletingLastPathComponent()
                .appendingPathComponent("Evidence/dock-badge.txt")
            try? Data((tile.badgeLabel ?? "").utf8).write(to: evidence, options: .atomic)
        }
    }

    private func announceRelease(_ release: LunaRelease) async {
        let key = "announcedLunaReleaseTags"
        let announced = defaults.stringArray(forKey: key) ?? []
        guard !announced.contains(release.tag),
              await notifications.announce(.releases, body: "Luna \(versionName(release.tag)) is available. Open Luna to see what changed.")
        else { return }
        defaults.set(Array((announced + [release.tag]).suffix(100)), forKey: key)
    }

    private func announce(_ result: UpdateReport) async {
        let announced = Set(defaults.stringArray(forKey: Preference.announced) ?? [])
        let copies = Dictionary(grouping: apps, by: { $0.bundleID.lowercased() })
        let applicable = apps.compactMap { app in
            guard !app.isProtected, copies[app.bundleID.lowercased()]?.count == 1 else { return nil as AvailableUpdate? }
            return result.update(for: app)
        }
        let fresh = applicable.filter { !announced.contains($0.announcementKey) }
        guard !fresh.isEmpty,
              await notifications.announce(.updates, body: "Open Luna to review \(fresh.count) newer app version\(fresh.count == 1 ? "" : "s").") else { return }
        defaults.set(Array(announced.union(fresh.map(\.announcementKey)).sorted().suffix(500)), forKey: Preference.announced)
    }

    var canStartBatch: Bool {
        operationsReady && !batchRunning && !installation.busy && !checkingVersions && !incompleteInventory &&
            !recoveryConcerns.contains(where: \.blocksAll)
    }

    var batchCandidates: [BatchCandidate] {
        guard !incompleteInventory, let report = currentReport,
              Date.now.timeIntervalSince(report.checkedAt) >= 0,
              Date.now.timeIntervalSince(report.checkedAt) < 24 * 3_600 else { return [] }
        let copies = Dictionary(grouping: apps, by: { $0.bundleID.lowercased() })
        return apps.compactMap { app in
            guard !recoveryBlocks(bundleID: app.bundleID, path: app.bundleURL),
                  let update = report.update(for: app), update.isBatchCandidate(for: app),
                  copies[app.bundleID.lowercased()]?.count == 1,
                  FileManager.default.isWritableFile(atPath: app.bundleURL.deletingLastPathComponent().path),
                  !InstallationFlow.isRunning(bundleID: app.bundleID) else { return nil }
            return BatchCandidate(app: app, update: update)
        }
    }

    func runBatch(_ entries: [BatchCandidate]) {
        guard canStartBatch, !entries.isEmpty else { return }
        var seen = Set<URL>()
        let entries = entries.filter { seen.insert($0.id).inserted }
        let region = storefront
        let eligible = batchCandidates
        batchRunning = true
        batchStopRequested = false
        batchResults = []
        batchTotal = entries.count
        sheet = .operations
        Task {
            for entry in entries {
                batchResults.append(await processBatchEntry(entry, in: eligible, storefront: region))
            }
            batchRunning = false
            installation.close()
            refreshInventory()
            let kind: LunaNotifications.Kind = hasRecoveryConcerns ? .attention :
                batchResults.contains { $0.outcome == .failed } ? .failures : .completed
            await notifications.announce(kind, body: batchSummary)
        }
    }

    private func processBatchEntry(_ entry: BatchCandidate, in eligible: [BatchCandidate],
                                   storefront region: Storefront) async -> BatchResult {
        let app = entry.app
        func result(_ outcome: BatchResult.Outcome, _ detail: String) -> BatchResult {
            BatchResult(id: app.id, name: app.name, outcome: outcome, detail: detail)
        }
        guard !batchStopRequested else { return result(.skipped, "Batch stopped.") }
        guard !recoveryBlocks(bundleID: app.bundleID, path: app.bundleURL) else {
            return result(.skipped, "Recovery evidence prevents changing this copy.")
        }
        guard storefront == region, eligible.contains(entry), !installation.busy, !preparation.busy else {
            return result(.skipped, "Eligibility or setup changed after review.")
        }
        let unchanged = (try? await background { [scanner] in
            scanner.isUniqueCurrentCopy(app, requiringCompleteInventory: true)
        }) == true
        guard !batchStopRequested else { return result(.skipped, "Batch stopped.") }
        guard unchanged, !ProtectedApps.saved().contains(app.bundleID),
              !InstallationFlow.isRunning(bundleID: app.bundleID) else {
            return result(.skipped, "The app is open, protected, changed, or its location is ambiguous.")
        }
        installation.beginUpdate(of: app, appID: entry.update.appID, storefront: region,
                                 reviewedVersion: entry.update.listedVersion)
        await installation.waitForCompletion()
        let receipt = installation.currentReceipt
        if case .installed(let installed) = installation.state {
            return result(.completed, "Verified version \(installed.version ?? entry.update.listedVersion).")
        }
        if receipt?.outcome == "cancelled" { return result(.skipped, "Operation cancelled.") }
        if receipt?.outcome == "setup required" { return result(.skipped, "Setup or account connection is required.") }
        return result(.failed, receipt?.explanation ?? "Luna couldn’t confirm the update.")
    }

    func stopBatch() {
        guard batchRunning else { return }
        batchStopRequested = true
        installation.cancel()
    }

    var batchSummary: String {
        let completed = batchResults.count { $0.outcome == .completed }
        let failed = batchResults.count { $0.outcome == .failed }
        let skipped = batchResults.count { $0.outcome == .skipped }
        return "\(completed) completed · \(failed) failed · \(skipped) skipped"
    }

    func refreshReceipts() {
        receiptTask?.cancel()
        let directory = installation.operationsDirectory
        receiptTask = Task {
            let latest = try? await background { OperationJournal.recent(in: directory) }
            if let latest, !Task.isCancelled { receipts = latest }
        }
    }

    func acknowledgeRecovery(_ receipt: OperationReceipt) {
        guard !managementBusy else { return }
        let changed = reviewedRecovery.union([receipt.id])
        do {
            try recoveryStore.save(changed.sorted { $0.uuidString < $1.uuidString })
            reviewedRecovery = changed
        } catch {
            actionError = "Luna couldn’t save the review acknowledgement."
        }
    }

    func revealRecoveryItem(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func operationFinished(_ receipt: OperationReceipt) {
        refreshReceipts()
        if let concern = RecoveryConcern(receipt: receipt), !recoveryConcerns.contains(where: { $0.id == concern.id }) {
            recoveryConcerns.append(concern)
        }
        guard !batchRunning else { return }
        let kind: LunaNotifications.Kind
        let message: String
        switch receipt.outcome {
        case "cancelled": return
        case "installation confirmed", "replacement confirmed":
            kind = .completed
            message = "Luna verified the installed app bundle."
        case "setup required", "approval needed", "finish in App Store":
            kind = .attention
            message = "Open Luna to continue the operation."
        default:
            kind = receipt.needsInspection ? .attention : .failures
            message = "Open Operation Manager for the result and next steps."
        }
        Task { await notifications.announce(kind, body: message) }
    }

    func exportInstalledApps(as format: InventoryExport, includeNotes: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Luna Installed Apps.\(format.rawValue)"
        panel.allowedContentTypes = [format == .csv ? .commaSeparatedText : .json]
        panel.canCreateDirectories = true
        let inventory = apps
        let notes = includeNotes ? compatibilityNotes : nil
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.sheet = nil
                do {
                    try await background {
                        try format.encode(inventory, notes: notes).write(to: url, options: .atomic)
                    }
                } catch {
                    self?.actionError = "Luna couldn’t write the export. Choose a writable folder and try again."
                }
            }
        }
    }

    // MARK: App actions

    private func confirmUnchanged(_ app: InstalledApp) -> Bool {
        if scanner.revalidate(app) { return true }
        actionError = "The app changed or moved. Review the refreshed list and try again."
        refreshInventory()
        return false
    }

    func compatibilityNote(for app: InstalledApp) -> String {
        compatibilityNotes[app.bundleID.lowercased()] ?? ""
    }

    @discardableResult
    func saveCompatibilityNote(_ note: String, for app: InstalledApp) -> Bool {
        let value = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2_000))
        var updated = compatibilityNotes
        updated[app.bundleID.lowercased()] = value.isEmpty ? nil : value
        do {
            try notesStore.save(updated)
            compatibilityNotes = updated
            return true
        } catch {
            return false
        }
    }

    func launchObserved(_ app: InstalledApp) -> Bool { observedLaunches[app.bundleURL] == app }

    func open(_ app: InstalledApp) {
        guard confirmUnchanged(app) else { return }
        NSWorkspace.shared.openApplication(at: app.bundleURL, configuration: .init()) { running, error in
            Task { @MainActor in
                if error != nil {
                    self.actionError = "macOS couldn’t open \(app.name). Try opening it from Finder to see any macOS message."
                } else if let running, !running.isTerminated,
                          running.bundleURL?.standardizedFileURL == app.bundleURL.standardizedFileURL {
                    self.observedLaunches[app.bundleURL] = app
                }
            }
        }
    }

    func setProtection(_ protected: Bool, for app: InstalledApp) {
        guard !managementBusy else { return }
        protectedApps = ProtectedApps.saved().setting(app.bundleID, protected: protected)
        defaults.set(protectedApps.identifiers, forKey: Preference.protectedApps)
        refreshInventory()
    }

    func reveal(_ app: InstalledApp) {
        guard confirmUnchanged(app) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([app.bundleURL])
    }

    func showInStore(_ url: URL) {
        let workspace = NSWorkspace.shared
        guard let receiver = storeReceiver ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.AppStore") else {
            actionError = "The App Store application could not be found."
            return
        }
        workspace.open([url], withApplicationAt: receiver, configuration: .init()) { _, error in
            if error != nil {
                Task { @MainActor in self.actionError = "macOS couldn’t open this listing in the App Store." }
            }
        }
    }

    func trash(_ app: InstalledApp) {
        guard app.canMoveToTrash, !managementBusy else { return }
        movingToTrash = true
        let move = Task.detached(priority: .userInitiated) { [scanner, registry] () -> String? in
            guard scanner.revalidate(app) else {
                return "The app changed or moved. Review the refreshed list and try again."
            }
            do {
                try FileManager.default.trashItem(at: app.bundleURL, resultingItemURL: nil)
            } catch {
                return "macOS couldn’t move \(app.name) to Trash."
            }
            try? registry.remove(path: app.bundleURL)
            return nil
        }
        Task {
            let failure = await move.value
            if let failure {
                actionError = failure
            } else {
                record(HistoryEntry(name: app.name, bundleID: app.bundleID, version: app.version,
                                    event: .movedToTrash, source: .luna))
            }
            movingToTrash = false
            refreshInventory()
        }
    }

    // MARK: History

    /// Re-runs the one path from a history entry, or updates the installed copy if one exists.
    func reinstall(_ entry: HistoryEntry) async {
        guard canBeginInstallation(), !installation.busy else { return }
        if let installed = apps.first(where: { $0.bundleID == entry.bundleID }) {
            startUpdate(installed)
            return
        }
        do {
            let matches = try await catalog.lookup(bundleIDs: [entry.bundleID], storefront: storefront)
            guard matches.count == 1, let app = matches.first else {
                actionError = "Apple didn’t return one listing for \(entry.name). Search for it instead."
                return
            }
            startInstall(app)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func record(_ entry: HistoryEntry) {
        do {
            try historyStore.record(entry)
            history = historyStore.entries()
        } catch {
            actionError = "Luna couldn’t save its installation history."
        }
    }

    func clearHistory() {
        do {
            try historyStore.clear()
            history = []
        } catch {
            actionError = "Luna couldn’t clear its installation history."
        }
    }
}
