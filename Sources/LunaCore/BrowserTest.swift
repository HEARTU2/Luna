import Foundation

/// A snapshot of effective handlers, obtained without opening a URL.
public struct BrowserHandlers: Equatable, Sendable {
    public let http: URL
    public let https: URL

    public init(http: URL, https: URL) {
        self.http = http.standardizedFileURL.resolvingSymlinksInPath()
        self.https = https.standardizedFileURL.resolvingSymlinksInPath()
    }
}

/// Models observation only. The user changes handlers in System Settings; Luna never writes them.
public struct BrowserTest: Sendable {
    public enum Phase: Equatable, Sendable { case waiting, ready, timedOut, finishing, restored, changed, unavailable }
    public let original: BrowserHandlers
    public let safari: URL
    public private(set) var phase: Phase = .waiting
    public private(set) var last: BrowserHandlers?
    public private(set) var changedDuringTest = false

    public init(original: BrowserHandlers, safari: URL) {
        self.original = original
        self.safari = safari.standardizedFileURL.resolvingSymlinksInPath()
    }

    public mutating func observe(_ current: BrowserHandlers?, timedOut: Bool = false) {
        guard let current else { last = nil; phase = .unavailable; return }
        last = current
        switch phase {
        case .waiting, .timedOut:
            if current.http == safari && current.https == safari { phase = .ready }
            else if timedOut { phase = .timedOut }
        case .ready:
            if current.http != safari || current.https != safari {
                changedDuringTest = true
                phase = .changed
            }
        case .finishing:
            if current == original { phase = .restored }
        case .changed, .unavailable:
            break
        case .restored: break
        }
    }

    public mutating func finish() {
        if last == original { phase = .restored }
        else if changedDuringTest { phase = .changed }
        else { phase = .finishing }
    }
}
