import Foundation
import Testing
@testable import LunaCore

private let browserA = URL(fileURLWithPath: "/Applications/Browser A.app")
private let browserB = URL(fileURLWithPath: "/Applications/Browser B.app")
private let safari = URL(fileURLWithPath: "/Applications/Safari.app")
private let originals = BrowserHandlers(http: browserA, https: browserB)
private let safariBoth = BrowserHandlers(http: safari, https: safari)

@Test func browserTestWaitsForBothHandlersAndVerifiesRestoration() {
    var test = BrowserTest(original: originals, safari: safari)
    test.observe(BrowserHandlers(http: safari, https: browserB))
    #expect(test.phase == .waiting)
    test.observe(safariBoth, timedOut: true)
    #expect(test.phase == .ready)
    test.finish()
    #expect(test.phase == .finishing)
    test.observe(BrowserHandlers(http: browserA, https: safari))
    #expect(test.phase == .finishing)
    test.observe(originals)
    #expect(test.phase == .restored)
}

@Test func browserTestHandlesTimeoutCancellationAndChangedChoice() {
    var test = BrowserTest(original: originals, safari: safari)
    test.observe(originals, timedOut: true)
    #expect(test.phase == .timedOut)
    test.observe(safariBoth)
    #expect(test.phase == .ready)
    test.observe(BrowserHandlers(http: browserB, https: safari))
    #expect(test.phase == .changed)
    test.finish()
    #expect(test.phase == .changed)
    test.observe(originals)
    #expect(test.phase == .changed)
    test.finish()
    #expect(test.phase == .restored)
    var cancelled = BrowserTest(original: originals, safari: safari)
    cancelled.observe(originals)
    cancelled.finish()
    #expect(cancelled.phase == .restored)
}

@Test func browserTestDoesNotClaimRestorationWhenHandlersUnavailable() {
    var test = BrowserTest(original: originals, safari: safari)
    test.observe(safariBoth)
    test.observe(nil)
    #expect(test.phase == .unavailable)
    test.finish()
    #expect(test.phase == .finishing)
    test.observe(nil)
    #expect(test.phase == .unavailable)
}
