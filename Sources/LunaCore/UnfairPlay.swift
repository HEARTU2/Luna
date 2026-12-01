import Darwin
import Foundation

/// Everything Luna says when UnfairPlay can't finish. Messages stay short enough for the sheet and
/// never include package contents or account data.
public enum UnfairPlayError: LocalizedError, Equatable {
    case missingHelper, unverifiedHelper, enrollment, missingEnrollment, missingModel, ambiguousModel
    case timeout, disk, unconverted, failed(String)

    public var errorDescription: String? {
        switch self {
        case .missingHelper: "UnfairPlay is needed to prepare downloaded apps. Download it in Settings."
        case .unverifiedHelper: "This UnfairPlay copy doesn’t match the pinned release. Download it again or choose the official 0.4.0 build."
        case .enrollment: "Luna couldn’t use this Mac’s saved enrollment. Creating or replacing one is turned off in this build."
        case .missingEnrollment: "This Mac has no usable saved enrollment, and creating one is turned off in this build."
        case .missingModel: "This app uses a license Luna hasn’t seen yet. Preparation will recover it."
        case .ambiguousModel: "Two enrollment models match this app. Remove one in Settings and try again."
        case .timeout: "Preparation took too long. Check free space and try again."
        case .disk: "Luna ran out of disk space while preparing the app. Free space and try again."
        case .unconverted: "UnfairPlay produced an app that didn’t pass Luna’s checks."
        case .failed: "UnfairPlay couldn’t prepare this app. Check that your setup is ready, then review the app’s compatibility."
        }
    }
}

public struct UnfairPlay: Sendable {
    public static let version = HelperTool.unfairplay.version
    public static let releasePage = URL(string: "https://github.com/DrWhax/unfairplay/releases/tag/v0.4.0")!
    public static let projectPage = URL(string: "https://github.com/DrWhax/unfairplay")!

    public let executable: URL

    private let check: @Sendable (URL) throws -> Void

    public init(executable: URL) {
        self.init(executable: executable) {
            guard (try? Helpers.verify($0, as: .unfairplay)) != nil else { throw UnfairPlayError.unverifiedHelper }
        }
    }

    /// Tests stand in a script for the pinned release.
    init(executable: URL, check: @escaping @Sendable (URL) throws -> Void) {
        self.executable = executable.resolvingSymlinksInPath()
        self.check = check
    }

    public static func locate(selected: URL?, in helpers: URL) throws -> Self {
        Self(executable: try Helpers.prepare(.unfairplay, selected: selected, in: helpers))
    }

    public static func install(into helpers: URL,
                               progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws -> Self {
        Self(executable: try await Helpers.install(.unfairplay, into: helpers, progress: progress))
    }

    /// The exact release, not merely a matching binary.
    public func checkVersion() throws {
        // The file may have changed since it was located, so verify it again before running it.
        try check(executable)
        let result = try runTool(executable, ["--version"], timeout: .seconds(20))
        let text = String(decoding: result.output, as: UTF8.self)
        guard result.status == 0, text.contains("unfairplay version v\(Self.version)") else {
            throw UnfairPlayError.unverifiedHelper
        }
    }

    public struct Decryption: Sendable {
        public let plaintextVerified: Bool
    }

    public struct Conversion: Sendable {
        public let signatureVerified: Bool
        public let images: Int
    }

    /// Recovers one enrollment model for this package and saves it in the private registry.
    public func setUp(snapshot: URL, ipa: URL, models: URL) throws {
        let result = try run([
            "setup", "--enrollment", snapshot.path, "--ipa", ipa.path, "--model-dir", models.path,
        ], timeout: .seconds(20 * 60), command: .setup)
        guard let object = json(result.output), object["success"] as? Bool == true else {
            throw UnfairPlayError.failed("UnfairPlay couldn’t recover an enrollment model for this app.")
        }
    }

    public func decrypt(_ ipa: URL, models: URL, to output: URL, report: URL) throws -> Decryption {
        let result = try run([
            "decrypt", "--input", ipa.path, "--output", output.path, "--report", report.path,
            "--model", models.path,
        ], timeout: .seconds(30 * 60), command: .decrypt)
        guard FileManager.default.fileExists(atPath: output.path) else {
            throw UnfairPlayError.failed("UnfairPlay didn’t produce a decrypted package.")
        }
        let object = json(result.output)
        let verified = (object?["plaintext_verified"] ?? object?["PlaintextVerified"]) as? Bool == true
        return Decryption(plaintextVerified: verified)
    }

    /// Builds an ad-hoc signed macOS app. The output may not exist.
    public func convert(decrypted: URL, to app: URL) throws -> Conversion {
        let result = try run([
            "convert-decrypted-ipa-macos", "--input", decrypted.path, "--output", app.path,
        ], timeout: .seconds(10 * 60), command: .convert)
        guard let object = json(result.output), object["signature_verified"] as? Bool == true else {
            throw UnfairPlayError.unconverted
        }
        return Conversion(signatureVerified: true, images: object["converted_images"] as? Int ?? 0)
    }

    public enum Command: Sendable { case setup, decrypt, convert }

    private func run(_ arguments: [String], timeout: Duration, command: Command) throws -> ProcessRunner.Result {
        try checkVersion()
        let temporary = FileManager.default.temporaryDirectory
        let result = try runTool(executable, arguments, timeout: timeout,
                                 environment: ProcessRunner.environment(home: FileManager.default.homeDirectoryForCurrentUser,
                                                                        temporary: temporary))
        guard result.status == 0 else {
            throw classify(result, command: command)
        }
        return result
    }

    private func runTool(_ tool: URL, _ arguments: [String], timeout: Duration,
                         environment: [String: String]? = nil) throws -> ProcessRunner.Result {
        do {
            return try ProcessRunner.run(tool, arguments: arguments,
                                         environment: environment ?? ProcessRunner.environment(
                                            home: FileManager.default.homeDirectoryForCurrentUser,
                                            temporary: FileManager.default.temporaryDirectory),
                                         timeout: timeout)
        } catch let error as UnfairPlayError {
            throw error
        } catch {
            throw UnfairPlayError.failed("Luna couldn’t start UnfairPlay.")
        }
    }

    private func classify(_ result: ProcessRunner.Result, command: Command) -> UnfairPlayError {
        let text = String(decoding: result.errors + result.output, as: UTF8.self).lowercased()
        if text.contains("no space left") || text.contains("disk quota") { return .disk }
        if text.contains("multiple models") { return .ambiguousModel }
        if text.contains("no saved enrollment models") || text.contains("registry contains no") {
            return .missingEnrollment
        }
        if text.contains("registry has no model") || text.contains("cannot decode sinf")
            || text.contains("enrollment model is bound") {
            return .missingModel
        }
        if text.contains("authorization") || text.contains("administrator") || text.contains("password") {
            return .enrollment
        }
        if command == .convert { return .unconverted }
        return .failed("Preparation failed.")
    }

    private func json(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
