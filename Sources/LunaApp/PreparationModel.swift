import AppKit
import Foundation
import Darwin
import LunaCore
import Observation

enum PreparationError: LocalizedError {
    case needsAccount, needsEnrollment, components

    var errorDescription: String? {
        switch self {
        case .needsAccount: "Connect an Apple Account before installing."
        case .needsEnrollment: "This Mac has no saved enrollment, and Luna can’t create one, so it can’t install apps."
        case .components: "Luna couldn’t set up its preparation tools."
        }
    }
}

/// Owns the pieces of setup: the two verified helpers, the Apple Account session and the saved
/// private enrollment. Helper downloads happen only here. Luna never requests administrator access.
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
    private(set) var downloadedBytes: Int64 = 0
    var error: String?

    @ObservationIgnored private(set) var ipatool: AppleAcquisition?
    @ObservationIgnored private(set) var unfairplay: UnfairPlay?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private let defaults = UserDefaults.standard

    init(support: URL, isFixture: Bool = false) {
        self.isFixture = isFixture
        paths = PreparationPaths(support: support)
    }

    private(set) var modelCount = 0

    var busy: Bool { task != nil || poll != nil }
    var isReady: Bool {
        guard Self.compatibleMac, tools[.ipatool]?.isReady == true, tools[.unfairplay]?.isReady == true,
              account == .signedIn else { return false }
        // A recovered model is enough for an already-known selector; the snapshot is needed to
        // recover a new one.
        return enrollment.isReady || modelCount > 0
    }
    /// True when the only thing missing is an enrollment, which Luna can't create.
    var cannotInstallHere: Bool {
        switch enrollment {
        case .missing, .unusable: modelCount == 0
        default: false
        }
    }
    var firstIncomplete: String? {
        if tools[.ipatool]?.isReady != true || tools[.unfairplay]?.isReady != true { return "Download Luna’s preparation tools." }
        if account != .signedIn { return "Connect your Apple Account." }
        if !enrollment.isReady, modelCount == 0 { return "No saved enrollment. Luna can’t create one." }
        return nil
    }

    func refresh() async {
        await prepare(downloadMissing: false)
    }

    /// Makes the tools that ship inside Luna ready without a download. Cheap when they already are.
    func setUpIncludedTools() async {
        guard !isFixture, Self.compatibleMac, task == nil, Helpers.bundledDirectory() != nil else { return }
        task = Task {
            defer { task = nil }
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
            account = .signedOut
            enrollment = .missing
            return
        }
        if let task { await task.value; return }
        task = Task {
            defer { task = nil }
            await loadState(downloadMissing: downloadMissing)
        }
        await task?.value
    }

    func choose(_ tool: Tool) async {
        guard !isFixture, Self.compatibleMac, !busy else { return }
        let panel = NSOpenPanel()
        panel.message = tool == .ipatool
            ? "Select the ipatool 2.8.1 Apple silicon executable."
            : "Select the UnfairPlay 0.4.0 executable."
        panel.prompt = "Select \(tool == .ipatool ? "ipatool" : "UnfairPlay")"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        work("Checking \(label(tool))…")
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
            self.error = error.localizedDescription
        }
        working = nil
    }

    func download(_ tool: Tool) async {
        guard !isFixture, Self.compatibleMac, !busy else { return }
        task = Task {
            defer { task = nil }
            await install(tool)
        }
        await task?.value
    }

    private func install(_ tool: Tool) async {
        error = nil
        downloadedBytes = 0
        tools[tool] = .checking
        work("Downloading \(label(tool))…")
        do {
            try paths.make()
            if tool == .ipatool {
                let provider = try await AppleAcquisition.install(into: paths.helpers) { [weak self] bytes in
                    Task { @MainActor [weak self] in self?.downloadedBytes = bytes }
                }
                ipatool = provider
                defaults.removeObject(forKey: tool.preference)
            } else {
                let provider = try await UnfairPlay.install(into: paths.helpers) { [weak self] bytes in
                    Task { @MainActor [weak self] in self?.downloadedBytes = bytes }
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
        downloadedBytes = 0
    }

    private func loadState(downloadMissing: Bool) async {
        error = nil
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
            if tool == .ipatool { ipatool = nil } else { unfairplay = nil }
            let missing = (error as? AcquisitionError) == .missingHelper ||
                (error as? HelperError) == .missing(tool.title)
            tools[tool] = missing ? .missing : .failed(error.localizedDescription)
        }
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
        account = .checking
        do {
            let status = try await background { try provider.accountStatus() }
            account = status == .storedSession ? .signedIn : .signedOut
            return account == .signedIn
        } catch {
            account = .failed(error.localizedDescription)
            throw error
        }
    }

    func connectAccount() async {
        guard !isFixture, let ipatool, !busy else { return }
        error = nil
        work("Opening the Apple Account sign-in…")
        do {
            try await AccountHelper.signIn(with: ipatool)
            working = "Finish in Terminal. Luna checks again automatically."
            pollAfterSignIn()
        } catch {
            self.error = "Luna couldn’t open the sign-in prompt."
        }
    }

    private func pollAfterSignIn() {
        poll?.cancel()
        poll = Task {
            defer {
                poll = nil
                if task == nil { working = nil }
            }
            for _ in 0..<200 {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                _ = try? await checkAccount()
                if account == .signedIn {
                    working = nil
                    return
                }
            }
            working = nil
            if account != .signedIn { error = "Luna didn’t see the sign-in finish. Choose Check Account when ready." }
        }
    }

    func signOut() async {
        guard !isFixture, let ipatool, !busy else { return }
        do {
            try await background { try ipatool.signOut() }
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
        guard busy else { return }
        task?.cancel()
        poll?.cancel()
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
