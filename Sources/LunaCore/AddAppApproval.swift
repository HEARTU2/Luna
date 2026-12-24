import Foundation

/// ipatool accepts updated App Store terms while it adds a free app, and has no way to leave that out.
/// So Luna asks before the first time it adds one, and remembers only a yes.
public struct AddAppApproval {
    public static let termsPage = URL(string: "https://www.apple.com/legal/internet-services/itunes/")!
    private static let key = "approvedAddingFreeApps"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var given: Bool { defaults.bool(forKey: Self.key) }

    public func remember() { defaults.set(true, forKey: Self.key) }
}
