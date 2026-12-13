import Foundation
import Testing
@testable import LunaCore

/// Builds a small Mac Catalyst app shaped like Tesla's: a bundled framework loads
/// `@rpath/libswiftCoreNFC.dylib`, which a Mac has only under /System/iOSSupport.
private struct CatalystApp {
    let folder: URL
    let app: URL
    var executable: URL { app.appendingPathComponent("Probe") }

    static var compilerAvailable: Bool { FileManager.default.isExecutableFile(atPath: "/usr/bin/clang") }

    init(headerPad: Bool = true, swiftOverlay: Bool = true, missingFramework: Bool = false,
         olderBindFormat: Bool = false) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        app = folder.appendingPathComponent("Probe.app", isDirectory: true)
        let frameworks = app.appendingPathComponent("Frameworks", isDirectory: true)
        try FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let target = "arm64-apple-ios17.0-macabi"
        try Data("int stub(void){return 1;}".utf8).write(to: folder.appendingPathComponent("stub.c"))
        try Data((missingFramework ? "extern int gone_api(void);\nint fw(void){return gone_api();}"
                                   : "int fw(void){return 2;}").utf8).write(to: folder.appendingPathComponent("fw.c"))
        try Data("int gone_api(void){return 42;}".utf8).write(to: folder.appendingPathComponent("gone.c"))
        try Self.clang(["-target", target, "-dynamiclib", "gone.c", "-install_name",
                        "/System/Library/Frameworks/LunaGone.framework/LunaGone", "-o", "libgone.dylib"], in: folder)
        try Data("#include <stdio.h>\nint main(void){puts(\"probe loaded\");return 0;}".utf8)
            .write(to: folder.appendingPathComponent("main.c"))
        try Self.clang(["-target", target, "-dynamiclib", "stub.c", "-install_name", "@rpath/libswiftCoreNFC.dylib",
                        "-o", "libswiftCoreNFC.dylib"], in: folder)
        try Self.clang(["-target", target, "-dynamiclib", "fw.c", "-L."]
                       + (swiftOverlay ? ["-Wl,-needed-lswiftCoreNFC"] : [])
                       + (missingFramework ? ["libgone.dylib"] : [])
                       + (olderBindFormat ? ["-Wl,-no_fixup_chains"] : [])
                       + ["-Wl,-rpath,/usr/lib/swift", "-install_name", "@rpath/libFourthlineNFC.dylib",
                          "-o", "Probe.app/Frameworks/libFourthlineNFC.dylib"], in: folder)
        try Self.clang(["-target", target, "main.c", "-LProbe.app/Frameworks", "-Wl,-needed-lFourthlineNFC",
                        "-Wl,-rpath,/usr/lib/swift", "-Wl,-rpath,@executable_path/Frameworks"]
                       + (headerPad ? ["-Wl,-headerpad,0x400"] : []) + ["-o", "Probe.app/Probe"], in: folder)
        // The stand-in library exists only to link; the Mac's real copy is the iOSSupport one.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("libswiftCoreNFC.dylib"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("libgone.dylib"))
        let info: [String: Any] = ["CFBundleExecutable": "Probe", "CFBundleIdentifier": "app.luna.test.probe",
                                   "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0",
                                   "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        let entitlements = folder.appendingPathComponent("e.plist")
        try PropertyListSerialization.data(fromPropertyList: ["com.apple.security.network.client": true],
                                           format: .xml, options: 0).write(to: entitlements)
        try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none",
                                           app.appendingPathComponent("Frameworks/libFourthlineNFC.dylib").path])
        try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none",
                                           "--entitlements", entitlements.path, app.path])
    }

    func launch() throws -> (status: Int32, output: String) {
        let result = try ProcessRunner.run(executable, arguments: [], environment: ["PATH": "/usr/bin:/bin"],
                                           timeout: .seconds(20))
        return (result.status, String(decoding: result.output + result.errors, as: UTF8.self))
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    private static func clang(_ arguments: [String], in folder: URL) throws {
        let result = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/clang"), arguments: arguments,
                                           environment: ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(),
                                                         "TMPDIR": NSTemporaryDirectory()],
                                           timeout: .seconds(120), workingDirectory: folder)
        guard result.status == 0 else {
            throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: String(decoding: result.errors, as: UTF8.self)])
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let result = try ProcessRunner.run(URL(fileURLWithPath: tool), arguments: arguments,
                                           environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(60))
        guard result.status == 0 else { throw CocoaError(.executableLoad) }
    }
}

private func signatureIsValid(_ app: URL) throws -> Bool {
    try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["--verify", "--deep", "--strict", app.path],
                          environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(30)).status == 0
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func repairLetsAConvertedAppFindSwiftsCatalystLibraries() throws {
    let probe = try CatalystApp()
    defer { probe.remove() }
    let before = try probe.launch()
    #expect(before.status != 0)
    #expect(before.output.contains("Library not loaded: @rpath/libswiftCoreNFC.dylib"))
    #expect(CatalystLibraryRepair.missingSwiftLibraries(in: probe.app) == ["libswiftCoreNFC.dylib"])
    #expect(CatalystLibraryRepair.needsRepair(app: probe.app))

    var expected = CatalystLibraryRepair.Changes()
    expected.libraries = ["libswiftCoreNFC.dylib"]
    expected.addedSearchPath = true
    #expect(try CatalystLibraryRepair.repair(app: probe.app, preventive: false) == .repaired(expected))
    let after = try probe.launch()
    #expect(after.status == 0, "\(after.output)")
    #expect(after.output.contains("probe loaded"))
    #expect(!CatalystLibraryRepair.needsRepair(app: probe.app))
    #expect(try signatureIsValid(probe.app))
    // A second pass changes nothing, and the entitlements survive signing again.
    #expect(try CatalystLibraryRepair.repair(app: probe.app) == .unchanged)
    let entitlements = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/codesign"),
                                             arguments: ["-d", "--entitlements", "-", "--xml", probe.app.path],
                                             environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(30))
    #expect(String(decoding: entitlements.output, as: UTF8.self).contains("com.apple.security.network.client"))
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func repairWeakLinksASystemFrameworkThisMacDoesNotHave() throws {
    let probe = try CatalystApp(swiftOverlay: false, missingFramework: true)
    defer { probe.remove() }
    let before = try probe.launch()
    #expect(before.output.contains("Library not loaded: /System/Library/Frameworks/LunaGone.framework/LunaGone"))
    #expect(CatalystLibraryRepair.needsRepair(app: probe.app))
    guard case .repaired(let changes) = try CatalystLibraryRepair.repair(app: probe.app, preventive: false) else {
        Issue.record("expected a repair"); return
    }
    #expect(changes.weakened == ["LunaGone"])
    #expect(!changes.addedSearchPath)
    let after = try probe.launch()
    #expect(after.status == 0, "\(after.output)")
    #expect(try signatureIsValid(probe.app), "the changed framework and the app must both be signed again")
    #expect(!CatalystLibraryRepair.needsRepair(app: probe.app))
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func repairWeakLinksInAppsBuiltWithTheOlderBindFormat() throws {
    let probe = try CatalystApp(swiftOverlay: false, missingFramework: true, olderBindFormat: true)
    defer { probe.remove() }
    #expect(try probe.launch().status != 0)
    guard case .repaired(let changes) = try CatalystLibraryRepair.repair(app: probe.app, preventive: false) else {
        Issue.record("expected a repair"); return
    }
    #expect(changes.weakened == ["LunaGone"])
    let after = try probe.launch()
    #expect(after.status == 0, "\(after.output)")
    #expect(try signatureIsValid(probe.app))
}

@Test func aTruncatedBindStreamIsRefused() {
    // SET_DYLIB_ORDINAL_IMM 1, then SET_SYMBOL with no terminating zero.
    var bytes: [UInt8] = [0x11, 0x40, 0x5f, 0x61]
    #expect(!CatalystLibraryRepair.markWeakImports(in: &bytes, range: 0..<bytes.count, ordinals: [1]))
    var good: [UInt8] = [0x11, 0x40, 0x5f, 0x61, 0x00, 0x90, 0x00]
    #expect(CatalystLibraryRepair.markWeakImports(in: &good, range: 0..<good.count, ordinals: [1]))
    #expect(good[1] == 0x41)
    var other: [UInt8] = [0x12, 0x40, 0x5f, 0x61, 0x00, 0x90]
    #expect(CatalystLibraryRepair.markWeakImports(in: &other, range: 0..<other.count, ordinals: [1]))
    #expect(other[1] == 0x40, "symbols from other libraries stay strong")
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func repairWeakLinksSwiftLibrariesWhenTheHeaderIsFull() throws {
    let probe = try CatalystApp()
    defer { probe.remove() }
    // Fill the main program's spare header room so the search path can't be added.
    var data = try Data(contentsOf: probe.executable)
    let end = 32 + Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: UInt32.self) })
    data.replaceSubrange(end..<(end + 64), with: [UInt8](repeating: 0xAB, count: 64))
    #expect(throws: CatalystLibraryRepairError.noRoom) {
        var copy = data
        try CatalystLibraryRepair.addRPath("/x", to: &copy)
    }
    try data.write(to: probe.executable)
    guard case .repaired(let changes) = try CatalystLibraryRepair.repair(app: probe.app, preventive: false) else {
        Issue.record("expected a repair"); return
    }
    #expect(!changes.addedSearchPath)
    #expect(changes.weakened == ["libswiftCoreNFC.dylib"])
    let after = try probe.launch()
    #expect(after.status == 0, "\(after.output)")
    #expect(try signatureIsValid(probe.app))
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func newInstallsGetTheSearchPathEvenWhenNothingNeedsItYet() throws {
    let probe = try CatalystApp(swiftOverlay: false)
    defer { probe.remove() }
    #expect(try probe.launch().status == 0)
    #expect(!CatalystLibraryRepair.needsRepair(app: probe.app))
    guard case .repaired(let changes) = try CatalystLibraryRepair.repair(app: probe.app) else {
        Issue.record("expected the preventive path"); return
    }
    #expect(changes.addedSearchPath && changes.libraries.isEmpty && changes.weakened.isEmpty)
    #expect(try probe.launch().status == 0)
    #expect(try signatureIsValid(probe.app))
    #expect(try CatalystLibraryRepair.repair(app: probe.app) == .unchanged)
}

@Test func anAppWithoutSwiftOverlaysIsLeftAlone() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("not a binary".utf8).write(to: folder.appendingPathComponent("readme.txt"))
    #expect(CatalystLibraryRepair.missingSwiftLibraries(in: folder).isEmpty)
    #expect(!CatalystLibraryRepair.needsRepair(app: folder))
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func repairInPlaceKeepsTheOriginalAndSwapsInTheFixedCopy() throws {
    let probe = try CatalystApp()
    defer { probe.remove() }
    let backups = probe.app.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
    let before = try Data(contentsOf: probe.executable)
    let (outcome, backup) = try CatalystLibraryRepair.repairInPlace(app: probe.app, backups: backups)
    guard case .repaired = outcome, let backup else { Issue.record("expected a repair"); return }
    #expect(try Data(contentsOf: backup.appendingPathComponent("Probe")) == before, "the original is kept unchanged")
    #expect(try probe.launch().status == 0)
    #expect(try signatureIsValid(probe.app))
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: probe.app.deletingLastPathComponent().path)
        .filter { $0.hasPrefix(".luna-repair-") }
    #expect(leftovers.isEmpty)
    // Nothing left to fix: no new backup and nothing moved.
    let again = try CatalystLibraryRepair.repairInPlace(app: probe.app, backups: backups)
    #expect(again.0 == .unchanged && again.backup == nil)
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func aFailedRepairLeavesTheAppWhereItWas() throws {
    let probe = try CatalystApp()
    defer { probe.remove() }
    let before = try Data(contentsOf: probe.executable)
    // A backup folder that is a file can't be created, so the swap must not happen.
    let blocked = probe.app.deletingLastPathComponent().appendingPathComponent("blocked")
    try Data().write(to: blocked)
    #expect(throws: (any Error).self) { try CatalystLibraryRepair.repairInPlace(app: probe.app, backups: blocked) }
    #expect(try Data(contentsOf: probe.executable) == before)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: probe.app.deletingLastPathComponent().path)
        .filter { $0.hasPrefix(".luna-repair-") }
    #expect(leftovers.isEmpty)
}
