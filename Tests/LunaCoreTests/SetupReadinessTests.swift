import Foundation
import Testing
@testable import LunaCore

@Test func readinessFindsOnlyAppStoreMobileApps() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let manager = FileManager.default
    func make(_ path: String, file: Bool = false) throws {
        let url = folder.appendingPathComponent(path)
        if file {
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        } else {
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
    // An App Store iPhone app.
    try make("Zeta Notes.app/Wrapper/iTunesMetadata.plist", file: true)
    try make("Zeta Notes.app/Wrapper/Notes.app/SC_Info")
    try make("Atlas.app/Wrapper/iTunesMetadata.plist", file: true)
    try make("Atlas.app/Wrapper/AtlasV2.app/SC_Info")
    // A Luna-converted app: no Wrapper.
    try make("Converted.app/Frameworks")
    // A wrapper without licenses, and a regular Mac app.
    try make("Half.app/Wrapper/iTunesMetadata.plist", file: true)
    try make("Half.app/Wrapper/Half.app")
    try make("Pages.app/Contents/_MASReceipt")

    let found = SetupReadiness.appStoreMobileApps(in: [folder, folder.appendingPathComponent("missing")])
    #expect(found == ["Atlas", "Zeta Notes"])
}

@Test func readinessReadsThisMac() {
    let readiness = SetupReadiness.current(folders: [])
    #expect(readiness.appleSilicon)
    #expect(readiness.freeBytes != nil)
    #expect(!readiness.hasMobileApp)
    #expect(SetupReadiness.isAdministrator(user: "root") == SetupReadiness.isAdministrator(user: "root"))
    #expect(!SetupReadiness.isAdministrator(user: "nobody"))
}
