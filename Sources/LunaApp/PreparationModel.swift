import AppKit
import Foundation
import Darwin
import LunaCore
import Observation
import UniformTypeIdentifiers

enum PreparationError: LocalizedError {
    case needsAccount, needsEnrollment, components

    var errorDescription: String? {
        switch self {
        case .needsAccount: "Connect an Apple Account before installing."
        case .needsEnrollment: "This Mac has no saved enrollment yet. Create one in Settings › Installation, then install again."
        case .components: "Luna couldn’t set up its preparation tools."
        }
    }
}

/// Owns the pieces of setup: the two verified helpers, the Apple Account session and the saved
/// private enrollment. Helper downloads happen only here. The one administrator request is the enrollment
/// export, started by the person.
@MainActor
@Observable
final class PreparationModel {
    enum Tool: CaseIterable, Hashable { case ipatool, unfairplay }
    enum ToolState: Equatable {
        case checking, ready(version: String), missing, failed(String)
    }
    enum AccountState: Equatable {
        case unknown, checking, signedIn, signedOut, failed(String)
    }
    enum EnrollmentStatus: Equatable {
        case unknown, ready(models: Int), missing, unusable, failed(String)
    }

    static var compatibleMac: Bool {
        var supported: Int32 = 0
        var size = MemoryLayout.size(ofValue: supported)
        let result = sysctlbyname("hw.optional.arm64", &supported, &size, nil, 0)
        return result == 0 && supported == 1 &&
            ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 14, minorVersion: 0, patchVersion: 0))
    }

    let paths: PreparationPaths
    let isFixture: Bool
    private(set) var tools: [Tool: ToolState] = [.ipatool: .checking, .unfairplay: .checking]
    private(set) var account = AccountState.unknown
    private(set) var enrollment = EnrollmentStatus.unknown
    private(set) var working: String?
    /// The helper download in progress, if any.
    private(set) var transfer: ByteProgress?
    var error: String?
    /// The last failed enrollment attempt, shown with its steps until the next attempt.
    private(set) var enrollmentFailure: EnrollmentLog?

    // Observed: `busy`, `canSignIn` and `canCreateEnrollment` read these, and Settings' buttons must
    // turn back on the moment a check finishes. Ignored, the last change (`task = nil`) never redrew
    // the window and every button stayed grey.
    private(set) var ipatool: AppleAcquisition?
    private(set) var unfairplay: UnfairPlay?
    private var task: Task<Void, Never>?
    @ObservationIgnored private var checkingEverything = false
    @ObservationIgnored private let defaults = UserDefaults.standard

    init(support: URL, isFixture: Bool = false) {
        self.isFixture = isFixture
        paths = PreparationPaths(support: support)
    }

    private(set) var modelCount = 0
    @ObservationIgnored private var accountCheck = 0

    var busy: Bool { task != nil || creatingEnrollment }
    private(set) var creatingEnrollment = false
    /// The account check is probably waiting for an answer in macOS's Keychain window.
    private(set) var accountCheckIsSlow = false
    static let keychainHint = "If macOS asks about ipatool and the Keychain, enter your Mac password and choose Always Allow."
    var canCreateEnrollment: Bool {
        cannotInstallHere && tools[.unfairplay]?.isReady == true && (isFixture || unfairplay != nil) && !busy
    }
    var isReady: Bool {
        guard Self.compatibleMac, tools[.ipatool]?.isReady == true, tools[.unfairplay]?.isReady == true,
              account == .signedIn else { return false }
        // A recovered model is enough for an already-known selector; the snapshot is needed to
        // recover a new one.
        return enrollment.isReady || modelCount > 0
    }
    /// True when there is no usable enrollment or model, so installing waits for Create Enrollment.
    var cannotInstallHere: Bool {
        switch enrollment {
        case .missing, .unusable: modelCount == 0
        default: false
        }
    }
    var firstIncomplete: String? {
        if tools[.ipatool]?.isReady != true || tools[.unfairplay]?.isReady != true { return "Download Luna’s preparation tools." }
        if account != .signedIn { return "Connect your Apple Account." }
        if !enrollment.isReady, modelCount == 0 { return "Create an enrollment for this Mac." }
        return nil
    }

    func refresh() async {
        checkReadiness()
        await prepare(downloadMissing: false)
    }

    /// What this Mac has for setup, read without a password. Nil until first read.
    private(set) var readiness: SetupReadiness?

    /// Rereads the checks that change outside Luna, such as an iPhone app installed from the App Store.
    func checkReadiness() {
        if isFixture {
            readiness = SetupReadiness(appleSilicon: Self.compatibleMac, supportedSystem: true, administrator: true,
                                       freeBytes: 120_000_000_000, appStoreMobileApps: [])
            return
        }
        readiness = SetupReadiness.current()
    }

    /// Whether the enrollment guide should lead: no enrollment yet and no App Store iPhone or iPad app.
    var needsMobileAppFirst: Bool {
        guard case .missing = enrollment, let readiness else { return false }
        return !readiness.hasMobileApp
    }

    func openSuggestedApp() {
        NSWorkspace.shared.open(SetupReadiness.suggestedApp.url)
    }

    /// Makes the tools that ship inside Luna ready without a download. Cheap when they already are.
    func setUpIncludedTools() async {
        guard !isFixture, Self.compatibleMac, task == nil, Helpers.bundledDirectory() != nil else { return }
        task = Task {
            defer { finish() }
            try? paths.make()
            await locate(.ipatool)
            await locate(.unfairplay)
        }
        await task?.value
    }

    /// Checks everything, then downloads missing helpers when asked.
    func prepare(downloadMissing: Bool = false) async {
        guard !isFixture, Self.compatibleMac else {
            // The preview shows a Mac with Luna's own tools set up, no account and no enrollment.
            let ready = Self.compatibleMac && isFixture
            tools = ready ? [.ipatool: .ready(version: Tool.ipatool.version), .unfairplay: .ready(version: Tool.unfairplay.version)]
                : [.ipatool: .missing, .unfairplay: .missing]
            // Keep what the preview's simulated sign-in and enrollment changed.
            if account == .unknown || !isFixture {
                account = isFixture && UIFixture.startsSignedIn ? .signedIn : .signedOut
            }
            if enrollment == .unknown || !isFixture {
                enrollment = isFixture && UIFixture.enrollmentState == "ready" ? .ready(models: 0) : .missing
                creatingEnrollment = isFixture && UIFixture.enrollmentState == "creating"
                if isFixture && UIFixture.enrollmentState == "notEnrolled" { enrollmentFailure = Self.fixtureFailure }
            }
            return
        }
        // Join a check that does the same. Any other work, such as setting up the included tools, doesn't
        // check the account, so wait for it and then look.
        if checkingEverything, !downloadMissing, let task { await task.value; return }
        while let task { await task.value }
        if Task.isCancelled { return }
        checkingEverything = true
        task = Task {
            defer {
                checkingEverything = false
                finish()
            }
            await loadState(downloadMissing: downloadMissing)
        }
        await task?.value
    }

    func choose(_ tool: Tool) async {
        guard !isFixture, Self.compatibleMac, !busy else { return }
        let panel = NSOpenPanel()
        panel.message = tool == .ipatool
            ? "Select the ipatool \(Tool.ipatool.version) Apple silicon executable."
            : "Select the UnfairPlay 0.4.0 executable."
        panel.prompt = "Select \(tool == .ipatool ? "ipatool" : "UnfairPlay")"
        guard panel.runModal() == .OK, let url = panel.url, !busy else { return }
        work("Checking \(label(tool))…")
        task = Task {
            defer { finish() }
            await use(url, as: tool)
        }
        await task?.value
    }

    private func use(_ url: URL, as tool: Tool) async {
        do {
            if tool == .ipatool {
                let executable = try await background { try AppleAcquisition.verify(url) }
                defaults.set(executable.path, forKey: tool.preference)
                await loadState(downloadMissing: false)
            } else {
                let executable = try await background { try Helpers.verify(url, as: .unfairplay) }
                let provider = UnfairPlay(executable: executable)
                try await background { try provider.checkVersion() }
                defaults.set(executable.path, forKey: tool.preference)
                await loadState(downloadMissing: false)
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func finish() {
        task = nil
        working = nil
    }

    func download(_ tool: Tool) async {
        guard !isFixture, Self.compatibleMac, !busy else { return }
        task = Task {
            defer { finish() }
            await install(tool)
        }
        await task?.value
    }

    private func install(_ tool: Tool) async {
        error = nil
        transfer = nil
        tools[tool] = .checking
        work("Downloading \(label(tool))…")
        do {
            try paths.make()
            if tool == .ipatool {
                let provider = try await AppleAcquisition.install(into: paths.helpers) { [weak self] progress in
                    Task { @MainActor [weak self] in self?.transfer = progress }
                }
                ipatool = provider
                defaults.removeObject(forKey: tool.preference)
            } else {
                let provider = try await UnfairPlay.install(into: paths.helpers) { [weak self] progress in
                    Task { @MainActor [weak self] in self?.transfer = progress }
                }
                try await background { try provider.checkVersion() }
                unfairplay = provider
                defaults.removeObject(forKey: tool.preference)
            }
            tools[tool] = .ready(version: tool.version)
        } catch {
            if Task.isCancelled {
                tools[tool] = .missing
            } else {
                tools[tool] = .failed(error.localizedDescription)
            }
        }
        working = nil
        transfer = nil
    }

    private func loadState(downloadMissing: Bool) async {
        error = nil
        // Cancelling puts back what was known instead of leaving "Checking…" behind.
        let before = tools.mapValues { $0 == .checking ? .missing : $0 }
        defer {
            if Task.isCancelled {
                for tool in Tool.allCases where tools[tool]?.isReady != true { tools[tool] = before[tool] ?? .missing }
            }
        }
        tools[.ipatool] = .checking
        tools[.unfairplay] = .checking
        if (try? paths.make()) == nil {
            tools[.ipatool] = .failed("Luna can’t create its private support folder.")
            tools[.unfairplay] = .failed("Luna can’t create its private support folder.")
        }
        if Task.isCancelled { return }
        await locate(.ipatool)
        await locate(.unfairplay)
        if downloadMissing {
            for tool in Tool.allCases where tools[tool]?.isReady != true {
                guard !Task.isCancelled else { return }
                await install(tool)
            }
        }
        await checkEnrollment()
        _ = try? await checkAccount()
    }

    private func locate(_ tool: Tool) async {
        let selected = defaults.string(forKey: tool.preference).map { URL(fileURLWithPath: $0) }
        let helpers = paths.helpers
        do {
            if tool == .ipatool {
                ipatool = try await background { try AppleAcquisition.locate(selected: selected, in: helpers) }
            } else {
                unfairplay = try await background { try UnfairPlay.locate(selected: selected, in: helpers) }
            }
            tools[tool] = .ready(version: tool.version)
        } catch {
            if Task.isCancelled { return }
            if tool == .ipatool { ipatool = nil } else { unfairplay = nil }
            let missing = (error as? AcquisitionError) == .missingHelper ||
                (error as? HelperError) == .missing(tool.title)
            tools[tool] = missing ? .missing : .failed(error.localizedDescription)
        }
    }

    /// Luna's one administrator operation, started only by the person's click. See `EnrollmentExport`.
    func createEnrollment() async {
        guard canCreateEnrollment else { return }
        enrollmentFailure = nil
        if isFixture {
            // The preview pretends the password was entered. It fails when asked to show the failure.
            creatingEnrollment = true
            try? await Task.sleep(for: .seconds(1.5))
            creatingEnrollment = false
            if UIFixture.enrollmentState == "notEnrolled" {
                enrollmentFailure = Self.fixtureFailure
            } else {
                enrollment = .ready(models: 0)
            }
            return
        }
        guard let tool = unfairplay else { return }
        creatingEnrollment = true
        error = nil
        let paths = self.paths
        let prompt = "Luna needs to read this Mac’s App Store enrollment once so it can prepare the apps you install."
        do {
            _ = try await background {
                try EnrollmentExport.create(helper: tool.executable, paths: paths, prompt: prompt)
            }
        } catch EnrollmentExportError.cancelled {
        } catch is CancellationError {
        } catch {
            let failure = error as? EnrollmentExportError
                ?? .helperFailed(details: EnrollmentExport.redact(error.localizedDescription))
            let log = EnrollmentLog(lunaVersion: Self.lunaVersion, unfairPlayVersion: Tool.unfairplay.version,
                                    accountState: accountDescription, error: failure)
            enrollmentFailure = log
            _ = try? log.save()
        }
        creatingEnrollment = false
        await checkEnrollment()
    }

    /// Saves the last enrollment log where the person chooses.
    func exportEnrollmentLog() {
        guard let log = enrollmentFailure else { return }
        let panel = NSSavePanel()
        let day = log.date.formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "Luna Enrollment Log \(day).txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        let text = log.text
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                Task { @MainActor in
                    self?.error = "Luna couldn’t write the log. Choose a writable folder and try again."
                }
            }
        }
    }

    func openAppStore() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.AppStore") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    private var accountDescription: String {
        switch account {
        case .signedIn: "signed in"
        case .signedOut: "signed out"
        case .checking, .unknown: "not checked"
        case .failed: "check failed"
        }
    }

    static var lunaVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    static var fixtureFailure: EnrollmentLog {
        EnrollmentLog(lunaVersion: lunaVersion, unfairPlayVersion: Tool.unfairplay.version, accountState: "signed in",
                      error: .notEnrolled(details: "no enrollment SIDB found"))
    }

    /// Reads the saved enrollment without touching the tools or the account, so the main window knows
    /// at launch whether installing is possible here.
    func refreshEnrollment() async {
        guard !isFixture, Self.compatibleMac, !busy else { return }
        await checkEnrollment()
    }

    private func checkEnrollment() async {
        do {
            try paths.make()
        } catch {
            enrollment = .failed(error.localizedDescription)
            return
        }
        let state = Enrollment.state(paths)
        modelCount = state.modelCount
        enrollment = switch state.status {
        case .ready: .ready(models: state.modelCount)
        case .missing: .missing
        case .unusable: .unusable
        }
    }

    @discardableResult
    func checkAccount() async throws -> Bool {
        guard !isFixture, let provider = ipatool else {
            account = .unknown
            throw AcquisitionError.missingHelper
        }
        // A check that started before a sign-in finished can answer after it with the old, signed-out
        // session. Only the newest check may set the account state.
        accountCheck += 1
        let generation = accountCheck
        account = .checking
        accountCheckIsSlow = false
        // Reading the saved session is quick unless macOS is asking about the Keychain.
        let slow = Task {
            try await Task.sleep(for: .seconds(3))
            if generation == accountCheck { accountCheckIsSlow = true }
        }
        defer {
            slow.cancel()
            if generation == accountCheck { accountCheckIsSlow = false }
        }
        do {
            let status = try await background { try provider.accountStatus() }
            guard generation == accountCheck else { return account == .signedIn }
            account = status == .storedSession ? .signedIn : .signedOut
            if account == .signedIn { UserDefaults.standard.set(true, forKey: Preference.signedInBefore) }
            return account == .signedIn
        } catch {
            guard generation == accountCheck else { return account == .signedIn }
            account = Task.isCancelled ? .unknown : .failed(error.localizedDescription)
            throw error
        }
    }

    // MARK: Signing in

    /// The sign-in sheet's state. The email and password live only in the sheet and in the running
    /// attempt; the model never keeps them.
    enum SignInStep: Equatable {
        case form
        case working(SignInProgress, since: Date)
        case code(since: Date)
        case failed(SignInFailure)
        case done(name: String?)
    }

    private(set) var signInStep = SignInStep.form
    /// Apple refused the last code of this attempt and is waiting for another.
    private(set) var codeWasWrong = false
    /// How many times Apple has asked for a code in this sheet, so the sheet can adapt its advice.
    private(set) var codeRequests = 0
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var codeRequest: CheckedContinuation<String?, Never>?

    var isSigningIn: Bool { signInTask != nil }
    /// Apple usually skips the code on a Mac where sign-in has worked before.
    var signedInBefore: Bool { !isFixture && UserDefaults.standard.bool(forKey: Preference.signedInBefore) }

    /// Leaves the code step to correct the email or password. Apple can't be told the code isn't
    /// coming, so the running attempt stops.
    func reviseDetails() {
        guard case .code = signInStep else { return }
        cancelSignIn()
    }
    var canSignIn: Bool { isFixture || (Self.compatibleMac && tools[.ipatool]?.isReady == true && task == nil) }

    /// Called when the sheet opens.
    func prepareSignIn() {
        guard signInTask == nil else { return }
        signInStep = .form
        codeRequests = 0
    }

    /// Starts one sign-in through ipatool's own login. While an attempt runs a new call is ignored,
    /// unless the sheet is back on the form, when it starts after the old attempt has stopped.
    func signIn(email: String, password: String) {
        if signInTask != nil {
            // An attempt the person just left may still be stopping ipatool. Start once it has,
            // rather than ignoring the press.
            if case .form = signInStep { restartSignIn(email: email, password: password) }
            return
        }
        error = nil
        codeWasWrong = false
        if case .working = signInStep {} else { signInStep = .working(.starting, since: .now) }
        if isFixture {
            simulateSignIn(email: email, password: password)
            return
        }
        guard let ipatool, Self.compatibleMac, tools[.ipatool]?.isReady == true else {
            signInStep = .failed(.helperUnavailable)
            return
        }
        let session = AccountSignIn(acquisition: ipatool)
        // The task holds the model only while ipatool runs; closing the sheet cancels it.
        signInTask = Task {
            do {
                let result = try await session.run(
                    email: email, password: password,
                    progress: { step in Task { @MainActor in self.advance(step) } },
                    code: { await self.requestCode() })
                await finishSignIn(result)
            } catch {
                // A cancelled attempt leaves the sheet to whoever cancelled it.
                if !Task.isCancelled, !(error is CancellationError) {
                    signInStep = .failed(error as? SignInFailure ?? .unexpected(error.localizedDescription))
                }
            }
            signInTask = nil
        }
    }

    /// Stops any running attempt, waits for ipatool to exit, then signs in again. Apple sends a fresh
    /// code to the user's devices each time a sign-in starts.
    func restartSignIn(email: String, password: String) {
        let previous = signInTask
        resumeCode(nil)
        previous?.cancel()
        signInStep = .working(.starting, since: .now)
        Task { [weak self] in
            await previous?.value
            guard let self, signInTask == nil, case .working = signInStep else { return }
            signIn(email: email, password: password)
        }
    }

    func submitCode(_ code: String) {
        guard case .code = signInStep else { return }
        signInStep = .working(.verifying, since: .now)
        resumeCode(code)
    }

    /// Stops the attempt and ipatool with it. Safe to call at any time.
    func cancelSignIn() {
        resumeCode(nil)
        signInTask?.cancel()
        if case .done = signInStep { return }
        signInStep = .form
    }

    /// The sheet's Back: leave a failure and edit the email or password.
    func editSignIn() {
        guard signInTask == nil else { return }
        signInStep = .form
    }

    private func advance(_ step: SignInProgress) {
        // The code request sets its own state; a late progress update must not hide it.
        if step == .wrongCode { codeWasWrong = true }
        guard signInTask != nil, step != .needsCode, step != .wrongCode else { return }
        if case .code = signInStep { return }
        if case .working(let current, let since) = signInStep, current == step {
            signInStep = .working(step, since: since)
        } else {
            signInStep = .working(step, since: .now)
        }
    }

    private func requestCode() async -> String? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                codeRequest?.resume(returning: nil)
                codeRequest = continuation
                codeRequests += 1
                signInStep = .code(since: .now)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resumeCode(nil) }
        }
    }

    private func resumeCode(_ code: String?) {
        let request = codeRequest
        codeRequest = nil
        request?.resume(returning: code)
    }

    private func finishSignIn(_ result: AccountSignIn.Result) async {
        signInStep = .working(.verifying, since: .now)
        // Confirm the session the same way installs will read it. A session that can't be read back
        // means the Keychain refused to keep it, which deserves its own explanation.
        if let confirmed = try? await checkAccount(), !confirmed {
            signInStep = .failed(.keychain)
            return
        }
        account = .signedIn
        UserDefaults.standard.set(true, forKey: Preference.signedInBefore)
        signInStep = .done(name: result.name)
    }

    /// The preview walks through the same sheet without a helper or an account. A password containing
    /// "wrong" fails, an email containing "offline" can't reach Apple, and the code 000000 is refused.
    private func simulateSignIn(email: String, password: String) {
        signInTask = Task { [weak self] in
            defer { self?.signInTask = nil }
            self?.signInStep = .working(.preparing, since: .now)
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil, let self else { return }
            if email.lowercased().contains("offline") {
                signInStep = .failed(.network)
                return
            }
            if password.lowercased().contains("wrong") {
                signInStep = .failed(.incorrectCredentials(appleMessage: "Your Apple Account or password was entered incorrectly."))
                return
            }
            guard let code = await requestCode() else { return }
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            if code == "000000" {
                signInStep = .failed(.codeRejected)
            } else {
                account = .signedIn
                signInStep = .done(name: nil)
            }
        }
    }

    func signOut() async {
        guard !isFixture, let ipatool, !busy else { return }
        do {
            try await background { try ipatool.signOut() }
            accountCheck += 1
            account = .signedOut
        } catch {
            account = .failed(error.localizedDescription)
        }
    }

    func resetModels() async {
        guard !isFixture, !busy else { return }
        do {
            try FileManager.default.removeItem(at: paths.models)
            await checkEnrollment()
        } catch {
            self.error = "Luna couldn’t clear the preparation models."
        }
    }

    func cancel() {
        guard let task else { return }
        task.cancel()
        working = "Cancelling…"
    }

    private func work(_ text: String) { working = text }

    private func label(_ tool: Tool) -> String { tool == .ipatool ? "ipatool" : "UnfairPlay" }
}

extension PreparationModel.Tool {
    var preference: String { self == .ipatool ? Preference.helper : Preference.unfairplay }
    var version: String { self == .ipatool ? HelperTool.ipatool.version : HelperTool.unfairplay.version }
    var title: String { self == .ipatool ? "ipatool" : "UnfairPlay" }
}

extension PreparationModel.ToolState {
    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

extension PreparationModel.EnrollmentStatus {
    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}
