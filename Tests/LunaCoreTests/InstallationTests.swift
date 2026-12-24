import Darwin
import Foundation
import MachO
import Testing
import zlib
@testable import LunaCore

private let bundleID = "app.luna.control.ipa"
private let root = "Payload/Control.app"
private let legacyCentral = extra(0x5855, payload: Data(repeating: 0, count: 8))
private let legacyLocal = extra(0x5855, payload: Data(repeating: 0, count: 12))

@Test func preflightAcceptsLegacyZIPAndWatchCodeWithoutChangingSource() throws {
    try withTemporaryFolder { folder in
        let packageURL = folder.appendingPathComponent("original.ipa")
        let members = try fixture() + [
            Entry(root + "/asset.bin", Data(repeating: 31, count: 105), mode: 0o100755,
                  centralExtra: legacyCentral, localExtra: legacyLocal + extra(0x5a53, payload: Data([0xed, 0x81])),
                  deflated: true),
            Entry(root + "/Watch/Control Watch.app/Info.plist",
                  try plist(platform: "WatchOS", executable: "Watch", id: bundleID + ".watch")),
            Entry(root + "/Watch/Control Watch.app/Watch",
                  executable(platform: PLATFORM_WATCHOS, cpu: 0x0200000c), mode: 0o100755),
        ]
        let bytes = zip(members)
        try bytes.write(to: packageURL)
        let staged = try InstallationPackage(parent: folder)
        defer { staged.remove() }
        try staged.stage(packageURL)
        let validated = try staged.prepare(from: .localFile, expectedBundleID: bundleID,
                                           protecting: ProtectedApps())
        try validated.checkUnchanged()
        let report = validated.report
        #expect(report.bundleID == bundleID)
        #expect(report.memberCount == members.count)
        #expect(report.executableCount == 2)
        #expect(!report.encrypted)
        #expect(try Data(contentsOf: packageURL) == bytes)
        #expect(try Data(contentsOf: staged.url) == bytes)
        let attributes = try FileManager.default.attributesOfItem(atPath: staged.url.path)
        #expect(attributes[.posixPermissions] as? NSNumber == 0o400)
    }
}

@Test func deviceLicenseAndSelectedIdentityAreDistinctFromStructuralValidation() throws {
    try withTemporaryFolder { folder in
        let stage = try InstallationPackage(parent: folder)
        defer { stage.remove() }
        let bytes = try zip(fixture(main: executable(encrypted: true)))
        try bytes.write(to: stage.url)
        #expect(try IPAPreflight.inspect(stage.url).encrypted)
        let validated = try stage.prepare(from: .appleMobileDownload, expectedBundleID: bundleID,
                                          protecting: ProtectedApps())
        #expect(validated.report.encrypted)
        #expect(throws: IPAError.wrongApp) {
            try stage.prepare(from: .localFile, expectedBundleID: "app.luna.different",
                              protecting: ProtectedApps())
        }
        #expect(throws: IPAError.protectedApp) {
            try stage.prepare(from: .localFile, expectedBundleID: bundleID,
                              protecting: ProtectedApps([bundleID.uppercased()]))
        }
    }
}

@Test func changesToReviewedWorkingCopyRequireFreshValidation() throws {
    try withTemporaryFolder { folder in
        let bytes = try zip(fixture())
        let staged = try InstallationPackage(parent: folder)
        defer { staged.remove() }
        try bytes.write(to: staged.url)
        let validated = try staged.prepare(from: .localFile, expectedBundleID: bundleID,
                                           protecting: ProtectedApps())
        try validated.checkUnchanged()

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.url.path)
        #expect(throws: IPAError.stagedPackageChanged) { try validated.checkUnchanged() }

        let reviewedAgain = try staged.prepare(from: .localFile, expectedBundleID: bundleID,
                                                protecting: ProtectedApps())
        try reviewedAgain.checkUnchanged()
        let replacement = staged.directory.appendingPathComponent("replacement.ipa")
        try bytes.write(to: replacement)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: replacement.path)
        try FileManager.default.removeItem(at: staged.url)
        try FileManager.default.moveItem(at: replacement, to: staged.url)
        #expect(throws: IPAError.stagedPackageChanged) { try reviewedAgain.checkUnchanged() }
        staged.remove()
        #expect(!FileManager.default.fileExists(atPath: staged.directory.path))
    }
}

@Test func validatesAndHashesExecutableBeyondFormerBufferLimit() throws {
    try withTemporaryFolder { folder in
        let size = 256 * 1024 * 1024 + 64
        let signatureOffset = size - 20
        let contents = executable(signatureOffset: UInt32(signatureOffset))
        let members = try fixture(main: Data(contents.dropLast(20)))
        for entry in members {
            let path = folder.appendingPathComponent(entry.name)
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try entry.bytes.write(to: path)
        }
        let binary = folder.appendingPathComponent(root + "/Control")
        let file = try FileHandle(forWritingTo: binary)
        try file.seek(toOffset: UInt64(signatureOffset))
        try file.write(contentsOf: contents.suffix(20))
        try file.close()

        let path = folder.appendingPathComponent("large.ipa")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", "-X", path.path] + members.map(\.name)
        try zip.run()
        zip.waitForExit(limit: .seconds(120))
        try #require(zip.terminationStatus == 0)
        let archive = try IPAArchive(path)
        try #require(archive.entries.first(where: { $0.name == root + "/Control" })?.method == 8)

        let report = try IPAPreflight.inspect(path, expectedBundleID: bundleID)
        #expect(report.executableSize == size)
        #expect(report.executableCount == 1)
        #expect(report.executableDigest == (try FileDigest.regularFile(binary, limit: size)))
    }
}

@Test func reportsScratchStorageFailureAndLeavesNoScratchFiles() throws {
    try withTemporaryFolder { folder in
        let path = folder.appendingPathComponent("fixture.ipa")
        let scratch = folder.appendingPathComponent("scratch")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        func inspect(in directory: URL) throws -> IPAPreflight {
            try IPAPreflight.inspect(path, expectedBundleID: bundleID, scratchDirectory: directory)
        }
        func leftovers() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: scratch.path)
        }

        try zip(fixture()).write(to: path)
        #expect(try inspect(in: scratch).executableCount == 1)
        #expect(try leftovers().isEmpty)
        #expect(throws: IPAError.inspectionStorage) { try inspect(in: folder.appendingPathComponent("missing")) }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: scratch.path)
        #expect(throws: IPAError.inspectionStorage) { try inspect(in: scratch) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scratch.path)

        // The second library fails inspection after a scratch file has already been written for it.
        try zip(fixture() + [Entry(root + "/broken.dylib", Data([1, 2, 3, 4]))]).write(to: path)
        #expect(throws: IPAError.executable) { try inspect(in: scratch) }
        #expect(try leftovers().isEmpty)
        // A required library with no bytes never opens a scratch file and still fails.
        try zip(fixture() + [Entry(root + "/empty.dylib", Data())]).write(to: path)
        #expect(throws: IPAError.executable) { try inspect(in: scratch) }
        #expect(try leftovers().isEmpty)
    }
}

@Test func rejectsMalformedMetadataPathsAndUnsupportedExecutables() throws {
    try withTemporaryFolder { folder in
        let path = folder.appendingPathComponent("fixture.ipa")
        let legitimate = try fixture()
        let cases: [([Entry], IPAError)] = [
            (legitimate + [Entry(root + "/../escape", Data())], .path),
            (legitimate + [Entry(root + "/link", Data("target".utf8), mode: 0o120777)], .path),
            (legitimate + [Entry(root + "/privileged", Data(), mode: 0o104755)], .path),
            (legitimate + [Entry(root + "/asset", Data()), Entry(root + "/Asset/x", Data())], .path),
            (legitimate + [Entry(root + "/é", Data()), Entry(root + "/e\u{301}", Data())], .path),
            (legitimate + [Entry(root + "/asset", Data(), localName: root + "/other")], .archive),
            (legitimate + [Entry(root + "/asset", Data(), centralExtra: extra(0x5855, payload: Data(count: 12)))], .extraField),
            (legitimate + [Entry(root + "/asset", Data(), localExtra: legacyLocal + legacyLocal)], .extraField),
            (legitimate + [Entry(root + "/asset", Data(), localExtra: extra(0x5a53, payload: Data([0xff, 0xa1])))], .extraField),
            (legitimate + [Entry(root + "/asset", Data(), localExtra: extra(0x7075, payload: Data(count: 8)))], .extraField),
            (legitimate + [Entry(root + "/asset", Data([89]), corruptCRC: true, deflated: true)], .integrity),
            (legitimate + [Entry("Payload/Other.app/Info.plist", Data())], .layout),
            (legitimate + [Entry(root + "/WatchWithoutBundle", executable(platform: PLATFORM_WATCHOS, cpu: 0x0200000c))], .executable),
            (legitimate + [Entry(root + "/broken.dylib", Data([1, 2, 3, 4]))], .executable),
            (Array(legitimate.dropLast()), .signature),
            (try fixture(main: executable(signed: false)), .signature),
            (try fixture(main: executable(platform: PLATFORM_IOSSIMULATOR)), .executable),
        ]
        for (entries, failure) in cases {
            try zip(entries).write(to: path)
            #expect(throws: failure) { try IPAPreflight.inspect(path) }
        }
    }
}

@Test func installsRequireFreshMatchingWrapperAndExecutableBytes() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let scanner = InstalledAppScanner(roots: [folder])
    let ipa = folder.appendingPathComponent("fixture.ipa")
    let main = executable()
    try zip(fixture(main: main)).write(to: ipa)
    let preflight = try IPAPreflight.inspect(ipa)
    #expect(!scanner.installationConflict(for: preflight))
    await #expect(throws: IPAError.installUnconfirmed) {
        try await scanner.waitForInstallation(of: preflight, timeout: .milliseconds(7), interval: .milliseconds(2))
    }
    let cancelled = Task {
        try await scanner.waitForInstallation(of: preflight, timeout: .seconds(30))
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }

    let app = folder.appendingPathComponent("Control.app")
    let inner = app.appendingPathComponent("Wrapper/Control.app")
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent("WrappedBundle").path,
                                                withDestinationPath: "Wrapper/Control.app")
    let entry = inner.appendingPathComponent("Control")
    try Data([0, 1]).write(to: entry)
    try plist().write(to: inner.appendingPathComponent("Info.plist"))
    #expect(scanner.installationConflict(for: preflight))
    #expect(scanner.confirmedInstallation(of: preflight) == nil)
    try (main + Data([0])).write(to: entry)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entry.path)
    #expect(scanner.confirmedInstallation(of: preflight) == nil)
    try main.write(to: entry)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entry.path)
    let installed = try await scanner.waitForInstallation(of: preflight, timeout: .seconds(2), interval: .milliseconds(5))
    #expect(installed.layout == .wrapped)
    #expect(scanner.scan().apps == [installed])
}

@Test func helperDoesNotExposeAccountDataAndClassifiesAuthenticationFailures() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let helper = folder.appendingPathComponent("ipatool")
    func provider(_ script: String) throws -> AppleAcquisition {
        try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        return AppleAcquisition(executable: helper, check: { _ in })
    }
    #expect(throws: AcquisitionError.missingHelper) {
        try AppleAcquisition.locate(selected: folder.appendingPathComponent("missing"))
    }
    let connected = try provider(#"printf '%s\n' '{"email":"sensitive@example.invalid","success":true}'"#)
    #expect(throws: AcquisitionError.unverifiedHelper) { try AppleAcquisition.verify(helper) }
    #expect(try connected.accountStatus() == .storedSession)
    let absent = try provider("""
    printf '%s\\n' '{"error":"failed to get account: secret-value","success":false}' >&2
    exit 1
    """)
    #expect(try absent.accountStatus() == .needsSignIn)
    let license = try provider("""
    printf '%s\\n' '{"error":"license is required","success":false}' >&2
    exit 1
    """)
    let destination = folder.appendingPathComponent("fixture.ipa")
    #expect(throws: AcquisitionError.license) {
        try license.download(appID: 123, bundleID: bundleID, to: destination, preferPad: true)
    }

    // Waiting for the person in the Keychain window isn't a connection problem, and gets minutes.
    let waiting = try provider("exec sleep 30")
    #expect(throws: AcquisitionError.keychain) { try waiting.accountStatus(limit: .milliseconds(300)) }
    #expect(AppleAcquisition.answerLimit >= .seconds(180))

    let slow = try provider("while :; do :; done")
    let request = Task.detached { try slow.accountStatus() }
    // Not from a task: on a Mac with few cores the blocking tests can hold every thread tasks run on.
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { request.cancel() }
    await #expect(throws: CancellationError.self) { try await request.value }
}

@Test func downloadClassifiesStorageAndDoesNotReadStatusCodesInsideNumbers() throws {
    try withTemporaryFolder { folder in
        let helper = folder.appendingPathComponent("ipatool")
        let destination = folder.appendingPathComponent("fixture.ipa")
        let cases: [(String, AcquisitionError)] = [
            ("write fixture.ipa.tmp: no space left on device", .storage),
            ("write fixture.ipa.tmp: disk quota exceeded", .storage),
            ("request failed with status 401", .signIn),
            ("lookup?id=1440147: dial tcp: no such host", .network),
            ("too many requests", .rateLimited),
            ("service unavailable", .appleService),
            ("unexpected EOF after 54012 bytes", .network),
        ]
        for (message, failure) in cases {
            let json = #"{"error":"\#(message)","success":false}"#
            try Data("#!/bin/sh\nprintf '%s\\n' '\(json)' >&2\nexit 1\n".utf8).write(to: helper)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
            let provider = AppleAcquisition(executable: helper, retryDelays: [], check: { _ in })
            #expect(throws: failure) {
                try provider.download(appID: 123, bundleID: bundleID, to: destination, preferPad: true)
            }
        }
    }
}

@Test func cancellingADownloadStopsTheHelper() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let helper = folder.appendingPathComponent("ipatool")
    let processFile = folder.appendingPathComponent("pid")
    let destination = folder.appendingPathComponent("fixture.ipa")
    let script = """
    #!/bin/sh
    printf 'partial' > '\(destination.path).tmp'
    printf '%s\\n' "$$" > '\(processFile.path)'
    while :; do :; done
    """
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
    let provider = AppleAcquisition(executable: helper, check: { _ in })
    let request = Task.detached {
        try provider.download(appID: 123, bundleID: bundleID, to: destination, preferPad: true)
    }
    @Sendable func processID() -> pid_t? {
        guard let text = try? String(contentsOf: processFile, encoding: .utf8), text.hasSuffix("\n") else { return nil }
        return pid_t(text.dropLast())
    }
    // On its own thread: other tests can hold every thread tasks run on.
    Thread.detachNewThread {
        for _ in 0..<500 where processID() == nil { usleep(10_000) }
        request.cancel()
    }
    await #expect(throws: CancellationError.self) { try await request.value }
    let running = try #require(processID())
    let status = kill(running, 0)
    let code = errno
    #expect(status == -1 && code == ESRCH)
    #expect(!FileManager.default.fileExists(atPath: destination.path))
}

@Test func stagingReportsTemporaryStorageFailures() throws {
    try withTemporaryFolder { folder in
        let source = folder.appendingPathComponent("original.ipa")
        try zip(fixture()).write(to: source)
        #expect(throws: IPAError.stagingStorage) {
            try InstallationPackage(parent: folder.appendingPathComponent("missing"))
        }
        let package = try InstallationPackage(parent: folder)
        defer { package.remove() }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: package.directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: package.directory.path) }
        #expect(throws: IPAError.stagingStorage) { try package.stage(source) }
    }
}

private func withTemporaryFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

private func plist(platform: String = "iPhoneOS", executable: String = "Control", id: String = bundleID) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: [
        "CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0", "CFBundleVersion": "7",
        "CFBundlePackageType": "APPL", "CFBundleSupportedPlatforms": [platform], "CFBundleExecutable": executable,
    ], format: .binary, options: 0)
}

private func fixture(main: Data = executable()) throws -> [Entry] {
    [
        Entry(root + "/Info.plist", try plist(), centralExtra: legacyCentral, localExtra: legacyLocal),
        Entry(root + "/Control", main, mode: 0o100755),
        Entry(root + "/_CodeSignature/CodeResources", Data("fixture-seal".utf8)),
    ]
}

private func executable(platform: Int32 = PLATFORM_IOS, cpu: UInt32 = 0x0100000c,
                        signed: Bool = true, encrypted: Bool = false, signatureOffset: UInt32? = nil) -> Data {
    var bytes = Data()
    let commands: UInt32 = 24 + (signed ? 16 : 0) + (encrypted ? 24 : 0)
    let commandEnd = 32 + commands
    let header: [UInt32] = [UInt32(MH_MAGIC_64), cpu, 0, UInt32(MH_EXECUTE),
                 1 + (signed ? 1 : 0) + (encrypted ? 1 : 0), commands, 0, 0,
                 UInt32(LC_BUILD_VERSION), 24, UInt32(platform), 0x000f0000, 0x00120000, 0]
    for word in header {
        bytes.appendLE(word)
    }
    if signed {
        let start = signatureOffset ?? (commandEnd + (encrypted ? 1 : 0))
        for word in [UInt32(LC_CODE_SIGNATURE), 16, start, 20] { bytes.appendLE(word) }
    }
    if encrypted {
        for word in [UInt32(LC_ENCRYPTION_INFO_64), 24, commandEnd, 1, 1, 0] { bytes.appendLE(word) }
        bytes.append(0)
    }
    if signed {
        bytes.append(contentsOf: [0xfa, 0xde, 0x0c, 0xc0, 0, 0, 0, 20, 0, 0, 0, 1,
                                 0, 0, 0, 0, 0, 0, 0, 20])
    }
    return bytes
}

private struct Entry {
    let name: String
    let bytes: Data
    let mode: Int
    let centralExtra: Data
    let localExtra: Data
    let localName: String
    let corruptCRC: Bool
    let deflated: Bool

    init(_ name: String, _ bytes: Data, mode: Int = 0o100644, centralExtra: Data = Data(),
         localExtra: Data = Data(), localName: String? = nil, corruptCRC: Bool = false, deflated: Bool = false) {
        self.name = name
        self.bytes = bytes
        self.mode = mode
        self.centralExtra = centralExtra
        self.localExtra = localExtra
        self.localName = localName ?? name
        self.corruptCRC = corruptCRC
        self.deflated = deflated
    }
}

private func extra(_ tag: UInt16, payload: Data) -> Data {
    var data = Data()
    data.appendLE(tag)
    data.appendLE(UInt16(payload.count))
    data.append(payload)
    return data
}

private func zip(_ entries: [Entry]) -> Data {
    var archive = Data()
    var central = Data()
    for entry in entries {
        let name = Data(entry.name.utf8)
        let localName = Data(entry.localName.utf8)
        let offset = UInt32(archive.count)
        let crc = UInt32(entry.bytes.withUnsafeBytes {
            crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(entry.bytes.count))
        }) ^ (entry.corruptCRC ? 1 : 0)
        let size = UInt32(entry.bytes.count)
        var packed = Data()
        if entry.deflated {
            // A final DEFLATE block with stored bytes. ZIP still uses method 8 and a data descriptor.
            packed.append(1)
            packed.appendLE(UInt16(size))
            packed.appendLE(~UInt16(size))
        }
        packed.append(entry.bytes)
        let packedSize = UInt32(packed.count)
        let flags: UInt16 = 0x0800 | (entry.deflated ? 8 : 0)
        let method: UInt16 = entry.deflated ? 8 : 0

        archive.appendLE(UInt32(0x04034b50))
        for field in [UInt16(20), flags, method, 0, 0] { archive.appendLE(field) }
        for field in [crc, packedSize, size] { archive.appendLE(entry.deflated ? 0 : field) }
        archive.appendLE(UInt16(localName.count))
        archive.appendLE(UInt16(entry.localExtra.count))
        archive.append(localName)
        archive.append(entry.localExtra)
        archive.append(packed)
        if entry.deflated {
            for field in [0x08074b50, crc, packedSize, size] { archive.appendLE(field) }
        }

        central.appendLE(UInt32(0x02014b50))
        for field in [UInt16(0x0314), 20, flags, method, 0, 0] { central.appendLE(field) }
        for field in [crc, packedSize, size] { central.appendLE(field) }
        for field in [UInt16(name.count), UInt16(entry.centralExtra.count), 0, 0, 0] { central.appendLE(field) }
        central.appendLE(UInt32(entry.mode << 16))
        central.appendLE(offset)
        central.append(name)
        central.append(entry.centralExtra)
    }
    let start = UInt32(archive.count)
    archive.append(central)
    archive.appendLE(UInt32(0x06054b50))
    for field in [UInt16(0), 0, UInt16(entries.count), UInt16(entries.count)] { archive.appendLE(field) }
    archive.appendLE(UInt32(central.count))
    archive.appendLE(start)
    archive.appendLE(UInt16(0))
    return archive
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var value = value.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}

@Test func preflightReadsTheStoresOwnVersionFromItsMetadata() throws {
    try withTemporaryFolder { folder in
        let metadata = try PropertyListSerialization.data(
            fromPropertyList: ["bundleShortVersionString": "157", "softwareVersionExternalIdentifier": 1],
            format: .xml, options: 0)
        let packageURL = folder.appendingPathComponent("store.ipa")
        try zip(try fixture() + [Entry("iTunesMetadata.plist", metadata)]).write(to: packageURL)
        #expect(try IPAPreflight.inspect(packageURL).storeVersion == "157")

        let plainURL = folder.appendingPathComponent("plain.ipa")
        try zip(try fixture()).write(to: plainURL)
        #expect(try IPAPreflight.inspect(plainURL).storeVersion == nil)
    }
}
