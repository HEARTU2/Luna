import Foundation

/// How much of a download has arrived, and how much is expected when the server or the store says.
public struct ByteProgress: Equatable, Sendable {
    public var received: Int64
    public var expected: Int64?

    public init(received: Int64, expected: Int64? = nil) {
        self.received = max(0, received)
        self.expected = expected.flatMap { $0 > 0 ? $0 : nil }
    }

    /// URLSession reports an unknown length as -1.
    init(written: Int64, expectedToWrite: Int64) {
        self.init(received: written, expected: expectedToWrite > 0 ? expectedToWrite : nil)
    }

    /// Between 0 and 1, or nil when the total isn't known. A listed size can be a little smaller than
    /// the download, so the fraction never passes 1.
    public var fraction: Double? {
        guard let expected else { return nil }
        return min(1, Double(received) / Double(expected))
    }
}
