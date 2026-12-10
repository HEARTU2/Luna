import Testing
@testable import LunaCore

@Test func byteProgressFractionIsBoundedAndUnknownWithoutATotal() {
    #expect(ByteProgress(received: 50, expected: 200).fraction == 0.25)
    #expect(ByteProgress(received: 300, expected: 200).fraction == 1)
    #expect(ByteProgress(received: 50).fraction == nil)
    #expect(ByteProgress(received: 50, expected: 0).fraction == nil)
    #expect(ByteProgress(received: -5, expected: 10).received == 0)
}

@Test func urlSessionUnknownLengthHasNoTotal() {
    #expect(ByteProgress(written: 10, expectedToWrite: -1).expected == nil)
    #expect(ByteProgress(written: 10, expectedToWrite: 40).fraction == 0.25)
}
