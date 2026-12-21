import Foundation

/// The export session is transferred to one actor. Its cancellation callback
/// can arrive on any executor but never accesses the session directly.
protocol VideoExportSessionProtocol: AnyObject {
    func start(completion: @escaping @Sendable () -> Void)
    func cancel()
    func checkResult() throws
}

actor VideoExportOperation {
    private let session: any VideoExportSessionProtocol
    private var started = false
    private var cancelled = false

    private init(session: sending any VideoExportSessionProtocol) {
        self.session = session
    }

    static func perform(session: sending any VideoExportSessionProtocol) async throws {
        let operation = VideoExportOperation(session: session)
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await operation.run()
        } onCancel: {
            Task { await operation.cancel() }
        }
        try Task.checkCancellation()
    }

    private func run() async throws {
        guard !cancelled, !Task.isCancelled else { throw CancellationError() }
        started = true
        await withCheckedContinuation { continuation in
            session.start { continuation.resume() }
        }
        started = false
        try Task.checkCancellation()
        guard !cancelled else { throw CancellationError() }
        try session.checkResult()
    }

    private func cancel() {
        cancelled = true
        if started { session.cancel() }
    }
}
