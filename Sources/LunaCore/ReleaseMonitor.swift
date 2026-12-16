import Foundation
import Observation

/// Decides when Luna looks for its own releases, what it tells the person and which token it uses.
/// It never downloads or installs anything.
@MainActor
@Observable
public final class ReleaseMonitor {
    public enum Source: Sendable {
        /// At launch or on the daily schedule: quiet unless there is something to act on.
        case automatic
        /// The menu command: always answers.
        case menu
        /// Settings shows the result in place.
        case settings
    }

    public enum Status: Equatable, Sendable {
        case idle, checking, current, available(LunaRelease), failed(String)
    }

    public enum TokenState: Equatable, Sendable {
        case unknown, none, saved(ReleaseToken.Kind), unreadable(String)
    }

    private enum Key {
        static let automatic = "lunaReleaseAutomatic"
        static let earlierFrequency = "lunaReleaseFrequency"
        static let prereleases = "lunaReleasePrereleases"
        static let skipped = "lunaReleaseSkipped"
        static let tokenNotice = "lunaReleaseTokenNoticeShown"
        static let accessNotice = "lunaReleaseAccessNoticeShown"
    }

    public private(set) var status = Status.idle
    public private(set) var checkedAt: Date?
    /// A release waiting to be shown to the person.
    public private(set) var pending: LunaRelease?
    /// A short message waiting to be shown to the person.
    public private(set) var notice: String?
    public private(set) var tokenState = TokenState.unknown
    public private(set) var tokenProblem: ReleaseTokenProblem?
    /// The result of the latest attempt to save or remove a token.
    public private(set) var tokenMessage: String?
    public private(set) var skippedTag: String?

    public let repository: ReleaseRepository?
    public let version: SemanticVersion?
    private let versionText: String

    public var checksAutomatically: Bool {
        didSet {
            defaults.set(checksAutomatically, forKey: Key.automatic)
            if checksAutomatically { checkIfDue() }
        }
    }

    public var includesPrereleases: Bool {
        didSet {
            guard includesPrereleases != oldValue else { return }
            defaults.set(includesPrereleases, forKey: Key.prereleases)
            stop()
            check(.settings)
        }
    }

    @ObservationIgnored public var onAutomaticRelease: @MainActor (LunaRelease) -> Void = { _ in }
    @ObservationIgnored private let store: any ReleaseTokenStoring
    @ObservationIgnored private let transport: ReleaseTransport
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var source = Source.automatic
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var retryAfter: Date?
    /// One Keychain read per launch, so a refused prompt isn't repeated behind the person's back.
    @ObservationIgnored private var cachedToken: ReleaseToken??

    public init(repository: ReleaseRepository?, version: SemanticVersion?, versionText: String? = nil,
                store: any ReleaseTokenStoring, transport: @escaping ReleaseTransport = ReleaseRepository.network,
                defaults: UserDefaults = .standard) {
        self.repository = repository
        self.version = version
        self.versionText = versionText ?? version?.description ?? "unknown"
        self.store = store
        self.transport = transport
        self.defaults = defaults
        checksAutomatically = defaults.object(forKey: Key.automatic) as? Bool
            ?? (defaults.string(forKey: Key.earlierFrequency) != CheckFrequency.manual.rawValue)
        includesPrereleases = defaults.bool(forKey: Key.prereleases)
        skippedTag = defaults.string(forKey: Key.skipped)
    }

    public var isConfigured: Bool { repository != nil && version != nil }
    public var isChecking: Bool { status == .checking }

    // MARK: Checking

    public func checkAtLaunch() {
        if checksAutomatically { check(.automatic) }
    }

    /// For a Luna left open: once a day, retrying a failure no more than hourly.
    public func checkIfDue(now: Date = .now) {
        guard checksAutomatically,
              CheckFrequency.daily.isDue(lastCheck: checkedAt, now: now),
              lastAttempt.map({ now.timeIntervalSince($0) > 3_600 }) ?? true else { return }
        check(.automatic)
    }

    public func check(_ source: Source) {
        guard let repository, let version else {
            if source == .menu { notice = "This build of Luna has no release repository to check." }
            return
        }
        if task != nil {
            // Someone asking while a quiet check runs still gets an answer.
            if source != .automatic { self.source = source }
            return
        }
        if let retryAfter, retryAfter > .now {
            let message = ReleaseCheckError.rateLimited(retryAfter).localizedDescription
            status = .failed(message)
            if source == .menu { notice = message }
            return
        }
        self.source = source
        lastAttempt = .now
        status = .checking
        let prereleases = includesPrereleases
        let transport = self.transport
        task = Task {
            let token = await loadToken(retryingFailure: source != .automatic)
            do {
                let outcome = try await repository.check(current: version, includingPrereleases: prereleases,
                                                         token: token, transport: transport)
                guard !Task.isCancelled else { return }
                finish(outcome)
            } catch {
                guard !Task.isCancelled else { return }
                finish(error)
            }
            task = nil
        }
    }

    public func waitForCheck() async { await task?.value }

    private func stop() {
        task?.cancel()
        task = nil
        checkedAt = nil
        lastAttempt = nil
        pending = nil
        status = .idle
    }

    private func finish(_ outcome: ReleaseOutcome) {
        checkedAt = .now
        retryAfter = nil
        tokenProblem = outcome.tokenProblem
        guard let release = outcome.release else {
            status = .current
            pending = nil
            if source == .menu { notice = "Luna \(versionText) is up to date." }
            return
        }
        status = .available(release)
        switch source {
        case .automatic:
            guard !release.isSkipped(by: skippedTag) else { return }
            pending = release
            onAutomaticRelease(release)
        case .menu:
            pending = release
        case .settings:
            break
        }
    }

    private func finish(_ error: Error) {
        let failure = error as? ReleaseCheckError
        if case .rateLimited(let retry) = failure { retryAfter = retry ?? Date.now.addingTimeInterval(60) }
        tokenProblem = switch failure {
        case .tokenRejected: .rejected
        case .tokenNoAccess: .noAccess
        default: nil
        }
        let message = error.localizedDescription
        status = .failed(message)
        switch source {
        case .menu:
            notice = message
        case .settings:
            break
        case .automatic:
            // Two failures would stop update alerts for good, so each is mentioned once.
            switch failure {
            case .tokenRejected, .tokenNoAccess: noticeOnce(message, key: Key.tokenNotice)
            case .notVisible where tokenState == .none: noticeOnce(message, key: Key.accessNotice)
            default: break
            }
        }
    }

    private func noticeOnce(_ message: String, key: String) {
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        notice = message
    }

    // MARK: Alert choices

    public func skip(_ release: LunaRelease) {
        skippedTag = release.tag
        defaults.set(release.tag, forKey: Key.skipped)
        pending = nil
    }

    public func alertAgain() {
        skippedTag = nil
        defaults.removeObject(forKey: Key.skipped)
    }

    /// Closes the alert. The next launch or daily check offers the release again.
    public func remindLater() { pending = nil }

    public func clearNotice() { notice = nil }

    // MARK: Token

    /// Reads the Keychain once so Settings can say whether a token is saved.
    public func refreshTokenState() async { _ = await loadToken(retryingFailure: true) }

    @discardableResult
    public func saveToken(_ raw: String) async -> Bool {
        guard let token = ReleaseToken(raw) else {
            tokenMessage = "That isn’t a GitHub access token. It starts with github_pat_ (recommended) or ghp_."
            return false
        }
        let store = self.store
        do {
            try await Task.detached { try store.save(token) }.value
        } catch {
            tokenMessage = error.localizedDescription
            return false
        }
        cachedToken = .some(token)
        tokenState = .saved(token.kind)
        tokenMessage = "Token saved in your Keychain."
        defaults.removeObject(forKey: Key.tokenNotice)
        defaults.removeObject(forKey: Key.accessNotice)
        stop()
        check(.settings)
        return true
    }

    public func removeToken() async {
        let store = self.store
        do {
            try await Task.detached { try store.delete() }.value
        } catch {
            tokenMessage = error.localizedDescription
            return
        }
        cachedToken = .some(nil)
        tokenState = .none
        tokenProblem = nil
        tokenMessage = "Token removed."
        defaults.removeObject(forKey: Key.tokenNotice)
        stop()
    }

    private func loadToken(retryingFailure: Bool) async -> ReleaseToken? {
        if let cachedToken {
            if case .unreadable = tokenState, retryingFailure {} else { return cachedToken }
        }
        let store = self.store
        do {
            // The Keychain may show a prompt, so it is read away from the interface.
            let token = try await Task.detached { try store.load() }.value
            cachedToken = .some(token)
            tokenState = token.map { .saved($0.kind) } ?? .none
            return token
        } catch {
            cachedToken = .some(nil)
            tokenState = .unreadable(error.localizedDescription)
            return nil
        }
    }
}
