import LunaCore
import SwiftUI

enum UIFixture {
    /// Preview-only starting points for setup screenshots: `LunaFixtureWelcomeStep` (0–3),
    /// `LunaFixtureAccount` ("signedIn") and `LunaFixtureEnrollment` ("ready", "creating" or "notEnrolled").
    static var welcomeStep: Int {
        min(max(Bundle.main.object(forInfoDictionaryKey: "LunaFixtureWelcomeStep") as? Int ?? 0, 0), 3)
    }
    static var startsSignedIn: Bool {
        Bundle.main.object(forInfoDictionaryKey: "LunaFixtureAccount") as? String == "signedIn"
    }
    static var enrollmentState: String? {
        Bundle.main.object(forInfoDictionaryKey: "LunaFixtureEnrollment") as? String
    }

    /// `LunaFixtureProgress`: the preview plays a simulated install so progress can be seen and
    /// captured. Nothing is downloaded or installed.
    static var simulatesInstall: Bool {
        Bundle.main.object(forInfoDictionaryKey: "LunaFixtureProgress") as? Bool == true
    }

    /// `LunaFixtureInstallResult`: "launchProblem" shows the installed sheet for an app that closed at
    /// launch; "needsICloud" shows one that needs iCloud; "needsNewerMacOS" shows the macOS version message. Nothing is installed.
    static var installResult: String? {
        Bundle.main.object(forInfoDictionaryKey: "LunaFixtureInstallResult") as? String
    }

    /// A sample crash explanation, shaped like the report for an app missing CoreNFC's Swift library.
    static let launchProblem = LaunchProblem(
        kind: .missingLibrary("libswiftCoreNFC.dylib"),
        details: """
        DYLD Library missing
        Library not loaded: @rpath/libswiftCoreNFC.dylib
        Referenced from: /Applications/Field Atlas.app/Frameworks/AtlasNFC.framework/AtlasNFC
        """,
        report: URL(fileURLWithPath: "/tmp/Field Atlas-2026-12-12-120000.ips"))

    /// A sample crash explanation, shaped like the report for an app CloudKit stopped.
    static let iCloudProblem = LaunchProblem(
        kind: .needsICloud,
        details: """
        SIGNAL Trace/BPT trap: 5

        Crashing thread:
          CloudKit
          Field Atlas

        macOS logged that the app has no iCloud permission (com.apple.developer.icloud-services).
        """,
        report: URL(fileURLWithPath: "/tmp/Field Atlas-2026-12-12-120000.ips"))

    static func listings(in region: Storefront) -> [StoreApp] {
        [
            listing(101, "Field Atlas", "field-atlas", "2.1.0",
                    "Collect places from field walks and keep a reference for your next trip.", in: region),
            listing(102, "Field Journal", "field-journal", "1.3.0",
                    "Keep short observations and organize them into journals.", in: region),
            listing(103, "Orbit Tasks", "orbit-tasks", "3.2.0",
                    "Build a daily task list with separate lists for work and home.", in: region),
        ]
    }

    /// A sample release, so the update alert can be previewed without a network or a token.
    static let releaseTransport: ReleaseTransport = { request in
        // Always one minor version ahead of this build, so the preview has an update to show.
        let current = appVersion.name.split(separator: ".").compactMap { Int($0.prefix { $0.isNumber }) }
        let tag = "v\(current.first ?? 1).\((current.count > 1 ? current[1] : 0) + 1).0"
        let body = """
        [{"tag_name":"\(tag)","draft":false,"prerelease":false,"published_at":"2027-01-15T12:00:00Z",
          "body":"## Sample release notes\\n\\n- Faster search with **keyboard** navigation\\n- Clearer progress while an app is prepared\\n- Fixes for narrow windows\\n\\n<!-- install -->\\nInstall steps"}]
        """
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil) else {
            throw ReleaseCheckError.unavailable
        }
        return (Data(body.utf8), response)
    }

    private static func listing(_ id: Int64, _ name: String, _ slug: String, _ version: String,
                                _ summary: String, in region: Storefront) -> StoreApp {
        var details = StoreDetails()
        details.genre = "Productivity"
        details.price = "Free"
        details.minimumOS = "16.0"
        details.listedBytes = 18_473_000
        details.summary = summary
        details.releaseNotes = "Improves keyboard navigation and adds more text sizes."
        return StoreApp(id: id, bundleID: "app.luna.local.preview.\(slug)", name: name,
                        developer: "Sample Studio", version: version, storefront: region, details: details)
    }
}

/// Holds a preview token in memory only.
final class FixtureTokenStore: ReleaseTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: ReleaseToken?

    func load() throws -> ReleaseToken? { lock.withLock { token } }
    func save(_ token: ReleaseToken) throws { lock.withLock { self.token = token } }
    func delete() throws { lock.withLock { token = nil } }
}

/// A local design drawn only for sample listings and bundles.
struct FixtureArtwork: View {
    let name: String
    let size: CGFloat

    var body: some View {
        let initial = String(name.prefix(1))
        let colors: [Color] = switch initial {
        case "A": [.teal, .blue]
        case "F": [.indigo, .purple]
        case "O": [.blue, .indigo]
        case "S": [.purple, .pink]
        default: [.mint, .teal]
        }
        RoundedRectangle(cornerRadius: size * 0.22)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Text(initial)
                    .font(.system(size: size * 0.51, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
