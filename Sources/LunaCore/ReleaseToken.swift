import Foundation
import Security

/// A GitHub personal access token used only to read release listings. It never describes itself,
/// so it can't reach a log or an error message by accident.
public struct ReleaseToken: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
                            CustomReflectable {
    public enum Kind: Sendable, Equatable {
        /// Can be limited to one repository and to reading.
        case fineGrained
        /// Reaches every repository the account can, with write access. Accepted with a warning.
        case classic
    }

    public let value: String
    public let kind: Kind

    public init?(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("github_pat_") {
            kind = .fineGrained
        } else if text.hasPrefix("ghp_") {
            kind = .classic
        } else {
            return nil
        }
        // The character set also keeps a pasted value from adding anything to the request header.
        guard (40...255).contains(text.utf8.count), text.utf8.allSatisfy({ byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
        }) else { return nil }
        value = text
    }

    public var description: String { "ReleaseToken(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

public protocol ReleaseTokenStoring: Sendable {
    /// `nil` when no token is saved. Throws when one may exist but can't be read.
    func load() throws -> ReleaseToken?
    func save(_ token: ReleaseToken) throws
    func delete() throws
}

public enum ReleaseTokenStoreError: LocalizedError, Equatable {
    case denied, unreadable, keychain(Int32)

    public var errorDescription: String? {
        switch self {
        case .denied: "Keychain access to the update token was not allowed."
        case .unreadable: "The saved update token is not usable. Remove it and paste a new one."
        case .keychain(let status): "The Keychain reported error \(status) for the update token."
        }
    }
}

/// Keeps the token in the login Keychain. An ad-hoc build has a different signature after every
/// update, so macOS may ask once to allow the new build to read the item.
public struct KeychainReleaseTokenStore: ReleaseTokenStoring {
    private let service: String
    private let account: String

    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func load() throws -> ReleaseToken? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Self.error(status) }
        guard let data = result as? Data, let token = ReleaseToken(String(decoding: data, as: UTF8.self)) else {
            throw ReleaseTokenStoreError.unreadable
        }
        return token
    }

    /// Replaces the item, so the new one belongs to the build that saved it.
    public func save(_ token: ReleaseToken) throws {
        try delete()
        var attributes = item
        attributes[kSecValueData as String] = Data(token.value.utf8)
        attributes[kSecAttrLabel as String] = "Luna update token"
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw Self.error(status) }
    }

    public func delete() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    private static func error(_ status: OSStatus) -> ReleaseTokenStoreError {
        [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed].contains(status)
            ? .denied : .keychain(status)
    }
}
