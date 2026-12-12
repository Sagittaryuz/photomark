import Foundation

/// Business media is never written to the regular thumbnail store. Only a
/// currently authorized listing may construct keys and consume these bytes.
@MainActor
final class GalleryPreviewQueue {
    static let shared = GalleryPreviewQueue()
    struct Key: Hashable {
        let owner, organization, capture, file, digest: String
        let bytes: Int
        let thumbnail: Bool
        var originalFields: [String] {
            ["owner", owner, organization, capture, file, digest, String(bytes)]
        }
    }
    enum Priority: Int { case original, visible, near, idle }
    struct Throttled: Error {}
    typealias Loader = @MainActor () async throws -> Data
    private struct Job {
        let id = UUID()
        let load: Loader
        var priority: Priority
        var waiters: [UUID: CheckedContinuation<Data, Error>]
        var task: Task<Void, Never>?
    }

    private var jobs: [Key: Job] = [:]
    private var pending: [Key] = []
    private var active = 0
    private var entries: [Key: Data] = [:]
    private var recent: [Key] = []
    private var cost = 0
    private var wake: Task<Void, Never>?
    private var pausedUntil = ContinuousClock.now
    private var starts: [ContinuousClock.Instant] = []
    private let maxBytes: Int
    private let burst: Int
    private let interval: Duration

    // The service shares a 120/minute budget with listing, upload and
    // membership. Count even cancelled starts. Taps bypass thumbnail pacing.
    init(maxBytes: Int = 40 * 1024 * 1024, burst: Int = 12, interval: Duration = .seconds(10)) {
        self.maxBytes = maxBytes
        self.burst = max(1, burst)
        self.interval = interval
    }

    func cached(_ key: Key) -> Data? {
        guard let data = entries[key] else { return nil }
        recent.removeAll { $0 == key }
        recent.append(key)
        return data
    }

    func fetch(_ key: Key, priority: Priority, load: @escaping Loader) async throws -> Data {
        try Task.checkCancellation()
        if let data = cached(key) { return data }
        let waiter = UUID()
        let data: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if var job = jobs[key] {
                    job.waiters[waiter] = continuation
                    if priority.rawValue < job.priority.rawValue { job.priority = priority }
                    jobs[key] = job
                } else {
                    jobs[key] = Job(load: load, priority: priority, waiters: [waiter: continuation])
                    pending.append(key)
                }
                drain()
            }
        } onCancel: {
            Task { @MainActor in self.cancel(key, waiter) }
        }
        try Task.checkCancellation()
        return data
    }

    private func cancel(_ key: Key, _ waiter: UUID) {
        guard var job = jobs[key], let continuation = job.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(throwing: CancellationError())
        if job.waiters.isEmpty {
            jobs[key] = nil
            pending.removeAll { $0 == key }
            job.task?.cancel()
        } else { jobs[key] = job }
        drain()
    }

    private func drain() {
        wake?.cancel()
        wake = nil
        while active < 3, let key = pending.min(by: {
            (jobs[$0]?.priority.rawValue ?? 4) < (jobs[$1]?.priority.rawValue ?? 4)
        }), let job = jobs[key] {
            let now = ContinuousClock.now
            starts.removeAll { $0 + interval <= now }
            if key.thumbnail {
                let resume = max(pausedUntil, starts.count >= burst ? starts[0] + interval : now)
                if resume > now {
                    wake = Task { [weak self] in
                        do { try await Task.sleep(until: resume, clock: .continuous) } catch { return }
                        self?.drain()
                    }
                    return
                }
                starts.append(now)
            }
            pending.removeAll { $0 == key }
            active += 1
            jobs[key]?.task = Task { [load = job.load, id = job.id] in
                let result: Result<Data, Error>
                do {
                    try Task.checkCancellation()
                    let bytes = try await load()
                    try Task.checkCancellation()
                    result = .success(bytes)
                } catch { result = .failure(error) }
                finish(key, id: id, result: result)
            }
        }
    }

    private func finish(_ key: Key, id: UUID, result: Result<Data, Error>) {
        active -= 1
        defer { drain() }
        if case .failure(let error) = result, error is Throttled {
            pausedUntil = ContinuousClock.now + .seconds(60)
        }
        guard jobs[key]?.id == id, let job = jobs.removeValue(forKey: key) else { return }
        if key.thumbnail, case .success(let data) = result, !data.isEmpty, data.count <= maxBytes {
            while cost + data.count > maxBytes || recent.count >= 400 {
                let evicted = recent.removeFirst()
                cost -= entries.removeValue(forKey: evicted)?.count ?? 0
            }
            entries[key] = data
            recent.append(key)
            cost += data.count
        }
        for waiter in job.waiters.values { waiter.resume(with: result) }
    }
}
