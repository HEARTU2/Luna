import Foundation
import Network
import Testing
@testable import LunaCore

/// A loopback server that sends a body slowly, so progress and cancellation can be observed offline.
private final class SlowServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "luna.slow-server")
    static let chunk = 128 * 1024
    static let chunks = 12

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        let queue = queue
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { _, _, _, _ in
                let head = "HTTP/1.1 200 OK\r\nContent-Length: \(Self.chunk * Self.chunks)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in
                    Self.send(Self.chunks, over: connection, queue: queue)
                })
            }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        return try #require(URL(string: "http://127.0.0.1:\(port)/file"))
    }

    private static func send(_ remaining: Int, over connection: NWConnection, queue: DispatchQueue) {
        guard remaining > 0 else { return connection.cancel() }
        connection.send(content: Data(count: chunk), completion: .contentProcessed { error in
            guard error == nil else { return connection.cancel() }
            queue.asyncAfter(deadline: .now() + .milliseconds(40)) { send(remaining - 1, over: connection, queue: queue) }
        })
    }

    func stop() { listener.cancel() }
}

private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [ByteProgress] = []
    func add(_ value: ByteProgress) { lock.withLock { values.append(value) } }
    var all: [ByteProgress] { lock.withLock { values } }
}

@Test func aDownloadReportsProgressWhileItRuns() async throws {
    let server = try SlowServer()
    defer { server.stop() }
    let url = try await server.start()
    let reports = Reports()
    let (file, _) = try await FileDownload.run(URLRequest(url: url), session: .shared) { reports.add($0) }
    defer { try? FileManager.default.removeItem(at: file) }
    let total = Int64(SlowServer.chunk * SlowServer.chunks)
    #expect(try Data(contentsOf: file).count == Int(total))
    #expect(reports.all.contains { $0.received > 0 && $0.received < total && $0.expected == total })
}

@Test func aCancelledDownloadIsACancellationNotAFailure() async throws {
    let server = try SlowServer()
    defer { server.stop() }
    let url = try await server.start()
    let download = Task { try await FileDownload.run(URLRequest(url: url), session: .shared) { _ in } }
    // Not from a task: other tests can hold every thread tasks run on until the download is done.
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) { download.cancel() }
    await #expect(throws: CancellationError.self) { try await download.value }
}

@Test func aDownloadLargerThanItsLimitIsStopped() async throws {
    let server = try SlowServer()
    defer { server.stop() }
    let url = try await server.start()
    let reports = Reports()
    await #expect(throws: FileDownload.Failure.tooLarge) {
        try await FileDownload.run(URLRequest(url: url), session: .shared, limit: 200_000) { reports.add($0) }
    }
    #expect((reports.all.map(\.received).max() ?? 0) < Int64(SlowServer.chunk * SlowServer.chunks))
}
