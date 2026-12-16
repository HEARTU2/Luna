import Foundation

public struct Storefront: Equatable, Hashable, Sendable {
    public let code: String

    public init?(_ code: String) {
        guard code.utf8.count == 2, code.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0)
        }), Locale.Region.isoRegions.contains(Locale.Region(code.uppercased())) else { return nil }
        self.code = code.lowercased()
    }

    public static let us = Storefront("us")!
    public static var system: Self { Locale.current.region.flatMap { Self($0.identifier) }.flatMap { value in
        supported.contains(value) ? value : nil
    } ?? .us }

    // Apple lists the country codes for its media services separately from ISO regions.
    public static let supported = """
    af al dz ao ai ag ar am au at az bs bh bb by be bz bj bm bt bo ba bw br vg bn bg bf kh cm ca cv ky
    td cl cn co cg cd cr ci hr cy cz dk dm do ec eg sv ee sz fj fi fr ga gm ge de gh gr gd gt gw gy
    hn hk hu is in id iq ie il it jm jp jo kz ke xk kw kg la lv lb lr ly lt lu mo mg mw my mv ml mt
    mr mu mx fm md mn me ms ma mz mm na nr np nl nz ni ne ng mk no om pk pw pa pg py pe ph pl pt qa
    ro ru rw kn lc vc st sa sn rs sc sl sg sk si sb za kr es lk sr se ch tw tj tz th to tt tn tr tc
    ug ua ae gb us uy uz vu ve vn ye zm zw
    """.split(whereSeparator: \.isWhitespace).compactMap { Self(String($0)) }

    public var name: String { Locale.current.localizedString(forRegionCode: code.uppercased()) ?? code.uppercased() }
}

public enum CatalogError: LocalizedError {
    case invalidInput, invalidBundleIdentifiers, offline, unavailable, invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidInput: "Enter an app name or an HTTPS App Store app link."
        case .invalidBundleIdentifiers: "The catalog lookup contains invalid app identifiers."
        case .offline: "This Mac appears to be offline. Check the internet connection and try again."
        case .unavailable: "Apple’s catalog is unavailable. Check the connection or try again later."
        case .invalidResponse: "Apple’s catalog returned an unexpected response."
        }
    }

    static func transportFailure(_ error: Error) -> Self {
        if let known = error as? Self { return known }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return .offline
        default: return .unavailable
        }
    }
}

public struct CatalogQuery: Equatable, Sendable {
    public enum Match: Equatable, Sendable {
        case name(String)
        case appID(Int64)
    }

    public let match: Match
    public let storefront: Storefront

    public init(_ input: String, storefront: Storefront = .us) throws {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 2048,
              value.rangeOfCharacter(from: .controlCharacters) == nil,
              !value.contains("\\") else { throw CatalogError.invalidInput }

        let bareLink = ["apps.apple.com", "itunes.apple.com"].contains { value.lowercased().hasPrefix($0) }
        if bareLink { value = "https://" + value }
        // App names may contain ":", "/" and "@" ("24/7", "Call of Duty: Mobile"); addresses have a scheme.
        if value.contains("://") || value.lowercased().hasPrefix("mailto:") {
            guard let parts = URLComponents(string: value),
                  parts.scheme?.lowercased() == "https",
                  let host = parts.host?.lowercased(), ["apps.apple.com", "itunes.apple.com"].contains(host),
                  parts.percentEncodedHost?.lowercased() == host,
                  parts.user == nil, parts.password == nil, parts.port == nil else {
                throw CatalogError.invalidInput
            }
            var path = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
            guard path.first == "" else { throw CatalogError.invalidInput }
            path.removeFirst()
            if path.last == "" { path.removeLast() }

            var linkStorefront = storefront
            if let prefix = path.first, prefix != "app" {
                guard let region = Storefront(String(prefix)) else { throw CatalogError.invalidInput }
                linkStorefront = region
                path.removeFirst()
            }
            guard (2...3).contains(path.count), path.first == "app",
                  !path.contains(where: \.isEmpty),
                  let last = path.last, last.hasPrefix("id"),
                  last.dropFirst(2).utf8.allSatisfy({ (48...57).contains($0) }),
                  let id = Int64(last.dropFirst(2)), id > 0 else {
                throw CatalogError.invalidInput
            }
            if path.count == 3 {
                guard let slug = path[1].removingPercentEncoding,
                      slug != ".", slug != "..",
                      !slug.contains("/"), !slug.contains("\\"),
                      slug.rangeOfCharacter(from: .controlCharacters) == nil else {
                    throw CatalogError.invalidInput
                }
            }
            self.match = .appID(id)
            self.storefront = linkStorefront
        } else {
            guard value.utf8.count <= 160 else { throw CatalogError.invalidInput }
            self.match = .name(value)
            self.storefront = storefront
        }
    }
}

/// Optional public listing metadata. Absent or unexpected values stay empty.
public struct StoreDetails: Equatable, Sendable {
    public var artworkURL: URL?
    public var listingURL: URL?
    public var platforms: String?
    public var price: String?
    /// Numeric catalog price. Zero is free; nil is unconfirmed.
    public var priceValue: Double?
    public var genre: String?
    /// The catalog's size figure. A device download can be noticeably smaller.
    public var listedBytes: Int64?
    public var minimumOS: String?
    public var updated: Date?
    public var releaseNotes: String?
    public var summary: String?

    public var isPaid: Bool { (priceValue ?? 0) > 0 }

    public init() {}
}

public struct StoreApp: Equatable, Identifiable, Sendable {
    public let id: Int64
    public let bundleID: String
    public let name: String
    public let developer: String?
    public let version: String?
    public let storefront: Storefront
    public var details = StoreDetails()

    public init(id: Int64, bundleID: String, name: String, developer: String?, version: String?,
                storefront: Storefront, details: StoreDetails = StoreDetails()) {
        self.id = id
        self.bundleID = bundleID
        self.name = name
        self.developer = developer
        self.version = version
        self.storefront = storefront
        self.details = details
    }

    public var storeURL: URL { Self.storeURL(id: id, storefront: storefront) }

    public var webListingURL: URL {
        details.listingURL ?? URL(string: "https://apps.apple.com/\(storefront.code)/app/id\(id)")!
    }

    static func storeURL(id: Int64, storefront: Storefront) -> URL {
        URL(string: "macappstore://apps.apple.com/\(storefront.code)/app/id\(id)")!
    }
}

/// Artwork is loaded only over HTTPS from Apple's image hosts.
public func isTrustedArtworkURL(_ url: URL) -> Bool {
    guard url.absoluteString.utf8.count <= 2048,
          let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          parts.scheme == "https", let host = parts.host?.lowercased(),
          parts.user == nil, parts.password == nil, parts.port == nil else { return false }
    return host.hasSuffix(".mzstatic.com")
}

func isBundleIdentifier(_ identifier: String) -> Bool {
    let components = identifier.split(separator: ".", omittingEmptySubsequences: false)
    return identifier.utf8.count <= 255 && components.count >= 2 && components.allSatisfy { part in
        !part.isEmpty && part.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
        }
    }
}

public struct AppleCatalog: Sendable {
    typealias Fetch = @Sendable (URL) async throws -> Data
    private let fetch: Fetch
    private let fetchProduct: Fetch

    public enum MacAvailability: Equatable, Sendable {
        case listed, nativeMac, mobileOnly, unknown
    }

    public init() {
        let session = AppleCatalogSession()
        fetch = { try await session.data(for: $0, accept: "application/json") }
        fetchProduct = { try await session.data(for: $0, accept: "text/html") }
    }

    init(fetch: @escaping Fetch, fetchProduct: Fetch? = nil) {
        self.fetch = fetch
        self.fetchProduct = fetchProduct ?? fetch
    }

    public func macAvailability(for app: StoreApp) async throws -> MacAvailability {
        let url = URL(string: "https://apps.apple.com/\(app.storefront.code)/app/id\(app.id)")!
        let data = try await fetchProduct(url)
        // App Store web data is a storefront hint. Unknown fields or layouts leave eligibility unknown.
        guard let page = String(data: data, encoding: .utf8),
              let start = page.range(of: #"<script type="application/json" id="serialized-server-data">"#),
              let end = page.range(of: "</script>", range: start.upperBound..<page.endIndex),
              let response = try? JSONDecoder().decode(ProductPage.self, from: Data(page[start.upperBound..<end.lowerBound].utf8)),
              let product = response.data.first?.data,
              product.lockup.adamId == String(app.id), product.lockup.bundleId == app.bundleID else { return .unknown }
        if product.appPlatforms.contains("mac") { return .nativeMac }
        if product.lockup.isIOSBinaryMacOSCompatible == true { return .listed }
        return product.lockup.isIOSBinaryMacOSCompatible == false ? .mobileOnly : .unknown
    }

    private struct ProductPage: Decodable {
        struct Entry: Decodable {
            struct Product: Decodable {
                struct Lockup: Decodable {
                    let adamId: String
                    let bundleId: String
                    let isIOSBinaryMacOSCompatible: Bool?
                }
                let appPlatforms: [String]
                let lockup: Lockup
            }
            let data: Product?
        }
        let data: [Entry]
    }

    public func find(_ query: CatalogQuery) async throws -> [StoreApp] {
        switch query.match {
        case .name(let name):
            let search: @Sendable (String) async throws -> [StoreApp] = { entity in
                try await load("search", [
                    .init(name: "term", value: name),
                    .init(name: "media", value: "software"),
                    .init(name: "entity", value: entity),
                    .init(name: "limit", value: "12"),
                ], storefront: query.storefront)
            }
            async let phone = search("software")
            async let pad = search("iPadSoftware")
            let results = try await phone + pad
            var seen = Set<Int64>()
            return results.filter { seen.insert($0.id).inserted }
        case .appID(let id):
            return try await load("lookup", [.init(name: "id", value: String(id))], storefront: query.storefront,
                                  includeMac: true)
                .filter { $0.id == id }
        }
    }

    public func lookup(bundleIDs: [String], storefront: Storefront) async throws -> [StoreApp] {
        let ids = Set(bundleIDs)
        guard ids.count <= 10, ids.allSatisfy(isBundleIdentifier) else {
            throw CatalogError.invalidBundleIdentifiers
        }
        guard !ids.isEmpty else { return [] }
        return try await load("lookup", [
            .init(name: "bundleId", value: ids.sorted().joined(separator: ",")),
            .init(name: "entity", value: "software"),
        ], storefront: storefront)
        .filter { ids.contains($0.bundleID) }
    }

    private func load(_ endpoint: String, _ parameters: [URLQueryItem], storefront: Storefront,
                      includeMac: Bool = false) async throws -> [StoreApp] {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "itunes.apple.com"
        parts.path = "/" + endpoint
        parts.queryItems = parameters + [.init(name: "country", value: storefront.code)]
        // The Apple endpoint treats a literal plus as a form-encoded space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let data = try await fetch(parts.url!)
        guard let payload = try? JSONDecoder().decode(Response.self, from: data),
              payload.resultCount == payload.results.count else { throw CatalogError.invalidResponse }
        return payload.results.compactMap { $0.app(in: storefront, includeMac: includeMac) }
    }

    private struct Response: Decodable {
        let resultCount: Int
        let results: [Record]
    }

    private struct Record: Decodable {
        let identity: Identity
        let extra: Extra?

        init(from decoder: Decoder) throws {
            identity = try Identity(from: decoder)
            // Display metadata never decides whether a listing is usable.
            extra = try? Extra(from: decoder)
        }

        struct Identity: Decodable {
            let kind: String?
            let trackId: Int64?
            let bundleId: String?
            let trackName: String?
            let artistName: String?
            let version: String?
        }

        struct Extra: Decodable {
            let artworkUrl512: String?
            let artworkUrl100: String?
            let formattedPrice: String?
            let price: Double?
            let primaryGenreName: String?
            let fileSizeBytes: String?
            let minimumOsVersion: String?
            let currentVersionReleaseDate: String?
            let releaseNotes: String?
            let description: String?
            let features: [String]?
            let trackViewUrl: String?

            var details: StoreDetails {
                var value = StoreDetails()
                value.artworkURL = [artworkUrl512, artworkUrl100].compactMap { $0.flatMap(URL.init(string:)) }
                    .first(where: isTrustedArtworkURL)
                value.price = Self.text(formattedPrice, limit: 32)
                value.priceValue = price.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                value.genre = Self.text(primaryGenreName, limit: 64)
                value.listedBytes = fileSizeBytes.flatMap(Int64.init).flatMap { $0 > 0 ? $0 : nil }
                value.minimumOS = Self.text(minimumOsVersion, limit: 16)
                value.updated = currentVersionReleaseDate.flatMap { try? Date($0, strategy: .iso8601) }
                value.releaseNotes = Self.text(releaseNotes, limit: 4000)
                value.summary = Self.text(description, limit: 4000)
                return value
            }

            private static func text(_ value: String?, limit: Int) -> String? {
                guard let value else { return nil }
                let allowed = value.unicodeScalars.filter { $0 == "\n" || !CharacterSet.controlCharacters.contains($0) }
                let result = String(String.UnicodeScalarView(allowed)).trimmingCharacters(in: .whitespacesAndNewlines)
                return result.isEmpty ? nil : String(result.prefix(limit))
            }
        }

        func app(in storefront: Storefront, includeMac: Bool) -> StoreApp? {
            let kind = identity.kind
            guard kind == "software" || kind == "iPadSoftware" || (includeMac && kind == "mac-software"),
                  let id = identity.trackId, id > 0, let bundleID = identity.bundleId, isBundleIdentifier(bundleID),
                  let name = identity.trackName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let version = identity.version.map {
                $0.first == "v" || $0.first == "V" ? String($0.dropFirst()) : $0
            }
            var details = extra?.details ?? StoreDetails()
            if let link = extra?.trackViewUrl,
               let candidate = try? CatalogQuery(link, storefront: storefront),
               candidate.match == .appID(id), candidate.storefront == storefront,
               var parts = URLComponents(string: link) {
                parts.query = nil
                parts.fragment = nil
                details.listingURL = parts.url
            }
            details.platforms = switch kind {
            case "mac-software": "Mac"
            case "iPadSoftware": extra?.features?.contains("iosUniversal") == true ? "iPhone and iPad" : "iPad"
            default: extra?.features?.contains("iosUniversal") == true ? "iPhone and iPad" : nil
            }
            return StoreApp(id: id, bundleID: bundleID, name: name, developer: identity.artistName,
                            version: version, storefront: storefront, details: details)
        }
    }
}

private final class AppleCatalogSession: NSObject, URLSessionTaskDelegate, Sendable {
    func data(for url: URL, accept: String) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.setValue(accept, forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw CatalogError.unavailable
            }
            let limit = 2 * 1024 * 1024
            guard response.expectedContentLength <= Int64(limit) else { throw CatalogError.invalidResponse }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw CatalogError.invalidResponse }
                data.append(byte)
            }
            return data
        } catch {
            try Task.checkCancellation()
            throw CatalogError.transportFailure(error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Product links without a slug redirect to Apple's canonical slug. Allow only that one move.
        guard let initial = task.originalRequest?.url, response.url == initial,
              initial.host == "apps.apple.com", let next = request.url,
              let parts = URLComponents(url: next, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "apps.apple.com", parts.port == nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            completionHandler(nil)
            return
        }
        let from = initial.path.split(separator: "/")
        let to = next.path.split(separator: "/")
        guard from.count == 3, to.count == 4, to[0] == from[0], to[1] == "app", to[3] == from[2],
              to[2].utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || $0 == 45 }) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
