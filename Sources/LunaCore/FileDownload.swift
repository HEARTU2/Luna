import Foundation

/// Downloads one file with progress. URLSession's async downloads never call `didWriteData` on their
/// delegate, so progress comes from the task's own byte counts.
enum FileDownload {
    enum Failure: Error { case tooLarge }

    /// The returned file belongs to the caller. Cancelling the surrounding task throws `CancellationError`.
    static func run(_ request: URLRequest, session: URLSession, limit: Int64 = .max,
                    progress: @escaping @Sendable (ByteProgress) -> Void) async throws -> (URL, URLResponse) {
        let observer = Observer(limit: limit, report: progress)
        defer { observer.stop() }
        do {
            return try await session.download(for: request, delegate: observer)
        } catch {
            if observer.exceededLimit { throw Failure.tooLarge }
            // URLSession reports a cancelled task as `URLError.cancelled`.
            try Task.checkCancellation()
            throw error
        }
    }

    private final class Observer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let limit: Int64
        private let report: @Sendable (ByteProgress) -> Void
        private let lock = NSLock()
        private var observation: NSKeyValueObservation?
        private var exceeded = false

        init(limit: Int64, report: @escaping @Sendable (ByteProgress) -> Void) {
            self.limit = limit
            self.report = report
        }

        var exceededLimit: Bool { lock.withLock { exceeded } }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let observation = task.observe(\.countOfBytesReceived) { [weak self] task, _ in
                guard let self else { return }
                let received = task.countOfBytesReceived
                guard received > 0 else { return }
                if received > limit {
                    lock.withLock { exceeded = true }
                    task.cancel()
                    return
                }
                report(ByteProgress(written: received, expectedToWrite: task.countOfBytesExpectedToReceive))
            }
            lock.withLock { self.observation = observation }
        }

        func stop() {
            let current = lock.withLock { () -> NSKeyValueObservation? in
                defer { observation = nil }
                return observation
            }
            current?.invalidate()
        }
    }
}
