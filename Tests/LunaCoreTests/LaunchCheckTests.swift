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
