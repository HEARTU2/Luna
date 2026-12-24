import AppKit
import CryptoKit
import Foundation
import LunaCore
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class InstallationFlow {
    enum State {
        case idle
        case preparing(String)
        case needsSetup
        /// Waiting for a yes before Luna adds the named free app to the account.
        case confirmAdd(String)
        case downloading(String)
        case reading
        case decrypting
        case converting
        case installing
        case opening
        case installed(InstalledApp)
        case appStore
        case message(Failure)
    }

    struct Failure {
        let message: String
        let canRetry: Bool
        let storeURL: URL?
        let retry: (() -> Void)?
        var diagnostic: String? = nil
    }

    private enum Origin {
        case store(StoreApp, appID: Int64)
        case local(URL)
    }

    private(set) var state: State = .idle {
        didSet {
            if stageKey(state) != stageKey(oldValue) { stageStarted = .now }
            saveProgress()
        }
    }
    /// When the current step began, for the elapsed time under the progress bar.
    private(set) var stageStarted = Date.now
    /// The App Store's listed size of the package being downloaded, when known.
    private(set) var expectedBytes: Int64?
    private(set) var currentReceipt: OperationReceipt?
    private(set) var cancellationRequested = false
    private(set) var placementStarted = false
    @ObservationIgnored private var journal: OperationJournal?
    @ObservationIgnored private var reviewedVersion: String?
    @ObservationIgnored var operationFinished: @MainActor (OperationReceipt) -> Void = { _ in }
    private(set) var selected: StoreApp?
    private(set) var replacing: InstalledApp?
    private(set) var appStoreApp: StoreApp?
    private(set) var appStoreFinished = false
    private(set) var downloadedBytes: Int64 = 0
    @ObservationIgnored var inventoryChanged: @MainActor () -> Void = {}
    @ObservationIgnored var record: @MainActor (HistoryEntry) -> Void = { _ in }
    @ObservationIgnored var startUpdate: @MainActor (InstalledApp) -> Void = { _ in }

    private let scanner: InstalledAppScanner
    private let registry: InstallRegistry
    private let preparation: PreparationModel
    private let destinationFolder: URL?
    var operationsDirectory: URL {
        preparation.paths.root.appendingPathComponent("Operations", isDirectory: true)
    }
    private let catalog = AppleCatalog()
    private let workspace = NSWorkspace.shared
    private let storeReceiver: URL?
    private var operation: Task<Void, Never>?
    private var origin: Origin?
    private var package: InstallationPackage?

    init(scanner: InstalledAppScanner, registry: InstallRegistry, preparation: PreparationModel,
         storeReceiver: URL?, destinationFolder: URL? = nil) {
        self.scanner = scanner
        self.registry = registry
        self.preparation = preparation
        self.storeReceiver = storeReceiver
        self.destinationFolder = destinationFolder
    }

    var busy: Bool { operation != nil }

    /// The whole operation's progress from 0 to 1, or nil when the current step can't be measured.
    /// For a download, the download is most of the time; the steps after it each start at a fixed
    /// point, so the bar always moves forward and only within a download does it move smoothly.
    var progressFraction: Double? {
        let downloads = isStoreOperation
        let start: Double
        switch state {
        case .downloading:
            guard let fraction = ByteProgress(received: downloadedBytes, expected: expectedBytes).fraction else { return nil }
            return 0.7 * fraction
        case .reading: start = downloads ? 0.70 : 0.0
        case .decrypting: start = downloads ? 0.74 : 0.10
        case .converting: start = downloads ? 0.82 : 0.35
        case .installing: start = downloads ? 0.92 : 0.75
        case .opening: start = downloads ? 0.97 : 0.92
        default: return nil
        }
        return start
    }

    /// "12 MB of 340 MB" while downloading.
    var transferDetail: String? {
        guard case .downloading = state, downloadedBytes > 0 else { return nil }
        return ByteProgress(received: downloadedBytes, expected: expectedBytes).description
    }

    private var isStoreOperation: Bool {
        if case .store = origin { return true }
        return false
    }

    private func stageKey(_ state: State) -> String {
        switch state {
        case .preparing(let text): "preparing:\(text)"
        case .downloading: "downloading"
        default: String(describing: state).components(separatedBy: "(").first ?? ""
        }
    }
    var title: String {
        if case .confirmAdd(let name) = state { return "Add \(name) to your Apple Account?" }
        if let replacing { return "Update \(replacing.name)" }
        return selected.map { "Install \($0.name)" } ?? "Install an IPA"
    }
    var blockedBySetup: Bool { if case .needsSetup = state { return true }; return false }
    var blocksQuit: Bool { busy && !blockedBySetup }
    var canCancel: Bool { busy && !placementStarted && !cancellationRequested }
    var hasOperation: Bool {
        if case .idle = state { return false }
        return true
    }

    var stageTitle: String {
        if cancellationRequested && busy { return "Stopping…" }
        switch state {
        case .idle: return "Ready"
        case .preparing(let step): return step
        case .needsSetup: return "Setup required"
        case .confirmAdd: return "Waiting for your answer"
        case .downloading: return "Downloading from Apple"
        case .reading: return "Validating package"
        case .decrypting, .converting: return "Preparing app"
        case .installing: return "Verifying and placing app"
        case .opening: return "Opening app"
        case .installed: return "Installed copy verified"
        case .appStore: return "Finish in the App Store"
        case .message(let failure): return failure.message
        }
    }

    func begin(_ app: StoreApp) {
        guard !busy else { return }
        reset()
        selected = app
        origin = .store(app, appID: app.id)
        // Say so before downloading when the listing already shows the app needs a newer macOS.
        do {
            try MacCompatibility.check(minimumIOS: app.details.minimumOS, appName: app.name)
        } catch {
            state = .message(Failure(message: error.localizedDescription, canRetry: false, storeURL: nil, retry: nil))
            return
        }
        start()
    }

    func beginUpdate(of app: InstalledApp, appID: Int64, storefront: Storefront, reviewedVersion: String? = nil) {
        guard !busy else { return }
        reset()
        replacing = app
        self.reviewedVersion = reviewedVersion
        origin = .store(StoreApp(id: appID, bundleID: app.bundleID, name: app.name,
                                 developer: nil, version: nil, storefront: storefront),
                        appID: appID)
        start()
    }

    /// Opens a package dropped on Luna, chosen from the menu or opened with the app.
    func importIPA(_ url: URL, replacing target: InstalledApp? = nil) {
        guard !busy else { return }
        reset()
        replacing = target
        origin = .local(url)
        start()
    }

    /// The preview's result screens, for screenshots: nothing is downloaded or installed.
    func showFixtureResult(_ kind: String, app: InstalledApp?) {
        guard preparation.isFixture, !busy else { return }
        reset()
        selected = UIFixture.listings(in: .us).first
        switch kind {
        case "launchProblem", "needsICloud":
            guard let app else { return }
            state = .installed(app)
            launchProblem = kind == "needsICloud" ? UIFixture.iCloudProblem : UIFixture.launchProblem
        case "needsNewerMacOS":
            let error = MacCompatibilityError.needsNewerMacOS(app: "Field Atlas", minimumIOS: "26.0",
                                                              required: 26, current: 15)
            state = .message(Failure(message: error.localizedDescription, canRetry: false, storeURL: nil, retry: nil))
        default: break
        }
    }

    /// The preview's progress demonstration: the same states and progress as a store install, timed
    /// by the clock. Nothing is downloaded or installed; it ends on an explanation.
    func simulateInstall(_ app: StoreApp) {
        guard preparation.isFixture, !busy else { return }
        reset()
        selected = app
        origin = .store(app, appID: app.id)
        expectedBytes = app.details.listedBytes ?? 18_473_000
        operation = Task {
            defer { operation = nil }
            let total = expectedBytes ?? 0
            state = .downloading(app.name)
            for step in 1...40 {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                downloadedBytes = total * Int64(step) / 40
            }
            for next in [State.reading, .decrypting, .converting, .installing, .opening] {
                state = next
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
            }
            state = .message(Failure(message: "This preview only simulates installing \(app.name). Nothing was downloaded or installed.",
                                     canRetry: false, storeURL: nil, retry: nil))
        }
    }

    static func pickIPA() -> URL? {
        let panel = NSOpenPanel()
        if let type = UTType(filenameExtension: "ipa") { panel.allowedContentTypes = [type] }
        panel.message = "Choose an IPA file."
        panel.prompt = "Install"
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func start() {
        guard let origin, !preparation.isFixture else { return }
        placementStarted = false
        cancellationRequested = false
        let name: String
        let bundleID: String
        let source: HistoryEntry.Source
        switch origin {
        case .store(let app, _):
            name = app.name
            bundleID = app.bundleID
            source = .appleDownload
        case .local:
            name = replacing?.name ?? "Selected IPA"
            bundleID = replacing?.bundleID ?? ""
            source = .authorizedIPA
        }
        var receipt = OperationReceipt(bundleID: bundleID, name: name, previous: replacing,
                                       version: reviewedVersion ?? "", build: "")
        receipt.startedAt = .now
        receipt.source = source
        let journal = OperationJournal(directory: operationsDirectory, id: receipt.id)
        self.journal = journal
        currentReceipt = receipt
        run {
            try journal.save(receipt)
            self.state = .preparing("Checking Luna’s setup")
            do {
                try await self.ensurePrepared()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                self.state = .needsSetup
                self.preparation.error = error.localizedDescription
                return
            }
            try Task.checkCancellation()
            switch origin {
            case .store(let app, _): try await self.runStore(app)
            case .local(let url): try await self.runLocal(url)
            }
        }
    }

    private func ensurePrepared() async throws {
        await preparation.prepare(downloadMissing: reviewedVersion == nil)
        try Task.checkCancellation()
        guard preparation.tools[.ipatool]?.isReady == true, preparation.tools[.unfairplay]?.isReady == true else {
            throw PreparationError.components
        }
        guard preparation.account == .signedIn else { throw PreparationError.needsAccount }
        guard preparation.enrollment.isReady || preparation.modelCount > 0 else {
            throw PreparationError.needsEnrollment
        }
    }

    /// The install sheet's setup state resumes the original request once everything is ready.
    func resume() {
        guard !busy, blockedBySetup, preparation.isReady else { return }
        start()
    }

    /// Remembers the yes and starts the request again, which now adds the app.
    func addApp() {
        guard !busy, case .confirmAdd = state else { return }
        AddAppApproval().remember()
        start()
    }

    private func runStore(_ app: StoreApp) async throws {
        guard let origin, case .store(_, let appID) = origin else { return }
        // An update starts from the installed app, without the store's listing; ask for its size so
        // the download can show a percentage. Without an answer the bar runs indeterminate.
        var listed = selected?.details.listedBytes
        if listed == nil {
            listed = try? await catalog.lookup(bundleIDs: [app.bundleID], storefront: app.storefront)
                .first(where: { $0.bundleID == app.bundleID })?.details.listedBytes
        }
        expectedBytes = listed
        try DiskSpace.check(listedBytes: listed, available: DiskSpace.available())
        let package = try InstallationPackage()
        self.package = package
        var keep = false
        defer { if !keep { package.remove() } }
        state = .downloading(app.name)
        guard let provider = preparation.ipatool else { throw AcquisitionError.missingHelper }
        do {
            guard try await download(appID: appID, bundleID: app.bundleID, provider: provider, to: package.url,
                                     name: app.name, storefront: app.storefront) else { return }
        } catch AcquisitionError.appUnavailable where reviewedVersion == nil {
            try await appStoreFallback(app)
            return
        } catch AcquisitionError.signIn {
            state = .needsSetup
            preparation.error = AcquisitionError.signIn.localizedDescription
            return
        }
        try await prepare(package, source: .appleMobileDownload)
        keep = true
    }

    /// A missing license is obtained for a free app, then the download is retried once. A paid app is
    /// left to the App Store unless the account already owns it. Returns false, with nothing added or
    /// downloaded, when the person has to be asked first.
    private func download(appID: Int64, bundleID: String, provider: AppleAcquisition,
                          to destination: URL, name: String, storefront: Storefront) async throws -> Bool {
        let operationID = currentReceipt?.id
        func attempt() async throws {
            try await background {
                try provider.download(appID: appID, bundleID: bundleID, to: destination, preferPad: true) { size in
                    Task { @MainActor [weak self] in
                        guard let self, currentReceipt?.id == operationID, case .downloading = state else { return }
                        downloadedBytes = max(downloadedBytes, size)
                    }
                }
            }
        }
        do {
            try await attempt()
        } catch AcquisitionError.license where reviewedVersion == nil {
            state = .preparing("Apple has no license. Luna is checking whether this app is free…")
            guard let app = try? await catalog.lookup(bundleIDs: [bundleID], storefront: storefront).first,
                  app.bundleID == bundleID else {
                throw AcquisitionError.priceUnknown
            }
            switch LicensePolicy(price: app.details.priceValue) {
            case .free:
                guard AddAppApproval().given else {
                    state = .confirmAdd(name)
                    return false
                }
                state = .preparing("This app is free. Luna is adding it to your account…")
                try await background { try provider.purchase(appID: appID, bundleID: bundleID, preferPad: true) }
                state = .downloading(name)
                try await attempt()
            case .paid:
                throw AcquisitionError.paidApp
            case .unknown:
                throw AcquisitionError.priceUnknown
            }
        }
        return true
    }

    private func runLocal(_ url: URL) async throws {
        let package = try InstallationPackage()
        self.package = package
        var keep = false
        defer { if !keep { package.remove() } }
        state = .preparing("Copying the selected IPA…")
        try await background { try package.stage(url) }
        try await prepare(package, source: .localFile)
        keep = true
    }

    private func appStoreFallback(_ app: StoreApp) async throws {
        let availability = try? await catalog.macAvailability(for: app)
        guard availability == .nativeMac else {
            state = .message(Failure(
                message: "Apple didn’t offer a downloadable package for this listing. Try again later, or open the App Store.",
                canRetry: true, storeURL: app.storeURL, retry: { [weak self] in self?.retry() }))
            return
        }
        appStoreApp = app
        if openInStore(app) { state = .appStore }
    }

    private func openInStore(_ app: StoreApp) -> Bool {
        guard let store = storeReceiver ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.AppStore") else {
            state = .message(Failure(message: "The App Store application couldn’t be found.",
                                     canRetry: false, storeURL: app.storeURL, retry: nil))
            return false
        }
        workspace.open([app.storeURL], withApplicationAt: store, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    /// The native Mac fallback finishes in the App Store, so Luna looks for the app afterwards.
    func checkAppStore() {
        guard let app = appStoreApp, !appStoreFinished else { return }
        if workspace.urlForApplication(withBundleIdentifier: app.bundleID) != nil {
            appStoreFinished = true
            // A check that found nothing yet replaced this screen with its message.
            state = .appStore
            record(HistoryEntry(name: app.name, bundleID: app.bundleID, version: nil,
                                event: .installed, source: .appStore))
        } else {
            state = .message(Failure(message: "Luna doesn’t see \(app.name) in Applications yet. Finish in the App Store, then check again.",
                                     canRetry: true, storeURL: app.storeURL,
                                     retry: { [weak self] in self?.checkAppStore() }))
        }
    }

    func openAppStoreResult() {
        guard let id = appStoreApp?.bundleID,
              let url = workspace.urlForApplication(withBundleIdentifier: id) else { return }
        workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Validates the package, prepares an app, installs it and confirms the result.
    private func prepare(_ package: InstallationPackage, source: InstallationPackage.Source) async throws {
        downloadedBytes = 0
        state = .reading
        let expected = selected?.bundleID ?? replacing?.bundleID
        let protected = ProtectedApps.saved()
        let validated = try await background {
            try package.prepare(from: source, expectedBundleID: expected, protecting: protected)
        }
        let report = validated.report
        try MacCompatibility.check(minimumIOS: report.minimumOS,
                                   appName: report.displayName ?? selected?.name ?? replacing?.name ?? "This app")
        // The batch reviewed the store's listed version; compare it with the store's version of this
        // download, since the app's own version may be numbered differently (Waymo: 2.0.0 vs 157).
        if let reviewedVersion,
           CatalogVersionStatus.compare(installed: reviewedVersion, listed: report.storeVersion ?? report.version) != .same {
            throw IPAError.updateTargetChanged
        }
        try await checkTarget(report)

        let converted: URL
        if report.encrypted {
            state = .decrypting
            try await decrypt(package, report: report)
            state = .converting
            converted = try await convert(package, report: report)
        } else {
            state = .converting
            converted = try await convert(package, report: report, decrypted: package.url)
        }

        guard !ProtectedApps.saved().contains(report.bundleID) else { throw IPAError.protectedApp }
        try await checkTarget(report)
        if replacing == nil {
            let conflict = try await background { [scanner] in scanner.installationConflict(for: report) }
            guard !conflict else { throw IPAError.alreadyInstalled }
        }

        try Task.checkCancellation()
        let target = replacing
        let isBatch = reviewedVersion != nil
        if isBatch, Self.isRunning(bundleID: report.bundleID) {
            throw ApplicationInstallError.targetRunning
        }
        if !isBatch, target != nil {
            try await background { try ApplicationInstall.stopRunning(report.bundleID) }
            try Task.checkCancellation()
        }
        guard let journal, var receipt = currentReceipt else { throw ApplicationInstallError.receiptUnavailable }
        receipt.bundleID = report.bundleID
        receipt.name = report.displayName ?? String(report.bundleName.dropLast(4))
        receipt.expectedVersion = report.version
        receipt.expectedBuild = report.build
        currentReceipt = receipt
        state = .installing
        placementStarted = true
        let destination = destinationFolder
        let final = try await background { [scanner, receipt] in
            try ApplicationInstall.install(converted, named: receipt.name, replacing: target?.bundleURL,
                                           in: destination, journal: journal, receipt: receipt,
                                           beforePlacement: {
                if ProtectedApps.saved().contains(report.bundleID) { throw IPAError.protectedApp }
                if let target {
                    try scanner.checkUpdate(report, replacing: target)
                    if isBatch {
                        guard scanner.isUniqueCurrentCopy(target, requiringCompleteInventory: true) else {
                            throw IPAError.updateTargetChanged
                        }
                        if Self.isRunning(bundleID: report.bundleID) { throw ApplicationInstallError.targetRunning }
                    }
                } else if scanner.installationConflict(for: report) {
                    throw IPAError.alreadyInstalled
                }
            }) { copy in
                try ApplicationInstall.verifyCopy(copy, against: converted, report: report)
            }
        }
        let retainedCopy = journal.load()?.backup.map { URL(fileURLWithPath: $0) }
        try? registry.add(path: final, bundleID: report.bundleID, retaining: retainedCopy,
                          fromAppStore: source != .localFile, storeVersion: report.storeVersion)

        let installed: InstalledApp
        do {
            installed = try await confirm(final, report: report, converted: converted)
        } catch {
            if var saved = journal.load() {
                saved.stage = "confirmation failed"; saved.outcome = "recovery required"
                saved.verification = "unconfirmed"; saved.recovery = "inspect destination and retained backup"
                try? journal.save(saved)
            }
            record(HistoryEntry(name: receipt.name, bundleID: report.bundleID, version: report.version,
                                event: .unconfirmed,
                                source: source == .localFile ? .authorizedIPA : .appleDownload))
            throw error
        }
        guard var saved = journal.load() else {
            throw ApplicationInstallError.receiptUnavailable
        }
        do {
            saved.stage = "confirmed"; saved.verification = "installed executable and identity verified"
            saved.outcome = replacing == nil ? "installation confirmed" : "replacement confirmed"
            saved.finishedAt = .now
            // Retain the prior bundle for manual recovery; data continuity is not established.
            saved.cleanup = replacing == nil ? "no backup" : "backup retained"
            saved.recovery = replacing == nil ? "not needed" : "manual inspection available"
            try journal.save(saved)
        }
        launchProblem = nil
        let openedAt = Date.now
        if !isBatch {
            state = .opening
            // The completion-handler form keeps the workspace on this actor.
            await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
                workspace.openApplication(at: final, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
                    finished.resume()
                }
            }
        }
        record(HistoryEntry(name: installed.name, bundleID: installed.bundleID, version: installed.version,
                            event: replacing == nil ? .installed : .updated,
                            source: source == .localFile ? .authorizedIPA : .appleDownload))
        package.remove()
        self.package = nil
        state = .installed(installed)
        if !isBatch { watchFirstLaunch(of: final, since: openedAt) }
    }

    /// Why the app just opened closed again, if it did; shown on the installed sheet.
    var launchProblem: LaunchProblem?

    /// Watches the first seconds after opening: if macOS writes a crash report for the app, Luna says why
    /// instead of leaving only macOS's general "cannot be opened" message.
    private func watchFirstLaunch(of app: URL, since: Date) {
        guard let executable = try? ApplicationInstall.executableURL(in: app).lastPathComponent else { return }
        Task {
            let problem = await Task.detached(priority: .utility) {
                LaunchProblem.find(executable: executable, since: since)
            }.value
            guard case .installed(let installed) = state, installed.bundleURL == app else { return }
            launchProblem = problem
        }
    }

    private func decrypt(_ package: InstallationPackage, report: IPAPreflight) async throws {
        let paths = preparation.paths
        guard let tool = preparation.unfairplay else { throw UnfairPlayError.missingHelper }
        try paths.make()
        let models = Enrollment.state(paths).modelCount
        if models == 0 {
            do {
                try await background {
                    try tool.setUp(snapshot: paths.snapshot, ipa: package.url, models: paths.models)
                }
            } catch UnfairPlayError.missingEnrollment {
                state = .needsSetup
                throw PreparationError.needsEnrollment
            }
        }
        do {
            _ = try await background {
                try tool.decrypt(package.url, models: paths.models, to: package.decryptedURL,
                                 report: package.decryptionReportURL)
            }
        } catch UnfairPlayError.missingModel {
            // A new account key route or selector: recover one model for this package, then retry once.
            _ = report
            guard Enrollment.state(paths).isReady else {
                state = .needsSetup
                throw PreparationError.needsEnrollment
            }
            try await background {
                try tool.setUp(snapshot: paths.snapshot, ipa: package.url, models: paths.models)
            }
            _ = try await background {
                try tool.decrypt(package.url, models: paths.models, to: package.decryptedURL,
                                 report: package.decryptionReportURL)
            }
        }
    }

    private func convert(_ package: InstallationPackage, report: IPAPreflight,
                         decrypted: URL? = nil) async throws -> URL {
        guard let tool = preparation.unfairplay else { throw UnfairPlayError.missingHelper }
        let input = decrypted ?? package.decryptedURL
        let app = package.appURL
        _ = try await background { try tool.convert(decrypted: input, to: app) }
        // Let the app find Swift libraries a Mac has only as Catalyst copies, such as CoreNFC's.
        _ = try await background { try CatalystLibraryRepair.repair(app: app) }
        guard try ApplicationInstall.infoValue("CFBundleIdentifier", in: package.appURL) == report.bundleID,
              try ApplicationInstall.infoValue("CFBundleShortVersionString", in: package.appURL) == report.version,
              try ApplicationInstall.infoValue("CFBundleVersion", in: package.appURL) == report.build else {
            throw ApplicationInstallError.invalidApp
        }
        try? FileManager.default.removeItem(at: input)
        if input == package.decryptedURL { try? FileManager.default.removeItem(at: package.decryptionReportURL) }
        return package.appURL
    }

    private func confirm(_ final: URL, report: IPAPreflight, converted: URL) async throws -> InstalledApp {
        let name = try ApplicationInstall.infoValue("CFBundleExecutable", in: converted)
        let executable = try ApplicationInstall.executableURL(in: converted)
        guard let digest = try? FileDigest.regularFile(executable, limit: 512 * 1024 * 1024) else {
            throw IPAError.installUnconfirmed
        }
        let size = (try? executable.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        for _ in 0..<10 {
            let installed = try await background { [scanner] in
                scanner.scan().apps.first { $0.bundleURL.standardizedFileURL.path == final.standardizedFileURL.path }
            }
            if let installed, scanner.confirm(installed, bundleID: report.bundleID,
                                              executableName: name, executableDigest: digest, limit: size) {
                return installed
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw IPAError.installUnconfirmed
    }

    private func checkTarget(_ report: IPAPreflight) async throws {
        guard !ProtectedApps.saved().contains(report.bundleID) else { throw IPAError.protectedApp }
        if let target = replacing {
            try await background { [scanner] in try scanner.checkUpdate(report, replacing: target) }
        } else {
            let conflict = try await background { [scanner] in scanner.installationConflict(for: report) }
            guard !conflict else { throw IPAError.alreadyInstalled }
        }
    }

    nonisolated static func isRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }.isEmpty
    }

    func cancel() {
        guard canCancel else { return }
        cancellationRequested = true
        preparation.cancel()
        operation?.cancel()
    }

    func waitForCompletion() async { await operation?.value }

    /// Removes an uninstalled working copy.
    func discard() {
        package?.remove()
        package = nil
        downloadedBytes = 0
    }

    func close() {
        guard !busy else { return }
        discard()
        state = .idle
    }

    func cancelForQuit() async {
        cancel()
        await operation?.value
        discard()
    }

    func retry() {
        guard !busy else { return }
        discard()
        start()
    }

    private func reset() {
        discard()
        selected = nil
        replacing = nil
        origin = nil
        reviewedVersion = nil
        currentReceipt = nil
        journal = nil
        state = .idle
        appStoreApp = nil
        appStoreFinished = false
        downloadedBytes = 0
        expectedBytes = nil
    }

    private func run(_ body: @escaping @MainActor () async throws -> Void) {
        // A long download or preparation shouldn't be stopped by the Mac going to sleep on its own.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated,
                                                             reason: "Installing an app with Luna")
        operation = Task {
            defer {
                ProcessInfo.processInfo.endActivity(activity)
                finishReceipt()
                operation = nil
                inventoryChanged()
            }
            do {
                try await body()
            } catch {
                if Task.isCancelled {
                    state = .message(Failure(message: "Operation cancelled.", canRetry: false,
                                             storeURL: nil, retry: nil))
                } else if case PreparationError.needsEnrollment = error {
                    state = .needsSetup
                } else if case PreparationError.needsAccount = error {
                    state = .needsSetup
                } else {
                    fail(error)
                }
            }
        }
    }

    private func saveProgress() {
        guard !placementStarted, var receipt = currentReceipt else { return }
        switch state {
        case .preparing: receipt.stage = "setup or import"
        case .downloading: receipt.stage = "downloading"
        case .reading: receipt.stage = "validating package"
        case .decrypting, .converting: receipt.stage = "preparing app"
        default: return
        }
        currentReceipt = receipt
        try? journal?.save(receipt)
    }

    private func finishReceipt() {
        guard let journal, let current = currentReceipt else { return }
        let closing = OperationReceipt.closing(saved: journal.load(), current: current,
                                               placementStarted: placementStarted)
        var receipt = closing.receipt
        if closing.reachedApplications {
            if receipt.needsInspection {
                receipt.explanation = "Inspect the installed copy and any retained backup before making changes."
            } else if case .message(let failure) = state {
                // The previous copy was put back.
                receipt.explanation = failure.message
            }
        } else {
            receipt.stage = "stopped before installation"
            switch state {
            case .needsSetup: receipt.outcome = "setup required"
            case .confirmAdd: receipt.outcome = "approval needed"
            case .appStore:
                receipt.stage = "App Store handoff"
                receipt.outcome = "finish in App Store"
            case .message(let failure):
                receipt.outcome = cancellationRequested ? "cancelled" : "failed"
                receipt.explanation = failure.message
            default: receipt.outcome = "failed"
            }
        }
        if receipt.finishedAt == nil {
            receipt.finishedAt = .now
            do {
                try journal.save(receipt)
            } catch {
                if !placementStarted { receipt.explanation = "Luna couldn’t save this operation’s history." }
            }
        }
        currentReceipt = receipt
        operationFinished(receipt)
    }

    private func fail(_ error: Error) {
        let domain = switch error {
        case is IPAError, is MachOInspectionError: "Package validation"
        case is AcquisitionError: "App Store acquisition"
        case is UnfairPlayError, is HelperError, is CatalystLibraryRepairError, is PreparationError: "Preparation"
        case is ApplicationInstallError: "Installation"
        case is MacCompatibilityError: "macOS compatibility"
        default: "Luna operation"
        }
        // Only what the record shows was moved counts. Stopping before that, or putting the previous
        // copy back, leaves the Applications folder as it was, and the specific reason is what helps.
        let mutationPossible: Bool
        if let current = currentReceipt {
            let closing = OperationReceipt.closing(saved: journal?.load(), current: current, placementStarted: placementStarted)
            mutationPossible = closing.reachedApplications && closing.receipt.needsInspection
        } else {
            mutationPossible = placementStarted
        }
        let message: String
        if mutationPossible, error as? ApplicationInstallError == .restoreFailed {
            message = error.localizedDescription
        } else if mutationPossible {
            message = "Luna couldn’t confirm this operation. Refresh Installed Apps and inspect the operation record before making further changes."
        } else {
            message = domain == "Luna operation"
                ? "Luna couldn’t finish this step. Check available storage and verify your setup in Settings."
                : error.localizedDescription
        }
        // A retry is only appropriate for transient acquisition failures before touching Applications.
        let transient: [AcquisitionError] = [.timeout, .network, .rateLimited, .appleService, .unavailable]
        let canRetry = !mutationPossible && (error as? AcquisitionError).map(transient.contains) == true
        state = .message(Failure(message: message, canRetry: canRetry, storeURL: storeURL(for: error),
                                 retry: canRetry ? { [weak self] in self?.retry() } : nil,
                                 diagnostic: domain))
    }

    private func storeURL(for error: Error) -> URL? {
        guard let acquisition = error as? AcquisitionError,
              [.paidApp, .priceUnknown, .license, .terms].contains(acquisition) else { return nil }
        if let selected { return selected.storeURL }
        if case .store(let app, _) = origin { return app.storeURL }
        return nil
    }
}
