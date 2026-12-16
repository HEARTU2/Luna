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
         olderBindFormat: Bool = false, alreadyWeak: Bool = false) throws {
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
                       + (missingFramework ? (alreadyWeak ? ["-Wl,-weak_library,libgone.dylib"] : ["libgone.dylib"]) : [])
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

    /// Adds an app extension whose own framework needs a system framework this Mac doesn't have.
    func addExtensionWithMissingFramework() throws {
        let plugin = app.appendingPathComponent("PlugIns/Ext.appex", isDirectory: true)
        let framework = plugin.appendingPathComponent("Frameworks/Inner.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        let target = "arm64-apple-ios17.0-macabi"
        try Data("extern int gone_api(void);\nint inner(void){return gone_api();}".utf8)
            .write(to: folder.appendingPathComponent("inner.c"))
        try Self.clang(["-target", target, "-dynamiclib", "gone.c", "-install_name",
                        "/System/Library/Frameworks/LunaGone.framework/LunaGone", "-o", "libgone.dylib"], in: folder)
        try Self.clang(["-target", target, "-dynamiclib", "inner.c", "libgone.dylib", "-install_name",
                        "@rpath/Inner.framework/Inner", "-o", framework.appendingPathComponent("Inner").path], in: folder)
        try Self.clang(["-target", target, "main.c", "-o", plugin.appendingPathComponent("Ext").path], in: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("libgone.dylib"))
        for (bundle, name, kind) in [(framework, "Inner", "FMWK"), (plugin, "Ext", "XPC!")] {
            let info = ["CFBundleExecutable": name, "CFBundleIdentifier": "app.luna.test.probe.\(name)",
                        "CFBundlePackageType": kind, "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: bundle.appendingPathComponent("Info.plist"))
            try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", bundle.path])
        }
        try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", app.path])
    }

    /// Turns the main program into a two-architecture file, as older packages have.
    func makeUniversal() throws {
        try Self.clang(["-target", "x86_64-apple-ios17.0-macabi", "-c", "stub.c", "-o", "other.o"], in: folder)
        try Self.clang(["-target", "x86_64-apple-ios17.0-macabi", "main.c", "-o", "other"], in: folder)
        try Self.run("/usr/bin/lipo", ["-create", executable.path, folder.appendingPathComponent("other").path,
                                       "-output", executable.path])
        try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", app.path])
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

@Test(.enabled(if: CatalystApp.compilerAvailable))
func repairSignsEveryBundleAroundAChangedLibrary() throws {
    let probe = try CatalystApp(swiftOverlay: false)
    defer { probe.remove() }
    try probe.addExtensionWithMissingFramework()
    #expect(try signatureIsValid(probe.app))
    // The extension is its own program and doesn't stop the app, so an installed app isn't replaced for it.
    #expect(try probe.launch().status == 0)
    #expect(!CatalystLibraryRepair.needsRepair(app: probe.app))
    // A new install is prepared for this Mac throughout.
    guard case .repaired(let changes) = try CatalystLibraryRepair.repair(app: probe.app) else {
        Issue.record("expected a repair"); return
    }
    #expect(changes.weakened == ["LunaGone"])
    #expect(try signatureIsValid(probe.app))
    // A flat app seals its extension as plain files, so the extension's own signature needs its own check.
    #expect(try signatureIsValid(probe.app.appendingPathComponent("PlugIns/Ext.appex")),
            "the extension around the changed framework must be signed again too")
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func aLibraryTheAppAlreadyTreatsAsOptionalNeedsNoRepair() throws {
    let probe = try CatalystApp(swiftOverlay: false, missingFramework: true, alreadyWeak: true)
    defer { probe.remove() }
    #expect(try probe.launch().status == 0)
    #expect(!CatalystLibraryRepair.needsRepair(app: probe.app))
    guard case .repaired(let changes) = try CatalystLibraryRepair.repair(app: probe.app) else {
        Issue.record("expected the preventive path"); return
    }
    #expect(changes.weakened.isEmpty)
}

/// The search path is only a precaution here, so a program Luna can't extend must still install.
@Test(.enabled(if: CatalystApp.compilerAvailable))
func aUniversalProgramIsLeftAloneWhenNothingNeedsRepair() throws {
    let probe = try CatalystApp(swiftOverlay: false)
    defer { probe.remove() }
    try probe.makeUniversal()
    #expect(try CatalystLibraryRepair.repair(app: probe.app) == .unchanged)
    #expect(try probe.launch().status == 0)
}

@Test func malformedLoadCommandsAreRefusedInsteadOfCrashing() {
    func words(_ values: [UInt32]) -> Data {
        values.reduce(into: Data()) { data, value in withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    }
    func image(_ command: [UInt32]) -> Data {
        words([0xfeed_facf, 0x0100_000c, 0, 2, 1, UInt32(command.count * 4), 0, 0] + command)
    }
    // An LC_LOAD_DYLIB, an LC_RPATH, a segment and a segment whose section count runs past its end.
    #expect(throws: CatalystLibraryRepairError.unreadable) { try CatalystLibraryRepair.libraries(inCommands: words([0xc, 8])) }
    #expect(throws: CatalystLibraryRepairError.unreadable) { try CatalystLibraryRepair.rpaths(in: image([0x8000_001c, 8])) }
    for command in [[0x19, 8], [0x19, 72] + [UInt32](repeating: .max, count: 16)] as [[UInt32]] {
        #expect(throws: CatalystLibraryRepairError.unreadable) {
            var data = image(command)
            try CatalystLibraryRepair.addRPath("/x", to: &data)
        }
    }
    // A weak-link request whose fixups or bind commands are cut short.
    let name: [UInt32] = [0xc, 32, 24, 0, 0, 0, 0x0061_2f2f, 0]
    for command in [[0x8000_0034, 8], [0x22, 8]] as [[UInt32]] {
        #expect(throws: CatalystLibraryRepairError.unreadable) {
            var data = image(name + command)
            _ = try CatalystLibraryRepair.weakLink(["//a"], in: &data)
        }
    }
}

@Test(.enabled(if: CatalystApp.compilerAvailable))
func aRepairStopsWhenTheAppWasOpenedMeanwhileAndClearsAnEarlierLeftover() throws {
    let probe = try CatalystApp()
    defer { probe.remove() }
    let folder = probe.app.deletingLastPathComponent()
    let before = try Data(contentsOf: probe.executable)
    let leftover = folder.appendingPathComponent(".luna-repair-\(UUID().uuidString)-Probe.app")
    try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: false)
    let unrelated = folder.appendingPathComponent(".luna-repair-\(UUID().uuidString)-Other Probe.app")
    try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
    #expect(throws: ApplicationInstallError.targetRunning) {
        try CatalystLibraryRepair.repairInPlace(app: probe.app, backups: folder.appendingPathComponent("Backups")) {
            throw ApplicationInstallError.targetRunning
        }
    }
    #expect(try Data(contentsOf: probe.executable) == before)
    #expect(!FileManager.default.fileExists(atPath: leftover.path))
    #expect(FileManager.default.fileExists(atPath: unrelated.path))
    // A repair that ended between its two moves leaves the app missing. The next launch says so.
    let concerns = OperationReconciliation.concerns(directory: folder.appendingPathComponent("none"), applicationFolders: [folder])
    #expect(concerns.count == 1 && concerns[0].contains("Other Probe.app"))
}

@Test func aRepairedAppKeepsItsInstallRecord() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let app = folder.appendingPathComponent("Applications/Probe.app", isDirectory: true)
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: [
        "CFBundlePackageType": "APPL", "CFBundleIdentifier": "example.probe", "CFBundleShortVersionString": "157",
    ], format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
    let registry = InstallRegistry(url: folder.appendingPathComponent("installs.json"))
    try registry.add(path: app, bundleID: "example.probe", fromAppStore: true, storeVersion: "2.0.0")
    let scanner = InstalledAppScanner(roots: [folder.appendingPathComponent("Applications")], registered: { registry.records() })
    let before = try #require(scanner.scan().apps.first)
    #expect(before.storeVersion == "2.0.0")

    // What an in-place repair does: the original moves away and a copy takes its place.
    let backup = folder.appendingPathComponent("Probe.app", isDirectory: true)
    try FileManager.default.moveItem(at: app, to: backup)
    try FileManager.default.copyItem(at: backup, to: app)
    #expect(scanner.scan().apps.isEmpty)
    try registry.transfer(from: backup, to: app, bundleID: "example.probe")
    let after = try #require(scanner.scan().apps.first)
    #expect(after.storeVersion == "2.0.0")
    #expect(after.storeInstallDate == before.storeInstallDate && after.storeInstallDate != nil)
    #expect(registry.records().count == 1)
}
