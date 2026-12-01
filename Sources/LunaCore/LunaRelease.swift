import Foundation

public struct SemanticVersion: Comparable, Sendable, CustomStringConvertible {
    private let core: [UInt64]
    private let prerelease: [Substring]

    public var description: String {
        let numbers = core.map(String.init).joined(separator: ".")
        return prerelease.isEmpty ? numbers : numbers + "-" + prerelease.joined(separator: ".")
    }

    public init?(_ tag: String) {
        guard !tag.isEmpty, tag.utf8.count <= 128 else { return nil }
        let text = tag.first == "v" ? tag.dropFirst() : tag[...]
        guard !text.isEmpty else { return nil }
        let build = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        let version = build[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = version[0].split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 3, numbers.allSatisfy({ Self.numeric($0) && Self.noLeadingZero($0) }) else { return nil }
        let core = numbers.compactMap { UInt64($0) }
        guard core.count == 3 else { return nil }
        if build.count == 2, Self.identifiers(build[1], isPrerelease: false) == nil { return nil }
        if version.count == 2 {
            guard let prerelease = Self.identifiers(version[1], isPrerelease: true) else { return nil }
            self.prerelease = prerelease
        } else {
            prerelease = []
        }
        self.core = core
    }

    public var isPrerelease: Bool { !prerelease.isEmpty }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.core != rhs.core { return lhs.core.lexicographicallyPrecedes(rhs.core) }
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty { return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            let leftNumeric = numeric(left), rightNumeric = numeric(right)
            if leftNumeric != rightNumeric { return leftNumeric }
            if leftNumeric, left.count != right.count { return left.count < right.count }
            return left < right
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }

    private static func numeric(_ text: Substring) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func noLeadingZero(_ text: Substring) -> Bool { text.count == 1 || text.first != "0" }

    private static func identifiers(_ text: Substring, isPrerelease: Bool) -> [Substring]? {
        let values = text.split(separator: ".", omittingEmptySubsequences: false)
        guard values.allSatisfy({ value in
            !value.isEmpty && value.utf8.allSatisfy { byte in
                (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 45
            } && (!isPrerelease || !numeric(value) || noLeadingZero(value))
        }) else { return nil }
        return values
    }
}

public struct LunaRelease: Equatable, Sendable {
    public let tag: String
    public let notes: String
    public let url: URL
    public let isPrerelease: Bool
    public let publishedAt: Date?

    /// Whether the person asked not to be told about exactly this version.
    public func isSkipped(by skipped: String?) -> Bool {
        guard let skipped, let theirs = SemanticVersion(skipped), let mine = SemanticVersion(tag) else { return false }
        return theirs == mine
    }
}

/// Why a saved token didn't work.
public enum ReleaseTokenProblem: Equatable, Sendable {
    /// GitHub didn't accept it: it is wrong, expired or revoked.
    case rejected
    /// GitHub accepted it, or refused the request, without showing the repository.
    case noAccess
}

public struct ReleaseOutcome: Equatable, Sendable {
    /// The newest release above the running version, if any.
    public let release: LunaRelease?
    /// Set when the token failed and the anonymous request answered instead.
    public let tokenProblem: ReleaseTokenProblem?
}

/// Performs one request. Tests and the interface fixture supply their own.
public typealias ReleaseTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

public enum ReleaseCheckError: LocalizedError, Equatable {
    case rateLimited(Date?), unavailable, offline
    case tokenRejected, tokenNoAccess, notVisible

    public var errorDescription: String? {
        switch self {
        case .rateLimited(let retry):
            if let retry { "GitHub’s rate limit was reached. Try again after \(retry.formatted(date: .omitted, time: .shortened))." }
            else { "GitHub’s rate limit was reached. Try again later." }
        case .unavailable: "The Luna release listings could not be read from GitHub."
        case .offline: "This Mac appears to be offline. Check the internet connection and try again."
        case .tokenRejected: "GitHub rejected the saved token. It may have expired. Replace it in Settings › Software Update."
        case .tokenNoAccess: "The saved token can’t read Luna’s releases. Give it read access to that repository’s contents, or replace it in Settings › Software Update."
        case .notVisible: "Luna can’t see its releases. For the private repository, add a read-only token in Settings › Software Update."
        }
    }

    static func fromHTTP(status: Int, reset: String?, retryAfter: String?, remaining: String?, now: Date = .now) -> Self {
        guard status == 429 || (status == 403 && (remaining == "0" || retryAfter != nil)) else { return .unavailable }
        let epoch = reset.flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        let retry = retryAfter.flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? now.addingTimeInterval($0) : nil }
        return .rateLimited(retry ?? epoch)
    }
}

public struct ReleaseRepository: Equatable, Sendable {
    public let slug: String

    public init?(_ slug: String) {
        let parts = slug.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count <= 39, parts[1].count <= 100,
              parts.allSatisfy({ part in
                  !part.isEmpty && part.first != "." && part.utf8.allSatisfy {
                      (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
                  }
              }) else { return nil }
        self.slug = slug
    }

    public var owner: String { String(slug.prefix { $0 != "/" }) }

    /// GitHub's token form with everything filled in except the repository, which its address can't
    /// choose.
    public var tokenCreationURL: URL {
        var link = URLComponents()
        link.scheme = "https"
        link.host = "github.com"
        link.path = "/settings/personal-access-tokens/new"
        link.queryItems = [
            URLQueryItem(name: "name", value: "Luna update check"),
            URLQueryItem(name: "description", value: "Lets Luna read the releases of \(slug). Select only that repository."),
            URLQueryItem(name: "target_name", value: owner),
            URLQueryItem(name: "expires_in", value: "366"),
            URLQueryItem(name: "contents", value: "read"),
        ]
        return link.url!
    }

    /// Asks with the token first. When there is none, or GitHub refuses the request made with it,
    /// asks anonymously, which answers for a public repository.
    public func check(current: SemanticVersion, includingPrereleases: Bool, token: ReleaseToken? = nil,
                      transport: ReleaseTransport = ReleaseRepository.network) async throws -> ReleaseOutcome {
        func attempt(_ token: ReleaseToken?) async throws -> LunaRelease? {
            try select(await fetch(token, transport), current: current, includingPrereleases: includingPrereleases)
        }
        do {
            guard let token else {
                return ReleaseOutcome(release: try await attempt(nil), tokenProblem: nil)
            }
            do {
                return ReleaseOutcome(release: try await attempt(token), tokenProblem: nil)
            } catch let refused as Refusal {
                do {
                    return ReleaseOutcome(release: try await attempt(nil), tokenProblem: refused.tokenProblem)
                } catch {
                    try Task.checkCancellation()
                    switch refused.tokenProblem {
                    case .rejected: throw ReleaseCheckError.tokenRejected
                    case .noAccess: throw ReleaseCheckError.tokenNoAccess
                    case nil: throw refused.error
                    }
                }
            }
        } catch let refused as Refusal {
            throw refused.status == 404 ? ReleaseCheckError.notVisible : refused.error
        } catch is DecodingError {
            throw ReleaseCheckError.unavailable
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            throw ReleaseCheckError.offline
        }
    }

    /// An HTTP answer other than success.
    private struct Refusal: Error {
        let status: Int
        let error: ReleaseCheckError

        var tokenProblem: ReleaseTokenProblem? {
            if case .rateLimited = error { return nil }
            return switch status {
            case 401: .rejected
            case 403, 404: .noAccess
            default: nil
            }
        }
    }

    private func fetch(_ token: ReleaseToken?, _ transport: ReleaseTransport) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(slug)/releases?per_page=100")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization") }
        let (data, http) = try await transport(request)
        guard http.statusCode == 200 else {
            throw Refusal(status: http.statusCode,
                          error: .fromHTTP(status: http.statusCode,
                                           reset: http.value(forHTTPHeaderField: "X-RateLimit-Reset"),
                                           retryAfter: http.value(forHTTPHeaderField: "Retry-After"),
                                           remaining: http.value(forHTTPHeaderField: "X-RateLimit-Remaining")))
        }
        return data
    }

    /// An ephemeral session with no stored credentials, no redirects and a bounded response.
    public static let network: ReleaseTransport = { request in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: NoReleaseRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ReleaseCheckError.unavailable }
        guard http.statusCode == 200 else { return (Data(), http) }
        let limit = 4 * 1024 * 1024
        guard response.expectedContentLength <= Int64(limit) else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return (data, http)
    }

    // The response cannot select the hostname or repository opened by the user.
    func select(_ data: Data, current: SemanticVersion, includingPrereleases: Bool) throws -> LunaRelease? {
        let rows = try JSONDecoder().decode([Entry].self, from: data)
        let candidates = rows.compactMap { row -> (SemanticVersion, LunaRelease)? in
            guard !row.draft, let version = SemanticVersion(row.tag_name), version > current else { return nil }
            let prerelease = row.prerelease || version.isPrerelease
            guard includingPrereleases || !prerelease else { return nil }
            var link = URLComponents()
            link.scheme = "https"
            link.host = "github.com"
            link.path = "/\(slug)/releases/tag/\(row.tag_name)"
            guard let url = link.url else { return nil }
            return (version, LunaRelease(tag: row.tag_name, notes: String((row.body ?? "").prefix(16_000)),
                                         url: url, isPrerelease: prerelease,
                                         publishedAt: row.published_at.flatMap { try? Date($0, strategy: .iso8601) }))
        }
        return candidates.max(by: { $0.0 < $1.0 })?.1
    }

    private struct Entry: Decodable {
        let tag_name: String
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let published_at: String?
    }
}

private final class NoReleaseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
