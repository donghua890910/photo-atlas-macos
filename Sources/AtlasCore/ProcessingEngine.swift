import Foundation

public enum PreviewFailure: Error { case noLocalPreview, assetUnavailable, assetNotFound }
public enum WorkerStep: Equatable, Sendable { case idle, completed, skipped, deferred, busy, unavailable }

public actor ProcessingEngine {
    private let store: Store
    private let preview: @Sendable (String) async throws -> Data
    private let retryPreview: @Sendable (String) async throws -> Data
    private let analyze: @Sendable (Data) async throws -> AIResult
    private let clock: @Sendable () -> Int64
    private var running = false

    public init(url: URL,
                preview: @escaping @Sendable (String) async throws -> Data,
                retryPreview: (@Sendable (String) async throws -> Data)? = nil,
                analyze: @escaping @Sendable (Data) async throws -> AIResult,
                clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) }) throws {
        store = try Store(url: url)
        self.preview = preview
        self.retryPreview = retryPreview ?? preview
        self.analyze = analyze
        self.clock = clock
    }

    public func hasOutstanding() throws -> Bool { try store.outstanding(kind: .ai) > 0 }

    public func runOne() async -> WorkerStep {
        guard !running else { return .busy }
        running = true
        defer { running = false }
        let task: ClaimedTask
        do {
            guard let claimed = try store.claimNext(now: clock(), leaseSeconds: 600, kind: .ai) else { return .idle }
            task = claimed
        } catch { return .unavailable }
        do {
            try Task.checkCancellation()
            let cached = try store.result(assetID: task.assetID)
            let retrying = try cached?.hasNoRecognitionContent == true && store.canRetryEmptyRecognition(assetID: task.assetID)
            if cached != nil, !retrying {
                try store.finishTask(id: task.id, token: task.token, now: clock())
                return .completed
            }
            let fetchPreview = retrying ? retryPreview : preview
            let image = try await fetchPreview(task.assetID)
            try Task.checkCancellation()
            let result = try await analyze(image)
            try Task.checkCancellation()
            try store.cacheAndFinishAI(id: task.id, token: task.token, now: clock(), description: result.description,
                                       keywords: result.keywords, sensitive: result.sensitive, category: result.category,
                                       replacingEmpty: retrying)
            return .completed
        } catch PreviewFailure.noLocalPreview, PreviewFailure.assetNotFound {
            do { try store.markNoLocalPreview(id: task.id, token: task.token, now: clock()); return .skipped }
            catch { return .deferred }
        } catch {
            try? store.failTask(id: task.id, token: task.token, now: clock())
            return .deferred
        }
    }
}
