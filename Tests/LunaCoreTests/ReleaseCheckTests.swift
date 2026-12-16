import Foundation
import Testing
@testable import LunaCore

/// Test tokens are assembled at run time, so no token-shaped text is stored in the repository.
private func fineGrained(_ length: Int = 60) -> String { "github_" + "pat_" + String(repeating: "a", count: length) }
private func classic() -> String { "gh" + "p_" + String(repeating: "B", count: 36) }

private let releases = Data("""
    [{"tag_name":"v0.6.0","body":"## What's new\\n- Faster search","draft":false,"prerelease":false}]
    """.utf8)

/// Plays back one scripted response per request and records what was asked.
private final class Script: @unchecked Sendable {
    struct Step { var status = 200; var headers: [String: String] = [:]; var error: URLError? }

    private let lock = NSLock()
    private var steps: [Step]
    private var seen: [URLRequest] = []

    init(_ steps: [Step]) { self.steps = steps }
    var requests: [URLRequest] { lock.withLock { seen } }

    var transport: ReleaseTransport {
        { request in
            let step = self.lock.withLock {
                self.seen.append(request)
                return self.steps.isEmpty ? Step(status: 599) : self.steps.removeFirst()
            }
            if let error = step.error { throw error }
            let response = HTTPURLResponse(url: request.url!, statusCode: step.status, httpVersion: "HTTP/1.1",
                                           headerFields: step.headers)!
            return (step.status == 200 ? releases : Data(), response)
        }
    }
}

private func check(_ script: Script, token: ReleaseToken? = nil) async throws -> ReleaseOutcome {
    let repository = try #require(ReleaseRepository("sample/luna"))
    let current = try #require(SemanticVersion("0.5.0"))
    return try await repository.check(current: current, includingPrereleases: false, token: token,
                                      transport: script.transport)
}

private func failure(_ script: Script, token: ReleaseToken? = nil) async -> ReleaseCheckError? {
    do {
        _ = try await check(script, token: token)
        return nil
    } catch {
        return error as? ReleaseCheckError
    }
}

// MARK: Tokens

@Test func tokenAcceptsOnlyGitHubTokenShapes() throws {
    #expect(ReleaseToken("  \(fineGrained())\n")?.value == fineGrained())
    #expect(ReleaseToken(fineGrained())?.kind == .fineGrained)
    #expect(ReleaseToken(classic())?.kind == .classic)
    for bad in ["", "   ", "correct horse battery staple", "https://github.com/settings/tokens",
                "github_" + "pat_ has space" + String(repeating: "a", count: 30),
                "github_" + "pat_" + String(repeating: "a", count: 20) + "\nX-Evil: 1",
                "gh" + "o_" + String(repeating: "B", count: 36), "github_" + "pat_", fineGrained(300),
                "github_" + "pat_" + String(repeating: "é", count: 40)] {
        #expect(ReleaseToken(bad) == nil, "accepted \(bad.count) characters")
    }
}

@Test func tokenNeverDescribesItsValue() throws {
    let token = try #require(ReleaseToken(fineGrained()))
    var dumped = ""
    dump(token, to: &dumped)
    for text in [String(describing: token), String(reflecting: token), "\(token)", dumped] {
        #expect(!text.contains(String(repeating: "a", count: 8)))
    }
}

// MARK: Lookup and fallback

@Test func tokenIsSentOnlyToGitHubAndAWorkingTokenNeedsOneRequest() async throws {
    let token = try #require(ReleaseToken(fineGrained()))
    let script = Script([.init()])
    let outcome = try await check(script, token: token)
    #expect(outcome.release?.tag == "v0.6.0")
    #expect(outcome.tokenProblem == nil)
    #expect(script.requests.count == 1)
    #expect(script.requests.first?.url?.scheme == "https")
    #expect(script.requests.first?.url?.host == "api.github.com")
    #expect(script.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer \(token.value)")
}

@Test func aRejectedTokenFallsBackToAnAnonymousCheck() async throws {
    let script = Script([.init(status: 401), .init()])
    let outcome = try await check(script, token: ReleaseToken(fineGrained()))
    #expect(outcome.release?.tag == "v0.6.0")
    #expect(outcome.tokenProblem == .rejected)
    #expect(script.requests.count == 2)
    #expect(script.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
}

@Test(arguments: [
    (401, [String: String](), ReleaseCheckError.tokenRejected),
    (404, [:], .tokenNoAccess),
    (403, ["X-RateLimit-Remaining": "41"], .tokenNoAccess),
])
func whenBothRequestsFailTheTokenProblemIsReported(status: Int, headers: [String: String],
                                                   expected: ReleaseCheckError) async {
    let script = Script([.init(status: status, headers: headers), .init(status: 404)])
    #expect(await failure(script, token: ReleaseToken(fineGrained())) == expected)
    #expect(script.requests.count == 2)
}

@Test func withoutATokenAPrivateRepositoryIsNotVisible() async {
    let script = Script([.init(status: 404)])
    #expect(await failure(script) == .notVisible)
    #expect(script.requests.count == 1)
    #expect(script.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
}

@Test func aPublicRepositoryNeedsNoToken() async throws {
    let outcome = try await check(Script([.init()]))
    #expect(outcome.release?.tag == "v0.6.0")
    #expect(outcome.tokenProblem == nil)
}

@Test func aRateLimitOnTheTokenRequestSurvivesAFailedFallback() async {
    let script = Script([.init(status: 429, headers: ["Retry-After": "30"]), .init(status: 404)])
    guard case .rateLimited = await failure(script, token: ReleaseToken(fineGrained())) else {
        Issue.record("expected the rate limit to be reported")
        return
    }
}

@Test func aServerErrorOnTheTokenRequestDoesNotBlameTheToken() async throws {
    let outcome = try await check(Script([.init(status: 502), .init()]), token: ReleaseToken(fineGrained()))
    #expect(outcome.release != nil)
    #expect(outcome.tokenProblem == nil)
}

@Test func offlineDoesNotRetry() async {
    let script = Script([.init(error: URLError(.notConnectedToInternet))])
    #expect(await failure(script, token: ReleaseToken(fineGrained())) == .offline)
    #expect(script.requests.count == 1)
}

@Test func tokenCreationPageIsPrefilledForReadOnlyAccess() throws {
    let repository = try #require(ReleaseRepository("sample/luna"))
    let url = repository.tokenCreationURL
    #expect(url.scheme == "https")
    #expect(url.host == "github.com")
    #expect(url.path == "/settings/personal-access-tokens/new")
    let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems ?? []).map { ($0.name, $0.value ?? "") })
    #expect(items["name"] == "Luna update check")
    #expect(items["target_name"] == "sample")
    #expect(items["expires_in"] == "366")
    #expect(items["contents"] == "read")
    #expect(items["description"]?.contains("sample/luna") == true)
    #expect(items.count == 5)
}

@Test func skippingAReleaseMatchesThatVersionOnly() throws {
    let release = LunaRelease(tag: "v0.5.1", notes: "", url: try #require(URL(string: "https://github.com/sample/luna")),
                              isPrerelease: false, publishedAt: nil)
    #expect(release.isSkipped(by: "v0.5.1"))
    #expect(release.isSkipped(by: "0.5.1"))
    #expect(!release.isSkipped(by: "v0.5.0"))
    #expect(!release.isSkipped(by: nil))
    #expect(!release.isSkipped(by: "junk"))
}

// MARK: Release notes

@Test func releaseNotesBecomeHeadingsListsAndParagraphs() {
    let source = """
    ## What's new

    - Faster search
    * Second item
    1. Numbered item

    A paragraph that
    wraps across lines.

    ```sh
    ./run
    ```
    <!-- a comment -->
    ### Fixes
    """
    #expect(ReleaseNotes.blocks(source) == [
        .heading("What's new"), .bullet("Faster search"), .bullet("Second item"), .bullet("Numbered item"),
        .paragraph("A paragraph that wraps across lines."), .paragraph("./run"), .heading("Fixes"),
    ])
}

@Test func releaseNotesStopBeforeTheInstallSection() {
    let source = "- One change\r\n\r\n<!-- install -->\r\n## Install\r\nOpen the disk image."
    #expect(ReleaseNotes.blocks(source) == [.bullet("One change")])
}

@Test(arguments: ["", "\n\n", "<!-- install -->\n## Install", "<!-- only a comment -->"])
func releaseNotesWithoutChangesProduceNothing(source: String) {
    #expect(ReleaseNotes.blocks(source).isEmpty)
}

@Test func releaseNotesAreBounded() {
    #expect(ReleaseNotes.blocks(String(repeating: "- item\n", count: 500)).count == 200)
}

@Test func releaseNoteLinksAreNotClickable() {
    let text = ReleaseNotes.inline("see [here](https://example.invalid) **now** <https://example.invalid>")
    #expect(String(text.characters).hasPrefix("see here now"))
    #expect(text.runs.allSatisfy { $0.link == nil && $0.imageURL == nil })
}

@Test func aBetaTestBuildIsOfferedItsStableRelease() throws {
    let beta = try #require(SemanticVersion("1.2.0-beta.1"))
    let stable = try #require(SemanticVersion("v1.2.0"))
    #expect(beta < stable)
    #expect(try #require(SemanticVersion("1.2.0-beta.2")) < stable)
    #expect(try #require(SemanticVersion("1.1.2")) < beta)
    let repository = try #require(ReleaseRepository("sample/luna"))
    let rows = Data("""
        [{"tag_name":"v1.2.0","body":"Stable","draft":false,"prerelease":false}]
        """.utf8)
    let offered = try repository.select(rows, current: beta, includingPrereleases: false)
    #expect(offered?.tag == "v1.2.0")
}
