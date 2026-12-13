import Darwin
import Foundation

/// A plain-text record of one failed enrollment attempt that a person can read or send to whoever
/// helps them. It names the Mac, macOS, Luna and UnfairPlay versions and the failure, and never holds a
/// password, an Apple Account name, a hardware address or enrollment data.
public struct EnrollmentLog: Equatable, Sendable {
    public var date: Date
    public var lunaVersion: String
    public var macOSVersion: String
    public var macModel: String
    public var unfairPlayVersion: String
    public var accountState: String
    public var error: EnrollmentExportError

    public init(date: Date = .now, lunaVersion: String, macOSVersion: String = EnrollmentLog.systemVersion,
                macModel: String = EnrollmentLog.model, unfairPlayVersion: String, accountState: String,
                error: EnrollmentExportError) {
        self.date = date
        self.lunaVersion = lunaVersion
        self.macOSVersion = macOSVersion
        self.macModel = macModel
        self.unfairPlayVersion = unfairPlayVersion
        self.accountState = accountState
        self.error = error
    }

    public var text: String {
        var lines = [
            "Luna enrollment log",
            "",
            "Date: \(ISO8601DateFormatter().string(from: date))",
            "Luna: \(lunaVersion)",
            "macOS: \(macOSVersion)",
            "Mac: \(macModel)",
            "UnfairPlay: \(unfairPlayVersion)",
            "Apple Account in Luna: \(accountState)",
            "",
            "Result: \(error.title)",
            error.errorDescription ?? "",
        ]
        if let details = error.details {
            lines += ["", "Reported by UnfairPlay or macOS:"] + details.split(separator: "\n").map { "    " + $0 }
        }
        if !error.steps.isEmpty {
            lines += ["", "Suggested steps:"]
            lines += error.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
        }
        return EnrollmentExport.redact(lines.joined(separator: "\n")) + "\n"
    }

    /// Writes the latest attempt to `~/Library/Logs/Luna/Enrollment.log`, readable only by this person.
    @discardableResult
    public func save(in folder: URL = EnrollmentLog.folder) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent("Enrollment.log")
        try Data(text.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file
    }

    public static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Luna", isDirectory: true)
    }

    public static var systemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let number = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return sysctlString("kern.osversion").map { "\(number) (\($0))" } ?? number
    }

    public static var model: String {
        let model = sysctlString("hw.model") ?? "unknown"
        let chip = sysctlString("machdep.cpu.brand_string")
        return chip.map { "\(model), \($0)" } ?? model
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}
