import Foundation
import Testing

@testable import LunaCore

@Test func catalogParsesNamesAndLinks() throws {
    let query = try CatalogQuery("  Café & C++  ")
    #expect(query.match == .name("Café & C++"))
    let link = try CatalogQuery("https://apps.apple.com/gb/app/a-name/id389801252?pt=12#extra")
    #expect(link.match == .appID(389801252))
    #expect(link.storefront == Storefront("gb"))
    let legacy = try CatalogQuery("https://itunes.apple.com/app/id582007913", storefront: Storefront("ca")!)
    #expect(legacy.storefront == Storefront("ca"))
    let bare = try CatalogQuery("apps.apple.com/gb/app/a-name/id389801252")
    #expect(bare.match == .appID(389801252))
    #expect(bare.storefront == Storefront("gb"))
}

@Test(arguments: ["Call of Duty: Mobile", "24/7 Fitness", "AC/DC", "Re:Zero", "@Voice Aloud", "Tic Tac Toe: 2/3 Player"])
func catalogAcceptsNamesWithPunctuation(_ name: String) throws {
    #expect(try CatalogQuery(name).match == .name(name))
}

@Test(arguments: [
    "", "https://apps.apple.com.example/us/app/id1", "https://apps.apple.com@evil.example/app/id1",
    "https://someone@apps.apple.com/app/id1", "https://apps.apple.com:443/app/id1",
    "http://apps.apple.com/app/id1", "mailto:someone@example.com", "App\nName",
    "https://apps.apple.com/us/mac-app/id1", "https://apps.apple.com/us/app/../id1",
    "https://apps.apple.com/us/app/name%2Fother/id1", "https://apps.apple.com/us/app/id0",
    "https://apps.apple.com/us/app/id+1", "https://apps.apple.com/us/app/id999999999999999999999",
    "https://apps.apple.com/us/app/id1/extra", "https://apps.apple.com/gb//app/id1",
    "https://apps.apple.com/invalid/app/id1", "https://apps.apple.com/zz/app/id1",
    "apps.apple.com@evil.example/app/id1", "apps.apple.com.example/us/app/id1", "apps.apple.com/us/mac-app/id1",
    "https://%61pps.apple.com/app/id1", "https://apps.apple.com/app/id%31",
])
func catalogRejectsInvalidInput(_ input: String) {
    #expect(throws: CatalogError.invalidInput) { try CatalogQuery(input) }
}

@Test func catalogEncodesNamesAndMergesPhoneAndPad() async throws {
    let catalog = AppleCatalog { url in
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "https")
        #expect(parts.host == "itunes.apple.com")
        #expect(parts.path == "/search")
        #expect(parts.percentEncodedQuery?.contains("C%2B%2B") == true)
        let items = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        #expect(items["term"] == "C++ & Café")
        #expect(items["country"] == "us")
        switch items["entity"] {
        case "software": return response([record(19), record(99, kind: "desktopSoftware")])
        case "iPadSoftware": return response([record(19), record(27, kind: "iPadSoftware")])
        default:
            Issue.record("Unexpected entity")
            return response([])
        }
    }
    let results = try await catalog.find(CatalogQuery("C++ & Café"))
    #expect(results.map(\.id) == [19, 27])
}

@Test func exactLookupChecksIDsAndDoesNotForwardTracking() async throws {
    let catalog = AppleCatalog { url in
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.path == "/lookup")
        #expect(parts.queryItems == [.init(name: "id", value: "42"), .init(name: "country", value: "gb")])
        #expect(parts.fragment == nil)
        return response([record(7), record(42)])
    }
    let results = try await catalog.find(CatalogQuery("https://apps.apple.com/gb/app/id42?private=tag#fragment"))
    #expect(results.map(\.id) == [42])
    #expect(results.first?.storeURL.absoluteString == "macappstore://apps.apple.com/gb/app/id42")
}

@Test func bundleLookupFiltersLookalikesAndRejectsInvalidIDs() async throws {
    let catalog = AppleCatalog { url in
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.queryItems?.first == .init(name: "bundleId", value: "example.app1,example.app3"))
        return response([record(1), record(2), record(3)])
    }
    let results = try await catalog.lookup(bundleIDs: ["example.app3", "example.app1"], storefront: .us)
    #expect(results.map(\.id) == [1, 3])
    await #expect(throws: CatalogError.invalidBundleIdentifiers) {
        try await catalog.lookup(bundleIDs: ["example.app1,example.app2"], storefront: .us)
    }
}

@Test func catalogDistinguishesEmptyFromBadPayloadOrOutage() async throws {
    let query = try CatalogQuery("https://apps.apple.com/us/app/id42")
    let empty = AppleCatalog { _ in response([]) }
    #expect(try await empty.find(query).isEmpty)
    let bad = AppleCatalog { _ in Data(#"{"resultCount":1,"results":[]}"#.utf8) }
    await #expect(throws: CatalogError.invalidResponse) { try await bad.find(query) }
    let offline = AppleCatalog { _ in throw CatalogError.unavailable }
    await #expect(throws: CatalogError.unavailable) { try await offline.find(query) }
}

@Test func storefrontMacEligibilityMatchesTheSelectedListing() async throws {
    let app = StoreApp(id: 42, bundleID: "example.app42", name: "Fixture", developer: nil, version: nil,
                       storefront: Storefront("gb")!)
    let samples: [(String, Bool?, String, AppleCatalog.MacAvailability)] = [
        ("pad", true, "42", .listed),
        ("mac", false, "42", .nativeMac),
        ("phone", false, "42", .mobileOnly),
        ("pad", nil, "42", .unknown),
        ("pad", true, "999", .unknown),
    ]
    for (platform, compatible, id, availability) in samples {
        let catalog = AppleCatalog(fetch: { _ in response([]) }, fetchProduct: { url in
            #expect(url.absoluteString == "https://apps.apple.com/gb/app/id42")
            var lockup: [String: Any] = ["adamId": id, "bundleId": "example.app42"]
            if let compatible { lockup["isIOSBinaryMacOSCompatible"] = compatible }
            let page = ["data": [["data": ["appPlatforms": [platform], "lockup": lockup]]]]
            let json = try JSONSerialization.data(withJSONObject: page)
            return Data(#"<script type="application/json" id="serialized-server-data">"#.utf8) +
                json + Data("</script>".utf8)
        })
        #expect(try await catalog.macAvailability(for: app) == availability)
    }
    let unrecognized = AppleCatalog { _ in Data("Requires macOS".utf8) }
    #expect(try await unrecognized.macAvailability(for: app) == .unknown)
}

@Test func transportErrorsSeparateOfflineFromOtherOutages() {
    for code in [URLError.Code.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed] {
        #expect(CatalogError.transportFailure(URLError(code)) == .offline)
    }
    #expect(CatalogError.transportFailure(URLError(.timedOut)) == .unavailable)
    #expect(CatalogError.transportFailure(URLError(.cannotFindHost)) == .unavailable)
    #expect(CatalogError.transportFailure(CatalogError.invalidResponse) == .invalidResponse)
}

@Test func listingDetailsKeepOnlyTrustedArtworkAndNeverHideAListing() async throws {
    var full = record(1)
    full["artworkUrl512"] = "https://evil.example/icon.png"
    full["artworkUrl100"] = "https://is1-ssl.mzstatic.com/image/thumb/a/100x100bb.jpg"
    full["formattedPrice"] = "Free"
    full["primaryGenreName"] = "Utilities"
    full["fileSizeBytes"] = "2048"
    full["currentVersionReleaseDate"] = "2026-11-23T13:20:47Z"
    full["description"] = " Line one\u{0007}\nLine two "
    var odd = record(2)
    odd["fileSizeBytes"] = 17
    let payload = response([full, odd])
    let results = try await AppleCatalog { _ in payload }.find(CatalogQuery("https://apps.apple.com/us/app/id1"))
    let details = try #require(results.first?.details)
    #expect(details.artworkURL?.host() == "is1-ssl.mzstatic.com")
    #expect(details.price == "Free")
    #expect(details.listedBytes == 2048)
    #expect(details.updated != nil)
    #expect(details.summary == "Line one\nLine two")
    // Unexpected display metadata drops the details, not the listing.
    let other = try await AppleCatalog { _ in payload }.find(CatalogQuery("https://apps.apple.com/us/app/id2"))
    #expect(other.first?.id == 2)
    #expect(other.first?.details == StoreDetails())
}

@Test(arguments: [
    "http://is1-ssl.mzstatic.com/a.png", "https://mzstatic.com.evil.example/a.png",
    "https://user@is1-ssl.mzstatic.com/a.png", "https://is1-ssl.mzstatic.com:8443/a.png", "file:///tmp/a.png",
])
func artworkRejectsUntrustedLocations(_ address: String) throws {
    #expect(!isTrustedArtworkURL(try #require(URL(string: address))))
}

@Test func versionsCompareNumericallyAndKeepUnknownValues() {
    #expect(CatalogVersionStatus.compare(installed: "4.9", listed: "4.10") == .newer)
    #expect(CatalogVersionStatus.compare(installed: "4.10.0", listed: "4.10") == .same)
    #expect(CatalogVersionStatus.compare(installed: "5.0", listed: "4.10") == .older)
    #expect(CatalogVersionStatus.compare(installed: "5.0 beta", listed: "5.1") == .unknown)
    #expect(CatalogVersionStatus.compare(installed: "5.0", listed: nil) == .unknown)
    #expect(CatalogVersionStatus.compare(installed: "5..0", listed: "5.1") == .unknown)
    #expect(CatalogVersionStatus.compare(installed: "4.0", listed: "v4.4.27") == .newer)
    #expect(CatalogVersionStatus.compare(installed: "4.4.27", listed: "V4.4.27") == .same)
}

@Test func catalogComparisonDistinguishesVersionShapesAndBuilds() {
    #expect(CatalogVersionStatus.compareCatalog(installed: "2.0.0", listed: "157") == .unknown)
    #expect(CatalogVersionStatus.compareCatalog(installed: "156", listed: "157") == .newer)
    #expect(CatalogVersionStatus.compareCatalog(installed: "1.9", listed: "2.0") == .newer)
    #expect(CatalogVersionStatus.compareCatalog(installed: "2.0 beta", listed: "2.1") == .unknown)
    #expect(!isNewerPackage(version: "2.0", build: "5", thanVersion: "2.0", build: nil))
    #expect(isNewerPackage(version: "2.0", build: "6", thanVersion: "2.0", build: "5"))
}

@Test func listingLinkPreservesApplePathAndRejectsMismatchedListingIdentity() async throws {
    var valid = record(42)
    valid["trackViewUrl"] = "https://apps.apple.com/gb/app/sample/id42?tracking=sample#extra"
    valid["features"] = ["iosUniversal"]
    var mismatch = record(43)
    mismatch["trackViewUrl"] = "https://apps.apple.com/us/app/sample/id42"
    let payload = response([valid, mismatch])
    let catalog = AppleCatalog { _ in payload }
    let first = try await catalog.find(CatalogQuery("https://apps.apple.com/gb/app/id42")).first
    #expect(first?.webListingURL.absoluteString == "https://apps.apple.com/gb/app/sample/id42")
    #expect(first?.details.platforms == "iPhone and iPad")
    let second = try await catalog.find(CatalogQuery("https://apps.apple.com/gb/app/id43")).first
    #expect(second?.webListingURL.absoluteString == "https://apps.apple.com/gb/app/id43")
    #expect(Storefront.supported.contains(.us))
    #expect(!Storefront.supported.contains(Storefront("aq")!))
}

private func record(_ id: Int, kind: String = "software") -> [String: Any] {
    ["trackId": id, "trackName": "Fixture app", "kind": kind, "bundleId": "example.app\(id)", "version": "1.2.3"]
}

private func response(_ records: [[String: Any]]) -> Data {
    try! JSONSerialization.data(withJSONObject: ["resultCount": records.count, "results": records])
}
