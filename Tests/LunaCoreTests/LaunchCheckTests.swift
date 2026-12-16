import Foundation
import Testing
@testable import LunaCore

private func report(_ body: [String: Any], named name: String, in folder: URL) throws -> URL {
    let url = folder.appendingPathComponent("\(name)-2026-12-12-202819.ips")
    let header = #"{"app_name":"\#(name)","bug_type":"309"}"#
    let json = try JSONSerialization.data(withJSONObject: body)
    try Data((header + "\n").utf8 + json).write(to: url)
    return url
}

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func aMissingLibraryIsNamedFromTheCrashReport() throws {
    let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
    _ = try report([
        "termination": ["namespace": "DYLD", "indicator": "Library missing",
                        "reasons": ["Library not loaded: @rpath/libswiftCoreNFC.dylib",
                                    "Referenced from: <UUID> /Applications/Tesla.app/Frameworks/FourthlineNFC.framework/FourthlineNFC"]],
    ], named: "TeslaV4Unreal", in: dir)
    let problem = try #require(LaunchProblem.find(executable: "TeslaV4Unreal", since: .now.addingTimeInterval(-5),
                                                  limit: .zero, folder: dir))
    #expect(problem.kind == .missingLibrary("libswiftCoreNFC.dylib"))
    #expect(problem.details.contains("FourthlineNFC"))
}

@Test func aFrameworkIsNamedWithoutItsPath() throws {
    #expect(LaunchProblem.libraryName(" /System/Library/Frameworks/ARKit.framework/ARKit") == "ARKit")
}

@Test func aTrapIsReportedAsTheAppStoppingItselfWithItsFrames() throws {
    let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
    _ = try report([
        "exception": ["type": "EXC_BREAKPOINT", "signal": "SIGTRAP"],
        "termination": ["namespace": "SIGNAL", "indicator": "Trace/BPT trap: 5"],
        "usedImages": [["name": "Invites"], ["path": "/usr/lib/libswiftCore.dylib"]],
        "threads": [["triggered": true, "frames": [["imageIndex": 1, "symbol": "_assertionFailure"],
                                                   ["imageIndex": 0, "symbol": "main"]]]],
    ], named: "Invites", in: dir)
    let problem = try #require(LaunchProblem.find(executable: "Invites", since: .now.addingTimeInterval(-5),
                                                  limit: .zero, folder: dir))
    #expect(problem.kind == .appStoppedItself)
    #expect(problem.details.contains("libswiftCore.dylib  _assertionFailure"))
}

@Test func olderReportsAndOtherAppsAreIgnored() throws {
    let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
    let old = try report(["termination": ["namespace": "DYLD"]], named: "Invites", in: dir)
    try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-600)], ofItemAtPath: old.path)
    _ = try report(["termination": ["namespace": "DYLD"]], named: "Other", in: dir)
    #expect(LaunchProblem.find(executable: "Invites", since: .now, limit: .zero, folder: dir) == nil)
}

@Test func aReportFromAHelperWithALongerNameIsNotTheApps() throws {
    let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
    _ = try report(["termination": ["namespace": "DYLD"]], named: "Invites-Helper", in: dir)
    #expect(LaunchProblem.find(executable: "Invites", since: .now.addingTimeInterval(-5), limit: .zero, folder: dir) == nil)
}

@Test func iOSMinimumsMapToTheMacOSThatRunsThem() throws {
    #expect(MacCompatibility.requiredMacOS(forIOS: "13.0") == 11)
    #expect(MacCompatibility.requiredMacOS(forIOS: "17.0") == 14)
    #expect(MacCompatibility.requiredMacOS(forIOS: "18.2") == 15)
    #expect(MacCompatibility.requiredMacOS(forIOS: "26.0") == 26)
    #expect(MacCompatibility.requiredMacOS(forIOS: "27.1") == 27)
    #expect(MacCompatibility.requiredMacOS(forIOS: "junk") == nil)
    #expect(throws: MacCompatibilityError.self) {
        try MacCompatibility.check(minimumIOS: "26.0", appName: "Invites", macOS: 15)
    }
    try MacCompatibility.check(minimumIOS: "26.0", appName: "Invites", macOS: 27)
    try MacCompatibility.check(minimumIOS: nil, appName: "Anything", macOS: 11)
}

// MARK: iCloud

/// The report an app leaves when CloudKit stops it, as Apple Invites 1.13.1 did on macOS 27.2.
private func cloudKitReport(exception: String = "EXC_BREAKPOINT", top: String = "/System/Library/Frameworks/CloudKit.framework/Versions/A/CloudKit",
                            pid: Int? = 23551) -> [String: Any] {
    var body: [String: Any] = [
        "procName": "Invites",
        "exception": ["type": exception, "signal": "SIGTRAP"],
        "termination": ["namespace": "SIGNAL", "indicator": "Trace/BPT trap: 5"],
        "usedImages": [["name": "Invites", "path": "/Applications/Invites.app/Invites"],
                       ["name": "CloudKit", "path": top]],
        "threads": [["triggered": true, "frames": [["imageIndex": 1], ["imageIndex": 1], ["imageIndex": 0]]]],
    ]
    if let pid { body["pid"] = pid }
    return body
}

private func kind(_ body: [String: Any], logged: Bool) throws -> LaunchProblem.Kind {
    let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
    return try #require(LaunchProblem.read(report(body, named: "Invites", in: dir), iCloudRefused: { _ in logged })).kind
}

@Test func iCloudIsNamedOnlyWhenMacOSLoggedItAsTheReason() throws {
    #expect(try kind(cloudKitReport(), logged: true) == .needsICloud)
    #expect(try kind(cloudKitReport(), logged: false) == .appStoppedItself)
}

@Test func otherCrashesNeverBlameICloud() throws {
    // CloudKit misuse aborts with an exception instead of trapping.
    #expect(try kind(cloudKitReport(exception: "EXC_CRASH"), logged: true) != .needsICloud)
    // The app's own code stopped it, though CloudKit is loaded.
    var appCode = cloudKitReport()
    appCode["threads"] = [["triggered": true, "frames": [["imageIndex": 0], ["imageIndex": 1]]]]
    #expect(try kind(appCode, logged: true) == .appStoppedItself)
    // A framework inside the app that happens to be called CloudKit.
    #expect(try kind(cloudKitReport(top: "/Applications/Invites.app/Frameworks/CloudKit.framework/CloudKit"), logged: true) == .appStoppedItself)
    // Without a process number the log can't be matched to this launch.
    #expect(try kind(cloudKitReport(pid: nil), logged: true) == .appStoppedItself)
}

@Test func theLogMustNameTheMissingICloudPermission() {
    let refused = #"2026-12-16 03:09:41.219 E  Invites[23551:6c8cc5] [com.apple.cloudkit:CK] In order to use CloudKit, your process must have a com.apple.developer.icloud-services entitlement. The value of this entitlement must be an array that includes the string "CloudKit" or "CloudKit-Anonymous"."#
    #expect(LaunchProblem.namesMissingICloudPermission(refused))
    #expect(!LaunchProblem.namesMissingICloudPermission(""))
    // Logged by apps whose CloudKit crash has another cause.
    #expect(!LaunchProblem.namesMissingICloudPermission(#"Invalid value of "(null)" for entitlement "com.apple.application-identifier""#))
}
