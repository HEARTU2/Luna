import Foundation
import Testing
@testable import LunaCore

@Test func theReviewedIpatoolReleaseIsPinned() {
    let pin = HelperTool.ipatool
    #expect(pin.version == "2.8.3")
    #expect(pin.archiveMember == "bin/ipatool-2.8.3-macos-arm64")
    #expect(pin.archiveDigest == "289900f27cad996739d1a7a4e093f4d1729560ee5392612ba161933b97e4aef0")
    #expect(pin.binaryDigest == "0f613f01aefd9279cfea78ee406fa73d0e5445248da2673c4676d4d3a7063393")
    #expect(pin.licenseDigest == "3466fcf0483597283e184031a9f1f0d142d7f41004452cf7714182742a503a95")
    #expect(AppleAcquisition.version == pin.version && AppleAcquisition.pinnedDigest == pin.binaryDigest)
    #expect(AppleAcquisition.releasePage.absoluteString == "https://github.com/majd/ipatool/releases/tag/v2.8.3")
    for error in [AcquisitionError.missingHelper, .unverifiedHelper] {
        #expect(error.localizedDescription.contains("ipatool \(pin.version)"))
    }
}

/// A Mac that ran an earlier Luna still has that release's ipatool in the private folder.
@Test func anOlderManagedCopyIsReplacedByTheBundledOne() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luna-helper-test-\(UUID().uuidString)")
    let managed = folder.appendingPathComponent("managed", isDirectory: true)
    let bundled = folder.appendingPathComponent("bundled", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let newer = Data("#!/bin/sh\necho newer\n".utf8)
    for (directory, contents) in [(managed, Data("#!/bin/sh\necho older\n".utf8)), (bundled, newer)] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("ipatool")
        try contents.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    }
    let pin = HelperTool(id: "ipatool", displayName: "ipatool", version: "next", archiveMember: "bin/ipatool",
                         archiveDigest: "", binaryDigest: try FileDigest.regularFile(
                            bundled.appendingPathComponent("ipatool"), limit: 1024).hex)

    // Settings may also still point at the older private copy.
    let ready = try Helpers.prepare(pin, selected: managed.appendingPathComponent("ipatool"),
                                    in: managed, bundled: bundled)
    #expect(try Data(contentsOf: ready) == newer)
    #expect(ready.deletingLastPathComponent().lastPathComponent == "managed")
}

/// A stand-in ipatool that counts its runs. `body` sees the run number as `$n`.
private struct CountingHelper {
    let folder: URL
    var executable: URL { folder.appendingPathComponent("ipatool") }
    var destination: URL { folder.appendingPathComponent("fixture.ipa") }
    var count: Int {
        let log = try? String(contentsOf: folder.appendingPathComponent("runs"), encoding: .utf8)
        return log?.split(separator: "\n").count ?? 0
    }

    init(_ body: String) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("luna-retry-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let runs = folder.appendingPathComponent("runs").path
        try Data("#!/bin/sh\necho run >> '\(runs)'\nn=$(($(wc -l < '\(runs)')))\n\(body)\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    func provider(delays: [Duration] = [.zero, .zero]) -> AppleAcquisition {
        AppleAcquisition(executable: executable, retryDelays: delays, check: { _ in })
    }

    func download(delays: [Duration] = [.zero, .zero], limits: AppleAcquisition.Limits = .download) throws {
        try provider(delays: delays).download(appID: 1, bundleID: "example.app", to: destination,
                                              preferPad: true, limits: limits)
    }

    func purchase() throws {
        try provider().purchase(appID: 1, bundleID: "example.app", preferPad: true)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

private func refuse(_ message: String) -> String {
    #"printf '%s\n' '{"error":"\#(message)","success":false}'; exit 1"#
}

private let succeed = #"printf '%s\n' '{"success":true}'"#

@Test(arguments: ["dial tcp: no such host", "service unavailable"])
func aBriefNetworkFailureIsRetriedQuietly(message: String) throws {
    let download = try CountingHelper("""
    if [ "$n" = 1 ]; then \(refuse(message)); fi
    printf 'package' > fixture.ipa
    \(succeed)
    """)
    defer { download.remove() }
    try download.download()
    #expect(download.count == 2)

    let purchase = try CountingHelper("if [ \"$n\" = 1 ]; then \(refuse(message)); fi\n\(succeed)")
    defer { purchase.remove() }
    try purchase.purchase()
    #expect(purchase.count == 2)
}

@Test func retriesStopAfterTwo() throws {
    let fake = try CountingHelper(refuse("connection reset by peer"))
    defer { fake.remove() }
    #expect(throws: AcquisitionError.network) { try fake.download() }
    #expect(fake.count == 3)
    #expect(throws: AcquisitionError.network) { try fake.purchase() }
    #expect(fake.count == 6)
    #expect(AppleAcquisition(executable: fake.executable).retryDelays == [.seconds(2), .seconds(5)])
}

@Test(arguments: [("not logged in", AcquisitionError.signIn), ("license is required", .license),
                  ("too many requests", .rateLimited), ("no space left on device", .storage)])
func aSignInFailureIsNotRetried(message: String, failure: AcquisitionError) throws {
    let fake = try CountingHelper(refuse(message))
    defer { fake.remove() }
    #expect(throws: failure) { try fake.download() }
    #expect(fake.count == 1)
    #expect(throws: failure) { try fake.purchase() }
    #expect(fake.count == 2)
}

@Test func aStalledDownloadIsRetriedOnceButTheOverallDeadlineIsNot() throws {
    // Silent and writing nothing; `exec` so stopping the helper stops the wait too.
    let stalled = try CountingHelper("exec sleep 30")
    defer { stalled.remove() }
    #expect(throws: AcquisitionError.timeout) {
        try stalled.download(limits: .init(total: .seconds(60), stall: .seconds(3)))
    }
    #expect(stalled.count == 2)

    let slow = try CountingHelper("exec sleep 30")
    defer { slow.remove() }
    #expect(throws: AcquisitionError.timeout) {
        try slow.download(limits: .init(total: .seconds(3), stall: nil))
    }
    #expect(slow.count == 1)
}

@Test func cancellingWhileWaitingToRetryStops() async throws {
    let fake = try CountingHelper(refuse("network is unreachable"))
    defer { fake.remove() }
    let request = Task.detached { try fake.download(delays: [.seconds(600)]) }
    // On its own thread: other tests can hold every thread tasks run on.
    Thread.detachNewThread {
        for _ in 0..<500 where fake.count == 0 { usleep(10_000) }
        // The helper has run; give Luna a moment to read its answer and start waiting.
        usleep(500_000)
        request.cancel()
    }
    await #expect(throws: CancellationError.self) { try await request.value }
    #expect(fake.count == 1)
}

private func failure(for message: String) throws -> AcquisitionError? {
    let fake = try CountingHelper(refuse(message))
    defer { fake.remove() }
    do {
        try fake.download(delays: [])
        return nil
    } catch {
        return error as? AcquisitionError
    }
}

@Test(arguments: [
    "failed to purchase item with param 'STDQ': failed to accept App Store terms: request failed: 401",
    "failed to accept App Store terms: missing license",
    "apple still requires terms acceptance after confirming the current terms",
])
func newAppStoreTermsAreReportedBeforeSignInOrLicenseWords(message: String) throws {
    #expect(try failure(for: message) == .terms)
}

@Test func aTemporarilyUnavailableItemIsAppleService() throws {
    #expect(try failure(for: "item is temporarily unavailable") == .appleService)
    #expect(try failure(for: "request failed: gateway timeout") == .appleService)
}

@Test func aPaidAppRefusalIsReported() throws {
    #expect(try failure(for: "purchasing paid apps is not supported") == .paidApp)
}

@Test(arguments: ["request failed: timeout", "read tcp: i/o timeout", "context deadline exceeded",
                  "download is incomplete: unexpected EOF"])
func timeoutsAndCutConnectionsAreNetworkFailures(message: String) throws {
    #expect(try failure(for: message) == .network)
}

@Test func everyNewMessageSaysWhatToDo() {
    #expect(AcquisitionError.terms.localizedDescription
        == "Apple has new App Store terms. Open the App Store, accept them, then try again.")
    let unavailable = AcquisitionError.unavailable.localizedDescription
    #expect(!unavailable.contains("ipatool") && !unavailable.contains("IPA"))
    #expect(unavailable.contains("try again"))
    // Words that only contain the letters "eof" don't count as a cut connection.
    #expect((try? failure(for: "whereof nobody knows")) == .unavailable)
}

@Test func addingAnAppIsAskedOnceAndOnlyAYesIsRemembered() throws {
    let suite = "luna-terms-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(!AddAppApproval(defaults: defaults).given)
    AddAppApproval(defaults: defaults).remember()
    #expect(AddAppApproval(defaults: defaults).given)
    #expect(AddAppApproval.termsPage.absoluteString == "https://www.apple.com/legal/internet-services/itunes/")
}

@Test func stoppingToAskBeforeAddingAnAppLeavesNothingToInspect() {
    var receipt = OperationReceipt(bundleID: "example.app", name: "Example", previous: nil, version: "", build: "")
    receipt.stage = "stopped before installation"
    receipt.outcome = "approval needed"
    #expect(!receipt.needsInspection)
}
