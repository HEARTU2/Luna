import Darwin
import Foundation

/// Where a sign-in attempt is, for the interface.
public enum SignInProgress: Sendable, Equatable {
    /// ipatool is starting.
    case starting
    /// ipatool is setting up Apple authentication on this Mac. The first time can take minutes.
    case preparing
    /// The password or code has been sent and Luna is waiting for Apple.
    case verifying
    /// Apple asked for a two-factor code.
    case needsCode
    /// Apple didn't accept the last code, and ipatool is asking for another.
    case wrongCode
}

/// Why a sign-in didn't finish, in terms a person can act on.
public enum SignInFailure: Error, Equatable, Sendable {
    /// Apple rejected the email or password. `appleMessage` is Apple's own wording when it gave one.
    case incorrectCredentials(appleMessage: String?)
    /// Apple didn't accept the two-factor code. A wrong password can also end here.
    case codeRejected
    /// The code wasn't six digits.
    case codeFormat
    case accountDisabled
    /// Apple wants something done on its website first.
    case actionRequired(message: String, link: URL?)
    case network
    case appleUnavailable
    case rateLimited
    /// Signing in worked but the session couldn't be kept in the login Keychain.
    case keychain
    /// ipatool couldn't set up Apple authentication on this Mac.
    case preparationFailed
    case helperUnavailable
    case timedOut
    case unexpected(String)
}

extension SignInFailure: LocalizedError {
    public var title: String {
        switch self {
        case .incorrectCredentials: "The email or password is incorrect"
        case .codeRejected: "Apple didn’t accept the sign-in"
        case .codeFormat: "Enter the 6-digit code"
        case .accountDisabled: "This Apple Account is locked or disabled"
        case .actionRequired: "Apple needs you to do something first"
        case .network: "Luna can’t reach Apple"
        case .appleUnavailable: "Apple’s sign-in service didn’t respond"
        case .rateLimited: "Too many attempts"
        case .keychain: "Luna couldn’t save the sign-in"
        case .preparationFailed: "Sign-in couldn’t be set up on this Mac"
        case .helperUnavailable: "Luna’s sign-in tool isn’t ready"
        case .timedOut: "Sign-in took too long"
        case .unexpected: "Sign-in didn’t finish"
        }
    }

    public var explanation: String {
        switch self {
        case .incorrectCredentials(let message):
            (message.map { "Apple said: “\($0)” " } ?? "") +
                "Check the email address or phone number and the password for your Apple Account, then try again."
        case .codeRejected:
            "Either the email or password is wrong, or the code was wrong or expired. Apple asks for a code before it checks the password, and it doesn’t say which part failed."
        case .codeFormat:
            "Verification codes are exactly six digits."
        case .accountDisabled:
            "Apple won’t sign in to this account until it is unlocked. This often follows several wrong passwords or codes."
        case .actionRequired(let message, _):
            message
        case .network:
            "The connection to Apple’s sign-in servers failed. Nothing was sent to Apple, so your password wasn’t checked."
        case .appleUnavailable:
            "Apple’s servers answered with an error or no usable response. This is usually temporary."
        case .rateLimited:
            "Apple asked Luna to wait before trying again."
        case .keychain:
            "Apple accepted the sign-in, but macOS didn’t let ipatool keep it in your login Keychain."
        case .preparationFailed:
            "Before the first sign-in, ipatool sets up Apple authentication on this Mac, and that step failed."
        case .helperUnavailable:
            "Luna couldn’t start its verified copy of ipatool."
        case .timedOut:
            "Apple didn’t finish answering in time."
        case .unexpected:
            "ipatool stopped with a message Luna doesn’t recognize."
        }
    }

    /// Steps the person can take, in order.
    public var suggestions: [String] {
        switch self {
        case .incorrectCredentials:
            [
                "Use the email address or phone number you use for the App Store.",
                "Check that Caps Lock is off.",
                "If you’re not sure of the password, reset it at iforgot.apple.com, then sign in here with the new one.",
            ]
        case .codeRejected:
            [
                "Check the email and password first: if no code popped up on any of your devices, they may be wrong. Choose Edit Details.",
                "If a code did pop up, choose Send a New Code and type the newest code within about 30 seconds.",
                "After several failures, wait 15 minutes. Apple can lock sign-in for a while after repeated attempts.",
            ]
        case .codeFormat:
            ["Type all six digits without spaces."]
        case .accountDisabled:
            [
                "Go to iforgot.apple.com and follow Apple’s steps to unlock the account.",
                "Wait until you can sign in on your iPhone or at account.apple.com, then try again here.",
            ]
        case .actionRequired:
            ["Open Apple’s page, finish what it asks, then sign in again here."]
        case .network:
            [
                "Check that this Mac is online.",
                "If you use a VPN, content filter or custom DNS, turn it off briefly or allow Apple’s servers, then try again.",
                "Public or work networks sometimes block Apple’s sign-in servers. Try another network.",
            ]
        case .appleUnavailable:
            [
                "Wait a few minutes and try again.",
                "If it continues, check Apple’s System Status page.",
            ]
        case .rateLimited:
            ["Wait about 15 minutes before signing in again."]
        case .keychain:
            [
                "If macOS asked whether ipatool may use the Keychain, sign in again and choose Always Allow.",
                "Make sure you’re signed in to this Mac normally, not through Screen Sharing or SSH only.",
                "Restart this Mac if the Keychain seems locked, then try again.",
            ]
        case .preparationFailed:
            [
                "Check that this Mac is online, then try again. The first sign-in can take a few minutes.",
                "If it fails again, restart this Mac and try once more.",
            ]
        case .helperUnavailable:
            ["Open Settings › Installation and check that ipatool shows Ready, then try again."]
        case .timedOut:
            ["Try again on a stable connection. The first sign-in on a Mac can take several minutes."]
        case .unexpected:
            ["Try again. If it happens again, copy the details below and include them when you ask for help."]
        }
    }

    /// A page that helps, if there is one.
    public var helpLink: URL? {
        switch self {
        case .actionRequired(_, let link): link
        case .incorrectCredentials, .accountDisabled: URL(string: "https://iforgot.apple.com")
        case .appleUnavailable: URL(string: "https://www.apple.com/support/systemstatus/")
        case .codeRejected: URL(string: "https://www.icloud.com")
        default: nil
        }
    }

    /// ipatool's own message, with anything personal removed, for a support request.
    public var technicalDetail: String? {
        switch self {
        case .unexpected(let detail): detail
        case .actionRequired(let message, _): message
        case .incorrectCredentials(let message): message
        default: nil
        }
    }

    public var errorDescription: String? { title + ". " + explanation }

    /// Whether trying again with the same email and password makes sense without changing anything.
    public var canRetryAsIs: Bool {
        switch self {
        case .codeRejected, .network, .appleUnavailable, .timedOut, .preparationFailed, .keychain, .unexpected: true
        default: false
        }
    }

    /// Turns an ipatool error message into a failure. Unknown messages keep a cleaned copy.
    public static func classify(_ message: String) -> SignInFailure {
        let detail = message.lowercased()
        func has(_ fragments: String...) -> Bool { fragments.contains(where: detail.contains) }

        if has("did not complete verification", "invalid 2fa", "invalid or expired", "fresh 2fa code",
               "auth code is required") {
            return .codeRejected
        }
        if has("2fa code must contain") { return .codeFormat }
        if has("account is disabled", "account has been disabled", "account is locked", "has been locked") {
            return .accountDisabled
        }
        if has("requires action before sign-in", "apple requires action") {
            return .actionRequired(message: clean(message), link: appleLink(in: message))
        }
        if has("requested a wait", "too many requests") ||
            detail.range(of: #"\b429\b"#, options: .regularExpression) != nil {
            return .rateLimited
        }
        if has("keychain", "keyring") { return .keychain }
        if has("anisette", "prepare apple authentication", "provisioning") &&
            !has("no such host", "lookup ", "i/o timeout", "tls handshake", "network is unreachable") {
            return .preparationFailed
        }
        if has("no such host", "lookup ", "i/o timeout", "dial tcp", "network is unreachable",
               "connection refused", "connection reset", "tls handshake timeout", "failed to send http request",
               "internet connection appears to be offline", "no route to host") {
            return .network
        }
        if has("no usable authentication response", "service unavailable", "bad gateway", "gateway timeout",
               "unexpected response from apple", "unsupported authentication redirect", "too many authentication redirects") {
            return .appleUnavailable
        }
        if has("incorrect", "invalid credentials", "badlogin", "wrong password", "password is wrong",
               "password was entered", "not a valid apple") {
            let apple = clean(message)
            return .incorrectCredentials(appleMessage: looksLikeAppleWording(apple) ? apple : nil)
        }
        if has("password is required", "password cannot be empty") { return .incorrectCredentials(appleMessage: nil) }
        return .unexpected(clean(message))
    }

    /// Removes email addresses, phone-like numbers and tokens, and keeps the message short.
    static func clean(_ message: String) -> String {
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<email>"),
            (#"\+?\d[\d \-]{7,}\d"#, "<number>"),
            (#"(?i)(token|password|dsid|personid)[\"']?\s*[:=]\s*[\"']?[^\s\"',}]+"#, "$1=<hidden>"),
        ]
        for (pattern, replacement) in patterns {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return text.count > 400 ? String(text.prefix(400)) + "…" : text
    }

    private static func looksLikeAppleWording(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return text.count < 200 && text.contains(" ") && !lowered.contains("failed to") &&
            !lowered.contains("error=") && !lowered.hasPrefix("something went wrong")
    }

    /// The first https link on an Apple domain, which is the only kind Luna will offer to open.
    static func appleLink(in message: String) -> URL? {
        let pattern = #"https://[^\s)\"']+"#
        guard let range = message.range(of: pattern, options: .regularExpression),
              let url = URL(string: String(message[range])),
              let host = url.host?.lowercased(),
              host == "apple.com" || host.hasSuffix(".apple.com") else { return nil }
        return url
    }
}

/// Signs in to an Apple Account through ipatool's own interactive login. ipatool runs on a private
/// pseudo-terminal, the way it would in Terminal, so its two-factor prompt stays inside one Apple
/// sign-in. The password is written only to that terminal: it is never put in arguments, the
/// environment, a file or a log, and Luna keeps no copy after the attempt.
public struct AccountSignIn: Sendable {
    /// Why an entered account name can't be an Apple Account, checked before contacting Apple.
    /// Apple asks for a verification code before it checks the account, so this is the only
    /// point where obviously wrong input can be caught.
    public enum AccountNameProblem: Equatable, Sendable {
        case empty
        case notEmailOrPhone
        case incompleteEmail

        public var message: String {
            switch self {
            case .empty: "Enter the email address or phone number of your Apple Account."
            case .notEmailOrPhone: "That isn’t an email address or phone number. Apple Accounts use one of those, like name@icloud.com."
            case .incompleteEmail: "That email address looks incomplete. Check the part after the @, like icloud.com."
            }
        }
    }

    /// Accepts an email address (something@domain.tld) or a phone number (7 to 15 digits, optionally
    /// with +, spaces, dashes, dots or parentheses). Anything else can't be an Apple Account.
    public static func accountNameProblem(_ value: String) -> AccountNameProblem? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .empty }
        if name.contains("@") {
            let parts = name.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !name.contains(where: \.isWhitespace) else { return .notEmailOrPhone }
            let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
            guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }), let top = labels.last, top.count >= 2,
                  top.allSatisfy(\.isLetter) else { return .incompleteEmail }
            return nil
        }
        let allowed = Set("+0123456789 -().")
        let digits = name.filter(\.isASCII).filter(\.isNumber)
        guard name.allSatisfy(allowed.contains), name.dropFirst().allSatisfy({ $0 != "+" }),
              (7...15).contains(digits.count) else { return .notEmailOrPhone }
        return nil
    }

    public struct Limits: Sendable {
        /// From launch to the first answer from Apple. ipatool's first sign-in on a Mac prepares
        /// Apple authentication and can take minutes.
        public var preparation: Duration
        /// How long Luna waits for the person to enter a code.
        public var code: Duration
        /// From sending the code to Apple's answer.
        public var verification: Duration

        public init(preparation: Duration = .seconds(8 * 60), code: Duration = .seconds(10 * 60),
                    verification: Duration = .seconds(3 * 60)) {
            self.preparation = preparation
            self.code = code
            self.verification = verification
        }
    }

    public struct Result: Sendable, Equatable {
        /// The account holder's name as Apple reports it, for a friendly confirmation.
        public let name: String?
    }

    let acquisition: AppleAcquisition
    let limits: Limits

    public init(acquisition: AppleAcquisition, limits: Limits = Limits()) {
        self.acquisition = acquisition
        self.limits = limits
    }

    /// Runs one sign-in. `code` is asked for a two-factor code when Apple wants one; returning nil
    /// cancels. Cancelling the task stops ipatool.
    public func run(email: String, password: String,
                    progress: @escaping @Sendable (SignInProgress) -> Void,
                    code: @escaping @Sendable () async -> String?) async throws -> Result {
        let account = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty, !password.isEmpty else { throw SignInFailure.incorrectCredentials(appleMessage: nil) }
        let executable: URL
        do {
            executable = try acquisition.verifiedExecutable()
        } catch {
            throw SignInFailure.helperUnavailable
        }
        try Task.checkCancellation()
        progress(.starting)

        let terminal = try Terminal()
        defer { terminal.close() }
        let process = Process()
        process.executableURL = executable
        // `--email=` keeps an address that starts with a dash from being read as an option.
        process.arguments = ["--format", "json", "auth", "login", "--email=\(account)"]
        process.environment = AppleAcquisition.helperEnvironment(terminal: true)
        process.standardInput = terminal.childHandle
        process.standardOutput = terminal.childHandle
        process.standardError = terminal.childHandle
        do {
            try process.run()
        } catch {
            throw SignInFailure.helperUnavailable
        }
        // Luna keeps its copy of the child side open until the end. macOS drops output that hasn't been
        // read when the last copy closes, so a quick exit after the result would otherwise lose it.
        defer { Self.stop(process) }

        var reader = OutputReader()
        var deadline = ContinuousClock.now.advanced(by: limits.preparation)
        var sentPassword = false
        var sentEmail = false
        var sentCode = false
        var result: Result?
        var lastError: String?

        reading: while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw SignInFailure.timedOut }
            let chunk = terminal.read()
            if !chunk.isEmpty { reader.append(chunk) }
            while let event = reader.next() {
                switch event {
                case .passwordPrompt where !sentPassword:
                    try terminal.writeSecret(password)
                    sentPassword = true
                    progress(.verifying)
                case .passwordPrompt:
                    // Asked again within one run means ipatool rejected the input it got.
                    throw SignInFailure.incorrectCredentials(appleMessage: nil)
                case .emailPrompt where !sentEmail:
                    try terminal.writeSecret(account)
                    sentEmail = true
                case .emailPrompt:
                    throw SignInFailure.incorrectCredentials(appleMessage: nil)
                case .codePrompt:
                    // A second prompt in one run means the code before it was wrong.
                    progress(sentCode ? .wrongCode : .needsCode)
                    guard let entered = try await waitForCode(code) else { throw CancellationError() }
                    let digits = entered.filter(\.isNumber)
                    guard digits.count == 6 else { throw SignInFailure.codeFormat }
                    try terminal.writeSecret(digits)
                    sentCode = true
                    progress(.verifying)
                    deadline = ContinuousClock.now.advanced(by: limits.verification)
                case .preparing:
                    progress(.preparing)
                case .success(let name):
                    result = Result(name: name)
                case .failure(let message):
                    lastError = message
                }
            }
            if chunk.isEmpty {
                if terminal.isClosed || !process.isRunning {
                    // Collect whatever is left after the process ends.
                    let rest = terminal.read()
                    if !rest.isEmpty { reader.append(rest); continue reading }
                    reader.finish()
                    while let event = reader.next() {
                        if case .success(let name) = event { result = Result(name: name) }
                        if case .failure(let message) = event { lastError = message }
                    }
                    break reading
                }
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        let status = process.exitStatus(limit: .seconds(5))
        if let result, status == 0 || lastError == nil { return result }
        if let lastError { throw SignInFailure.classify(lastError) }
        throw SignInFailure.unexpected("ipatool stopped without a message (status \(status.map(String.init) ?? "unknown")).")
    }

    private func waitForCode(_ code: @escaping @Sendable () async -> String?) async throws -> String? {
        let limit = limits.code
        return try await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask { await code() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw SignInFailure.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return nil }
            return first
        }
    }

    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let grace = ContinuousClock.now.advanced(by: .seconds(1))
        while process.isRunning && ContinuousClock.now < grace { usleep(20_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitForExit(limit: .seconds(2))
    }
}

/// Splits ipatool's terminal output into prompts and JSON log lines. Prompts end without a newline,
/// and the next JSON line can follow on the same line, so prompts are matched anywhere.
struct OutputReader {
    enum Event: Equatable {
        case emailPrompt, passwordPrompt, codePrompt, preparing
        case success(name: String?)
        case failure(String)
    }

    private var buffer = ""
    private var finished = false
    private static let prompts: [(String, Event)] = [
        ("enter apple id", .emailPrompt),
        ("enter email", .emailPrompt),
        ("enter password:", .passwordPrompt),
        ("enter 2fa code:", .codePrompt),
        ("2fa code, please try again:", .codePrompt),
    ]

    mutating func append(_ text: String) { buffer += text.replacingOccurrences(of: "\r", with: "") }
    mutating func finish() { finished = true }

    mutating func next() -> Event? {
        while !buffer.isEmpty {
            let lowered = buffer.lowercased()
            var earliest: (Range<String.Index>, Event)?
            for (prompt, event) in Self.prompts {
                guard let range = lowered.range(of: prompt) else { continue }
                if earliest == nil || range.lowerBound < earliest!.0.lowerBound { earliest = (range, event) }
            }
            let newline = buffer.firstIndex(of: "\n")
            if let (range, event) = earliest, newline.map({ range.lowerBound < $0 }) ?? true {
                // Lowercasing ASCII prompts keeps offsets; map back through the distance.
                let end = buffer.index(buffer.startIndex,
                                       offsetBy: lowered.distance(from: lowered.startIndex, to: range.upperBound))
                if event == .emailPrompt {
                    // "enter Apple ID (email address or phone number): " ends at the colon.
                    guard let colon = buffer[end...].firstIndex(of: ":") else { return nil }
                    buffer.removeSubrange(..<buffer.index(after: colon))
                } else {
                    buffer.removeSubrange(..<end)
                }
                return event
            }
            let line: Substring
            if let newline {
                line = buffer[..<newline]
                let remainder = String(buffer[buffer.index(after: newline)...])
                defer { buffer = remainder }
                if let event = Self.parse(line) { return event }
                continue
            } else if finished {
                line = buffer[...]
                let event = Self.parse(line)
                buffer = ""
                return event
            } else {
                return nil
            }
        }
        return nil
    }

    private static func parse(_ line: Substring) -> Event? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let start = trimmed.firstIndex(of: "{"),
              let object = try? JSONSerialization.jsonObject(with: Data(trimmed[start...].utf8)) as? [String: Any]
        else { return nil }
        if let error = object["error"] as? String { return .failure(error) }
        if object["success"] as? Bool == true { return .success(name: object["name"] as? String) }
        if let message = (object["message"] as? String)?.lowercased(), message.contains("preparing authentication") {
            return .preparing
        }
        if object["success"] as? Bool == false { return .failure((object["message"] as? String) ?? "failed") }
        return nil
    }
}

/// A private pseudo-terminal for one ipatool run. Echo is off from the start, so nothing written to
/// it is copied back into ipatool's output.
final class Terminal: @unchecked Sendable {
    private var primary: Int32 = -1
    private var secondary: Int32 = -1
    let childHandle: FileHandle
    private(set) var isClosed = false
    /// The start of a character whose remaining bytes haven't been read yet.
    private var pending = Data()

    init() throws {
        guard openpty(&primary, &secondary, nil, nil, nil) == 0 else { throw SignInFailure.helperUnavailable }
        var settings = termios()
        if tcgetattr(secondary, &settings) == 0 {
            settings.c_lflag &= ~tcflag_t(ECHO | ECHOE | ECHOK | ECHONL)
            tcsetattr(secondary, TCSANOW, &settings)
        }
        _ = fcntl(primary, F_SETFD, FD_CLOEXEC)
        _ = fcntl(primary, F_SETFL, O_NONBLOCK)
        childHandle = FileHandle(fileDescriptor: secondary, closeOnDealloc: false)
    }

    func closeChildSide() {
        guard secondary >= 0 else { return }
        Darwin.close(secondary)
        secondary = -1
    }

    /// Reads what is available now. Marks the terminal closed when ipatool has gone. A character
    /// split between two reads is held back until the rest of it arrives.
    func read() -> String {
        guard primary >= 0 else { return "" }
        var bytes = [UInt8](repeating: 0, count: 4096)
        var data = pending
        pending = Data()
        while data.count < 65_536 {
            let count = Darwin.read(primary, &bytes, bytes.count)
            if count > 0 {
                data.append(contentsOf: bytes.prefix(count))
            } else {
                if count == 0 || (count < 0 && errno == EIO) { isClosed = true }
                break
            }
        }
        for index in bytes.indices { bytes[index] = 0 }
        if !isClosed {
            let complete = Self.completeUTF8Length(data)
            pending = data.suffix(from: data.startIndex + complete)
            data = data.prefix(complete)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// The length of `data` without an unfinished UTF-8 sequence at its end.
    static func completeUTF8Length(_ data: Data) -> Int {
        guard !data.isEmpty else { return 0 }
        for back in 1...min(3, data.count) {
            let byte = data[data.endIndex - back]
            if byte & 0b1100_0000 == 0b1000_0000 { continue }
            let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
            return length > back ? data.count - back : data.count
        }
        return data.count
    }

    /// Writes a line and wipes Luna's copy of the bytes.
    func writeSecret(_ text: String) throws {
        var bytes = Array(text.utf8) + [10]
        defer { for index in bytes.indices { bytes[index] = 0 } }
        var offset = 0
        let limit = ContinuousClock.now.advanced(by: .seconds(5))
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { Darwin.write(primary, $0.baseAddress! + offset, bytes.count - offset) }
            if written > 0 {
                offset += written
            } else if written < 0 && (errno == EAGAIN || errno == EINTR) && ContinuousClock.now < limit {
                usleep(10_000)
            } else {
                throw SignInFailure.helperUnavailable
            }
        }
    }

    func close() {
        closeChildSide()
        if primary >= 0 {
            Darwin.close(primary)
            primary = -1
        }
    }
}
