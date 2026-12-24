import Darwin
import Foundation
import Testing
@testable import LunaCore

/// A stand-in for ipatool that prints the real 2.8.3 prompts on its terminal.
private struct FakeHelper {
    let folder: URL
    var executable: URL { folder.appendingPathComponent("ipatool") }
    var received: URL { folder.appendingPathComponent("received") }
    var arguments: URL { folder.appendingPathComponent("arguments") }
    var environment: URL { folder.appendingPathComponent("environment") }

    init(_ body: String) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("luna-signin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try write(body)
    }

    func write(_ body: String) throws {
        let script = """
        #!/bin/sh
        printf '%s\\n' "$@" > '\(arguments.path)'
        /usr/bin/env > '\(environment.path)'
        \(body)
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    func signIn(limits: AccountSignIn.Limits = .init()) -> AccountSignIn {
        AccountSignIn(acquisition: AppleAcquisition(executable: executable, check: { _ in }), limits: limits)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [SignInProgress] = []
    func add(_ step: SignInProgress) { lock.withLock { steps.append(step) } }
    var all: [SignInProgress] { lock.withLock { steps } }
}

private final class Codes: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String]
    private(set) var asked = 0
    init(_ values: [String]) { self.values = values }
    func next() -> String? {
        lock.withLock {
            asked += 1
            return values.isEmpty ? nil : values.removeFirst()
        }
    }
}

private let password = "correct horse battery"
private let preparing = #"printf '%s\n' '{"level":"info","message":"preparing authentication; the first login may take a few minutes"}'"#

private func passwordStep(_ fake: FakeHelper) -> String {
    """
    printf 'enter password: '
    IFS= read -r secret
    printf '%s' "$secret" > '\(fake.received.path)'
    \(preparing)
    """
}

@Test func signsInWithATwoFactorCodeWithoutExposingThePassword() async throws {
    let fake = try FakeHelper("")
    defer { fake.remove() }
    try fake.write(passwordStep(fake) + """

    printf 'enter 2FA code: '
    IFS= read -r code
    printf '%s' "$code" >> '\(fake.received.path).code'
    if [ "$code" = "123456" ]; then
        printf '%s\\n' '{"level":"info","name":"Test Person","email":"person@example.invalid","success":true}'
    else
        printf '%s\\n' '{"level":"error","error":"apple did not complete verification; try a fresh 2FA code","success":false}'
        exit 1
    fi
    """)
    let recorder = Recorder()
    let result = try await fake.signIn().run(email: " person@example.invalid ", password: password,
                                             progress: recorder.add, code: { "123 456" })
    #expect(result.name == "Test Person")
    #expect(try String(contentsOf: fake.received, encoding: .utf8) == password)
    #expect(try String(contentsOf: fake.received.appendingPathExtension("code"), encoding: .utf8) == "123456")
    let arguments = try String(contentsOf: fake.arguments, encoding: .utf8)
    let environment = try String(contentsOf: fake.environment, encoding: .utf8)
    #expect(arguments == "--format\njson\nauth\nlogin\n--email=person@example.invalid\n")
    #expect(!arguments.contains(password) && !environment.contains(password))
    #expect(environment.contains("USER=") && environment.contains("LANG=") && environment.contains("TERM="))
    #expect(recorder.all.contains(.preparing))
    #expect(recorder.all.contains(.needsCode))
    #expect(recorder.all.last == .verifying)
}

@Test func signsInWithoutACodeOnATrustedMac() async throws {
    let fake = try FakeHelper("""
    printf 'enter password: '
    IFS= read -r secret
    printf '%s\\n' '{"level":"info","name":"Test Person","email":"person@example.invalid","success":true}'
    """)
    defer { fake.remove() }
    let recorder = Recorder()
    let result = try await fake.signIn().run(email: "person@example.invalid", password: password,
                                             progress: recorder.add, code: {
        Issue.record("No code should be requested")
        return nil
    })
    #expect(result.name == "Test Person")
    #expect(!recorder.all.contains(.needsCode))
}

@Test func reportsEachKindOfFailureFromIpatool() async throws {
    let cases: [(String, SignInFailure)] = [
        ("Your Apple Account or password was entered incorrectly.",
         .incorrectCredentials(appleMessage: "Your Apple Account or password was entered incorrectly.")),
        ("apple did not complete verification; try a fresh 2FA code", .codeRejected),
        (#"get Store authentication bag: failed to send http request: request failed: store HTTP transport: Get \"https://init.itunes.apple.com/bag.xml?ix=6\": dial tcp: lookup init.itunes.apple.com: i/o timeout"#, .network),
        ("account is disabled", .accountDisabled),
        ("failed to save account in keychain: user canceled", .keychain),
        ("apple requested a wait longer than 5m0s; try again later", .rateLimited),
    ]
    for (message, expected) in cases {
        let fake = try FakeHelper("""
        printf 'enter password: '
        IFS= read -r secret
        printf '%s\\n' '{"level":"error","error":"\(message)","success":false}'
        exit 1
        """)
        defer { fake.remove() }
        await #expect(throws: expected) {
            try await fake.signIn().run(email: "person@example.invalid", password: password,
                                        progress: { _ in }, code: { nil })
        }
    }
}

@Test func aWrongCodeIsReportedSoANewCodeCanBeRequested() async throws {
    let fake = try FakeHelper("""
    printf 'enter password: '
    IFS= read -r secret
    printf 'enter 2FA code: '
    IFS= read -r code
    printf '%s\\n' '{"level":"error","error":"apple did not complete verification; try a fresh 2FA code","success":false}'
    exit 1
    """)
    defer { fake.remove() }
    await #expect(throws: SignInFailure.codeRejected) {
        try await fake.signIn().run(email: "person@example.invalid", password: password,
                                    progress: { _ in }, code: { "000000" })
    }
    #expect(SignInFailure.codeRejected.canRetryAsIs)
    await #expect(throws: SignInFailure.codeFormat) {
        try await fake.signIn().run(email: "person@example.invalid", password: password,
                                    progress: { _ in }, code: { "12345" })
    }
}

@Test func aWrongCodeAsksForAnotherCodeInTheSameSession() async throws {
    let fake = try FakeHelper("""
    printf 'enter password: '
    IFS= read -r secret
    printf 'enter 2FA code: '
    IFS= read -r code
    printf 'invalid 2FA code, please try again: '
    IFS= read -r code
    if [ "$code" = "222222" ]; then
        printf '%s\\n' '{"level":"info","name":"Test Person","success":true}'
    else
        printf '%s\\n' '{"level":"error","error":"invalid or expired 2FA code","success":false}'
        exit 1
    fi
    """)
    defer { fake.remove() }
    let recorder = Recorder()
    let codes = Codes(["111111", "222222"])
    let result = try await fake.signIn().run(email: "person@example.invalid", password: password,
                                             progress: recorder.add, code: { codes.next() })
    #expect(result.name == "Test Person")
    #expect(codes.asked == 2)
    let prompts = recorder.all.filter { $0 == .needsCode || $0 == .wrongCode }
    #expect(prompts == [.needsCode, .wrongCode])
    // After its last try ipatool can report that a code is still wanted.
    #expect(SignInFailure.classify("auth code is required") == .codeRejected)
}

@Test func cancellingAtTheCodeStepStopsIpatool() async throws {
    let fake = try FakeHelper("""
    printf '%s' "$$" > '\(FileManager.default.temporaryDirectory.path)/luna-signin-cancel-pid'
    printf 'enter password: '
    IFS= read -r secret
    printf 'enter 2FA code: '
    IFS= read -r code
    sleep 30
    """)
    defer { fake.remove() }
    let pidFile = FileManager.default.temporaryDirectory.appendingPathComponent("luna-signin-cancel-pid")
    defer { try? FileManager.default.removeItem(at: pidFile) }
    await #expect(throws: CancellationError.self) {
        try await fake.signIn().run(email: "person@example.invalid", password: password,
                                    progress: { _ in }, code: { nil })
    }
    let pid = try #require(pid_t(try String(contentsOf: pidFile, encoding: .utf8)))
    #expect(kill(pid, 0) == -1)
}

@Test func aStalledSignInTimesOut() async throws {
    let fake = try FakeHelper("""
    printf 'enter password: '
    IFS= read -r secret
    sleep 600
    """)
    defer { fake.remove() }
    let limits = AccountSignIn.Limits(preparation: .milliseconds(600))
    let started = ContinuousClock.now
    await #expect(throws: SignInFailure.timedOut) {
        try await fake.signIn(limits: limits).run(email: "person@example.invalid", password: password,
                                                  progress: { _ in }, code: { nil })
    }
    // Well short of the helper's 10 minutes: Luna stopped it. A busy CI runner needed 19 seconds.
    #expect(ContinuousClock.now - started < .seconds(120))
}

@Test func aHelperThatStopsSilentlyIsUnexpected() async throws {
    let fake = try FakeHelper("exit 3")
    defer { fake.remove() }
    await #expect(throws: SignInFailure.unexpected("ipatool stopped without a message (status 3).")) {
        try await fake.signIn().run(email: "person@example.invalid", password: password,
                                    progress: { _ in }, code: { nil })
    }
    await #expect(throws: SignInFailure.incorrectCredentials(appleMessage: nil)) {
        try await fake.signIn().run(email: "  ", password: password, progress: { _ in }, code: { nil })
    }
}

@Test func classifiesMessagesAndKeepsPersonalDataOut() {
    #expect(SignInFailure.classify("2FA code must contain exactly six digits") == .codeFormat)
    #expect(SignInFailure.classify("apple returned no usable authentication response (HTTP 204): missing account credentials or unexpected status; try again later or from another network") == .appleUnavailable)
    #expect(SignInFailure.classify("prepare Apple authentication: load anisette assets: create macOS image workspace: mkdir /private/tmp/workspace: permission denied") == .preparationFailed)
    #expect(SignInFailure.classify("prepare Apple authentication: send anisette provisioning request: net/http: TLS handshake timeout") == .network)
    #expect(SignInFailure.classify("Apple requires action before sign-in can continue (Open: https://iforgot.apple.com/verify)")
        == .actionRequired(message: "Apple requires action before sign-in can continue (Open: https://iforgot.apple.com/verify)",
                           link: URL(string: "https://iforgot.apple.com/verify")))
    if case .actionRequired(_, let link) = SignInFailure.classify("Apple requires action before sign-in can continue (Open: https://example.com/phish)") {
        #expect(link == nil)
    } else {
        Issue.record("Expected an action-required failure")
    }
    let unknown = SignInFailure.classify("strange failure for person@example.invalid token=abc123 at +1 555 123 4567")
    #expect(unknown == .unexpected("strange failure for <email> token=<hidden> at <number>"))
    #expect(SignInFailure.classify("something went wrong") == .unexpected("something went wrong"))
    #expect(SignInFailure.network.suggestions.count >= 2)
    #expect(SignInFailure.incorrectCredentials(appleMessage: nil).helpLink?.host == "iforgot.apple.com")
}

@Test func outputReaderFindsPromptsMixedWithLogLines() {
    var reader = OutputReader()
    reader.append(#"enter password: {"level":"info","message":"preparing authentication; the first login may take a few minutes"}"# + "\r\n")
    reader.append(#"enter 2FA code: {"level":"info","name":"Test","success":true}"# + "\n")
    var events: [OutputReader.Event] = []
    while let event = reader.next() { events.append(event) }
    #expect(events == [.passwordPrompt, .preparing, .codePrompt, .success(name: "Test")])
}

@Test func helperEnvironmentLooksLikeANormalLaunchWithoutSecrets() {
    let environment = AppleAcquisition.helperEnvironment(
        ["USER": "person", "LOGNAME": "person", "SHELL": "/bin/zsh", "LANG": "fr_FR.UTF-8",
         "SSH_AUTH_SOCK": "/private/agent", "GITHUB_TOKEN": "secret"], terminal: true)
    #expect(environment["USER"] == "person")
    #expect(environment["LANG"] == "fr_FR.UTF-8")
    #expect(environment["TERM"] == "xterm-256color")
    #expect(environment["SSH_AUTH_SOCK"] == nil && environment["GITHUB_TOKEN"] == nil)
    #expect(AppleAcquisition.helperEnvironment([:])["LANG"]?.hasSuffix(".UTF-8") == true)
}

@Test func obviouslyWrongAccountNamesAreCaughtBeforeContactingApple() {
    for valid in ["name@icloud.com", "first.last+tag@example.co.uk", "+1 (555) 123-4567", "5551234567", " name@me.com "] {
        #expect(AccountSignIn.accountNameProblem(valid) == nil, "\(valid)")
    }
    #expect(AccountSignIn.accountNameProblem("") == .empty)
    for invalid in ["jibberish", "asdf jkl", "12345", "@icloud.com", "a@b@c.com", "name @icloud.com", "555-CALL-NOW"] {
        #expect(AccountSignIn.accountNameProblem(invalid) == .notEmailOrPhone, "\(invalid)")
    }
    for incomplete in ["name@", "name@icloud", "name@icloud.", "name@.com", "name@icloud.c0m"] {
        #expect(AccountSignIn.accountNameProblem(incomplete) == .incompleteEmail, "\(incomplete)")
    }
}

@Test func aCharacterSplitBetweenReadsIsKeptWhole() {
    let quote = Data("Apple said: “no”".utf8)
    // The opening quote is three bytes; cut after its first byte and after its second.
    let start = quote.firstIndex(of: 0xE2)!
    #expect(Terminal.completeUTF8Length(quote.prefix(upTo: start + 1)) == start)
    #expect(Terminal.completeUTF8Length(quote.prefix(upTo: start + 2)) == start)
    #expect(Terminal.completeUTF8Length(quote.prefix(upTo: start + 3)) == start + 3)
    #expect(Terminal.completeUTF8Length(quote) == quote.count)
    #expect(Terminal.completeUTF8Length(Data()) == 0)
}
