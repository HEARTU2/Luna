import Foundation

/// Why an app closed right after Luna opened it, read from the crash report macOS writes.
public struct LaunchProblem: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// macOS couldn't load a library or framework the app needs.
        case missingLibrary(String)
        /// A library loaded but lacked something the app uses.
        case missingSymbol(String)
        /// The signature or entitlements were refused.
        case codeSigning
        /// CloudKit stopped the app because its signature has no iCloud permission, which only Apple grants.
        case needsICloud
        /// The app stopped itself, often because a service it needs isn't available outside iPhone and iPad.
        case appStoppedItself
        case other
    }

    public let kind: Kind
    /// The crash report's own lines (termination reasons and the top of the crashing thread).
    public let details: String
    public let report: URL

    public init(kind: Kind, details: String, report: URL) {
        self.kind = kind
        self.details = details
        self.report = report
    }

    public var title: String {
        switch kind {
        case .missingLibrary: "This app closed because macOS is missing something it needs"
        case .missingSymbol: "This app closed because a macOS library lacks something it uses"
        case .codeSigning: "macOS refused to run this app"
        case .needsICloud: "This app closed because it needs iCloud"
        case .appStoppedItself: "This app closed itself right after opening"
        case .other: "This app closed right after opening"
        }
    }

    public var explanation: String {
        switch kind {
        case .missingLibrary(let name):
            "It needs \(name), which this Mac doesn’t have. Some iPhone and iPad apps use features macOS doesn’t offer; a Luna or macOS update may help."
        case .missingSymbol(let name):
            "It uses \(name), which this version of macOS doesn’t provide. Updating macOS or installing an older version of the app may help."
        case .codeSigning:
            "Its signature or permissions were rejected. Install it again with Luna; if it still fails, export the details."
        case .needsICloud:
            "It uses iCloud as soon as it opens, and macOS allows that only for apps with Apple’s iCloud permission. Apps installed by Luna don’t have it, so installing this app again won’t help."
        case .appStoppedItself:
            "That usually means it checked for an iPhone or iPad service, such as iCloud or Apple Account sign-in for apps, and stopped when it wasn’t available. Many apps like this only work from the App Store’s own iPhone and iPad section."
        case .other:
            "The crash report below has the details."
        }
    }

    /// Finds a report for `executable` written at or after `since`, within `limit`.
    public static func find(executable: String, since: Date, limit: Duration = .seconds(6),
                            folder: URL = defaultFolder) -> LaunchProblem? {
        let deadline = ContinuousClock.now + limit
        repeat {
            if let report = newestReport(for: executable, since: since, in: folder),
               let problem = read(report) { return problem }
            Thread.sleep(forTimeInterval: 0.25)
        } while ContinuousClock.now < deadline
        return nil
    }

    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
    }

    static func newestReport(for executable: String, since: Date, in folder: URL) -> URL? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return files
            .filter { url in
                // "Name-2026-12-12-202819.ips". Anything else after the name belongs to another program.
                let name = url.lastPathComponent
                return url.pathExtension == "ips" && name.hasPrefix(executable + "-") &&
                    name.dropFirst(executable.count + 1).range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil
            }
            .compactMap { url -> (URL, Date)? in
                guard let date = try? url.resourceValues(forKeys: keys).contentModificationDate,
                      date >= since.addingTimeInterval(-1) else { return nil }
                return (url, date)
            }
            .max { $0.1 < $1.1 }?.0
    }

    /// Reads an `.ips` report: a one-line JSON header, then the JSON body.
    public static func read(_ report: URL) -> LaunchProblem? {
        read(report, iCloudRefused: logNamesMissingICloudPermission)
    }

    static func read(_ report: URL, iCloudRefused: (_ process: Int) -> Bool) -> LaunchProblem? {
        guard let text = try? String(contentsOf: report, encoding: .utf8),
              let newline = text.firstIndex(of: "\n"),
              let body = try? JSONSerialization.jsonObject(with: Data(text[text.index(after: newline)...].utf8))
                as? [String: Any] else { return nil }
        let termination = body["termination"] as? [String: Any] ?? [:]
        let namespace = termination["namespace"] as? String ?? ""
        let indicator = termination["indicator"] as? String ?? ""
        let reasons = termination["reasons"] as? [String] ?? []
        let exception = (body["exception"] as? [String: Any])?["type"] as? String ?? ""
        var lines = ["\(namespace) \(indicator)".trimmingCharacters(in: .whitespaces)] + reasons
        let frames = crashingFrames(body)
        if !frames.isEmpty { lines += ["", "Crashing thread:"] + frames.map { "  " + $0 } }

        let kind: Kind
        let first = reasons.first ?? ""
        if namespace == "DYLD", first.hasPrefix("Library not loaded:") {
            kind = .missingLibrary(libraryName(first.dropFirst("Library not loaded:".count)))
        } else if namespace == "DYLD", first.hasPrefix("Symbol not found:") {
            kind = .missingSymbol(first.dropFirst("Symbol not found:".count).trimmingCharacters(in: .whitespaces))
        } else if namespace == "CODESIGNING" || indicator.localizedCaseInsensitiveContains("code signature") {
            kind = .codeSigning
        } else if exception == "EXC_BREAKPOINT", stoppedInCloudKit(body),
                  let process = body["pid"] as? Int, iCloudRefused(process) {
            kind = .needsICloud
            lines += ["", "macOS logged that the app has no iCloud permission (com.apple.developer.icloud-services)."]
        } else if exception == "EXC_BREAKPOINT" || indicator.contains("Trace/BPT trap") || indicator.contains("Abort trap") {
            kind = .appStoppedItself
        } else {
            kind = .other
        }
        let details = EnrollmentExport.redact(lines.joined(separator: "\n"))
        return LaunchProblem(kind: kind, details: details, report: report)
    }

    /// Whether the crash happened inside macOS's own CloudKit.
    private static func stoppedInCloudKit(_ body: [String: Any]) -> Bool {
        let images = body["usedImages"] as? [[String: Any]] ?? []
        let thread = (body["threads"] as? [[String: Any]])?.first { $0["triggered"] as? Bool == true }
        guard let index = (thread?["frames"] as? [[String: Any]])?.first?["imageIndex"] as? Int,
              images.indices.contains(index), let path = images[index]["path"] as? String else { return false }
        return path.hasPrefix("/System/") && path.hasSuffix("/CloudKit")
    }

    /// CloudKit logs its reason just before it stops an app. The crash report doesn't carry it, and CloudKit
    /// can stop an app for other reasons, so without this line Luna doesn't blame iCloud.
    private static func logNamesMissingICloudPermission(process: Int) -> Bool {
        let environment = ProcessRunner.environment(home: FileManager.default.homeDirectoryForCurrentUser,
                                                    temporary: FileManager.default.temporaryDirectory)
        for attempt in 0..<3 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 1) } // The log can trail the crash report.
            let log = try? ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/log"), arguments: [
                "show", "--last", "5m", "--style", "compact",
                "--predicate", "processID == \(process) AND subsystem == \"com.apple.cloudkit\"",
            ], environment: environment, timeout: .seconds(15))
            guard let log, log.status == 0 else { return false }
            if namesMissingICloudPermission(String(decoding: log.output, as: UTF8.self)) { return true }
        }
        return false
    }

    static func namesMissingICloudPermission(_ log: String) -> Bool {
        log.contains("your process must have a com.apple.developer.icloud-services entitlement")
    }

    static func libraryName(_ path: Substring) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        let components = trimmed.split(separator: "/")
        if let framework = components.first(where: { $0.hasSuffix(".framework") }) {
            return String(framework.dropLast(".framework".count))
        }
        return components.last.map(String.init) ?? trimmed
    }

    static func crashingFrames(_ body: [String: Any]) -> [String] {
        let images = body["usedImages"] as? [[String: Any]] ?? []
        guard let thread = (body["threads"] as? [[String: Any]])?.first(where: { $0["triggered"] as? Bool == true }),
              let frames = thread["frames"] as? [[String: Any]] else { return [] }
        return frames.prefix(12).map { frame in
            let index = frame["imageIndex"] as? Int ?? -1
            let image = images.indices.contains(index) ? images[index] : [:]
            let name = image["name"] as? String
                ?? (image["path"] as? String).map { ($0 as NSString).lastPathComponent } ?? "?"
            return [name, frame["symbol"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")
        }
    }
}
