import Foundation
import Testing
@testable import LunaCore

private func token(_ letter: String = "a") -> String { "github_" + "pat_" + String(repeating: letter, count: 60) }

private final class MemoryStore: ReleaseTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: ReleaseToken?
    private var reads = 0
    private let readFailure: ReleaseTokenStoreError?

    init(_ saved: String? = nil, readFailure: ReleaseTokenStoreError? = nil) {
        self.saved = saved.flatMap(ReleaseToken.init)
        self.readFailure = readFailure
    }

    var current: ReleaseToken? { lock.withLock { saved } }
    var loadCount: Int { lock.withLock { reads } }
    func load() throws -> ReleaseToken? {
        try lock.withLock {
            reads += 1
            if let readFailure { throw readFailure }
            return saved
        }
    }
    func save(_ token: ReleaseToken) throws { lock.withLock { saved = token } }
    func delete() throws { lock.withLock { saved = nil } }
}

/// Answers by whether the request carries a token, like a private or public repository would.
private final class Server: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var anonymous = 200
    var authorized = 200
    var tag = "v0.6.0"

    var requestCount: Int { lock.withLock { count } }

    var transport: ReleaseTransport {
        { request in
            let (status, tag) = self.lock.withLock {
                self.count += 1
                return (request.value(forHTTPHeaderField: "Authorization") == nil ? self.anonymous : self.authorized,
                        self.tag)
            }
            let body = Data(#"[{"tag_name":"\#(tag)","body":"- Change","draft":false,"prerelease":false}]"#.utf8)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: nil)!
            return (status == 200 ? body : Data(), response)
        }
    }
}

/// A throwaway preferences domain, removed when the test ends.
@MainActor private func withDefaults(_ body: @MainActor (UserDefaults) async throws -> Void) async throws {
    let name = "luna-release-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try await body(defaults)
}

@MainActor private func monitor(_ server: Server, _ defaults: UserDefaults,
                                store: MemoryStore = MemoryStore()) throws -> ReleaseMonitor {
    let repository: ReleaseRepository = try #require(ReleaseRepository("sample/luna"))
    let version: SemanticVersion = try #require(SemanticVersion("0.5.0"))
    return ReleaseMonitor(repository: repository, version: version, store: store,
                          transport: server.transport, defaults: defaults)
}

@MainActor private func launch(_ monitor: ReleaseMonitor) async {
    monitor.checkAtLaunch()
    await monitor.waitForCheck()
}

@Test @MainActor func aLaunchCheckAlertsForANewerRelease() async throws {
    try await withDefaults { defaults in
        let model = try monitor(Server(), defaults)
        var announced: [String] = []
        model.onAutomaticRelease = { announced.append($0.tag) }
        await launch(model)
        #expect(model.pending?.tag == "v0.6.0")
        #expect(announced == ["v0.6.0"])
        #expect(model.notice == nil)
    }
}

@Test @MainActor func automaticChecksCanBeTurnedOffAndStayOff() async throws {
    try await withDefaults { defaults in
        let server = Server()
        let first = try monitor(server, defaults)
        #expect(first.checksAutomatically)
        first.checksAutomatically = false
        let second = try monitor(server, defaults)
        await launch(second)
        second.checkIfDue()
        await second.waitForCheck()
        #expect(server.requestCount == 0)
        #expect(!second.checksAutomatically)
    }
}

@Test @MainActor func anEarlierManualOnlyChoiceStaysOff() async throws {
    try await withDefaults { defaults in
        defaults.set(CheckFrequency.manual.rawValue, forKey: "lunaReleaseFrequency")
        let model = try monitor(Server(), defaults)
        #expect(!model.checksAutomatically)
    }
}

@Test @MainActor func aSkippedVersionStaysQuietUntilAskedFor() async throws {
    try await withDefaults { defaults in
        let server = Server()
        let first = try monitor(server, defaults)
        await launch(first)
        first.skip(try #require(first.pending))
        #expect(first.pending == nil)

        let second = try monitor(server, defaults)
        await launch(second)
        #expect(second.pending == nil)
        #expect(second.skippedTag == "v0.6.0")

        second.check(.menu)
        await second.waitForCheck()
        #expect(second.pending?.tag == "v0.6.0")

        second.alertAgain()
        #expect(second.skippedTag == nil)
        let third = try monitor(server, defaults)
        await launch(third)
        #expect(third.pending?.tag == "v0.6.0")
    }
}

@Test @MainActor func aVersionNewerThanTheSkippedOneAlertsAgain() async throws {
    try await withDefaults { defaults in
        let server = Server()
        let first = try monitor(server, defaults)
        await launch(first)
        first.skip(try #require(first.pending))
        server.tag = "v0.6.1"
        let second = try monitor(server, defaults)
        await launch(second)
        #expect(second.pending?.tag == "v0.6.1")
    }
}

@Test @MainActor func remindLaterDismissesWithoutSkipping() async throws {
    try await withDefaults { defaults in
        let model = try monitor(Server(), defaults)
        await launch(model)
        model.remindLater()
        #expect(model.pending == nil)
        #expect(model.skippedTag == nil)
    }
}

@Test @MainActor func anExpiredTokenIsReportedOncePerToken() async throws {
    try await withDefaults { defaults in
        let server = Server()
        server.authorized = 401
        server.anonymous = 404
        let store = MemoryStore(token())
        let first = try monitor(server, defaults, store: store)
        await launch(first)
        #expect(first.notice == ReleaseCheckError.tokenRejected.errorDescription)
        first.clearNotice()
        #expect(first.notice == nil)

        let second = try monitor(server, defaults, store: store)
        await launch(second)
        #expect(second.notice == nil)

        #expect(await second.saveToken(token("b")))
        await second.waitForCheck()
        second.clearNotice()
        let third = try monitor(server, defaults, store: store)
        await launch(third)
        #expect(third.notice != nil)
    }
}

@Test @MainActor func aPrivateRepositoryWithoutATokenIsMentionedOnce() async throws {
    try await withDefaults { defaults in
        let server = Server()
        server.anonymous = 404
        let first = try monitor(server, defaults)
        await launch(first)
        #expect(first.notice == ReleaseCheckError.notVisible.errorDescription)
        #expect(first.tokenState == .none)
        let second = try monitor(server, defaults)
        await launch(second)
        #expect(second.notice == nil)
    }
}

@Test @MainActor func anOrdinaryAutomaticFailureIsQuiet() async throws {
    try await withDefaults { defaults in
        let server = Server()
        server.anonymous = 500
        let model = try monitor(server, defaults)
        await launch(model)
        #expect(model.notice == nil)
        let message = try #require(ReleaseCheckError.unavailable.errorDescription)
        #expect(model.status == .failed(message))
    }
}

@Test @MainActor func aRefusedKeychainChecksAnonymouslyAndDoesNotAskAgain() async throws {
    try await withDefaults { defaults in
        let server = Server()
        let store = MemoryStore(readFailure: .denied)
        let model = try monitor(server, defaults, store: store)
        await launch(model)
        #expect(model.pending?.tag == "v0.6.0")
        let reason = try #require(ReleaseTokenStoreError.denied.errorDescription)
        #expect(model.tokenState == .unreadable(reason))
        model.check(.automatic)
        await model.waitForCheck()
        #expect(store.loadCount == 1)
        // A check the person asks for may try the Keychain again.
        model.check(.menu)
        await model.waitForCheck()
        #expect(store.loadCount == 2)
    }
}

@Test @MainActor func onlyAUsableTokenIsSaved() async throws {
    try await withDefaults { defaults in
        let store = MemoryStore()
        let model = try monitor(Server(), defaults, store: store)
        #expect(await !model.saveToken("my password"))
        #expect(store.current == nil)
        #expect(model.tokenMessage != nil)
        #expect(await model.saveToken("  \(token())\n"))
        await model.waitForCheck()
        #expect(store.current?.value == token())
        #expect(model.tokenState == .saved(.fineGrained))
        await model.removeToken()
        #expect(store.current == nil)
        #expect(model.tokenState == .none)
    }
}

@Test @MainActor func aCheckFromTheMenuReportsEveryResult() async throws {
    try await withDefaults { defaults in
        let server = Server()
        server.tag = "v0.5.0"
        let model = try monitor(server, defaults)
        model.check(.menu)
        await model.waitForCheck()
        #expect(model.notice == "Luna 0.5.0 is up to date.")
        server.anonymous = 500
        model.clearNotice()
        model.check(.menu)
        await model.waitForCheck()
        #expect(model.notice == ReleaseCheckError.unavailable.errorDescription)
    }
}

@Test @MainActor func aCheckFromSettingsStaysInSettings() async throws {
    try await withDefaults { defaults in
        let model = try monitor(Server(), defaults)
        model.check(.settings)
        await model.waitForCheck()
        #expect(model.pending == nil)
        #expect(model.notice == nil)
        guard case .available(let release) = model.status else {
            Issue.record("expected an available release")
            return
        }
        #expect(release.tag == "v0.6.0")
    }
}
