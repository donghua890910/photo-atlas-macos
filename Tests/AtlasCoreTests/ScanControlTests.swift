import XCTest
@testable import AtlasCore

final class ScanControlTests: XCTestCase {
    func testRetryOnlyReplacesEmptyResultsWhenRecognitionRecovers() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try Store(url: url)
        let weak = VisionRecognition.makeResult(labels: [], lines: [])
        let recovered = VisionRecognition.makeResult(labels: [("airplane", 0.95)], lines: [])
        try store.enqueueAIAssets(["recovers", "still-empty", "blocked", "already-recognized"], priority: 1)
        for _ in 0..<4 {
            let task = try XCTUnwrap(store.claimNext(now: 100, leaseSeconds: 600, kind: .ai))
            let result = task.assetID == "already-recognized" ? recovered : weak
            try store.cacheAndFinishAI(id: task.id, token: task.token, now: 101, description: result.description,
                                       keywords: result.keywords, sensitive: result.sensitive, category: result.category)
        }
        try store.markPendingSensitive(assetID: "blocked")

        XCTAssertTrue(try store.scanProgress().canRetryUnclassified)
        XCTAssertEqual(try store.retryUnrecognizedPhotos(), 2)
        XCTAssertEqual(try store.scanProgress().pending, 2)
        XCTAssertFalse(try store.scanProgress().canRetryUnclassified)
        let engine = try ProcessingEngine(url: url, preview: { _ in
            XCTFail("Expected the sharper preview for an empty result")
            return Data()
        }, retryPreview: { Data($0.utf8) }, analyze: { image in
            String(decoding: image, as: UTF8.self) == "recovers" ? recovered : weak
        }, clock: { 102 })
        let first = await engine.runOne()
        let second = await engine.runOne()
        let third = await engine.runOne()
        XCTAssertEqual([first, second, third], [.completed, .completed, .idle])
        XCTAssertEqual(try store.result(assetID: "recovers")?.keywords, recovered.keywords)
        XCTAssertTrue(try store.hasQueuedWrite(assetID: "recovers"))
        XCTAssertTrue(try XCTUnwrap(store.result(assetID: "still-empty")).hasNoRecognitionContent)
        XCTAssertFalse(try store.hasQueuedWrite(assetID: "still-empty"))
        XCTAssertTrue(try store.scanProgress().canRetryUnclassified)
        XCTAssertEqual(try store.result(assetID: "blocked")?.writeState, .blocked)
        XCTAssertEqual(try store.result(assetID: "already-recognized")?.keywords, recovered.keywords)

        try store.setScanEnabled(true)
        let writing = try WriteEngine(url: url, read: { id in
            PhotoMetadata(id: id, description: "", keywords: ["原有关键词"])
        }, writeAndReadBack: { id, before, description, keywords in
            PhotoMetadata(id: id, description: description, keywords: before.keywords + keywords)
        })
        let prepared = await writing.runOne()
        let verified = await writing.runOne()
        XCTAssertEqual([prepared, verified], [.completed, .completed])
        XCTAssertEqual(try store.result(assetID: "recovers")?.writeState, .verified)
    }

    func testRetryRequeuesMissingAndDeferredPhotosWithoutDisturbingActiveOrCompletedWork() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try Store(url: url)
        try store.enqueueAIAssets(["missing", "deferred", "completed", "running"], priority: 1)
        let missing = try XCTUnwrap(store.claimNext(now: 100, leaseSeconds: 600, kind: .ai))
        try store.markNoLocalPreview(id: missing.id, token: missing.token, now: 101)
        let deferred = try XCTUnwrap(store.claimNext(now: 101, leaseSeconds: 600, kind: .ai))
        try store.failTask(id: deferred.id, token: deferred.token, now: 102)
        let completed = try XCTUnwrap(store.claimNext(now: 102, leaseSeconds: 600, kind: .ai))
        try store.cacheAndFinishAI(id: completed.id, token: completed.token, now: 103,
                                   description: "已有说明", keywords: ["照片"], sensitive: false)
        let running = try XCTUnwrap(store.claimNext(now: 103, leaseSeconds: 600, kind: .ai))

        XCTAssertEqual(try store.retryUnrecognizedPhotos(), 2)
        XCTAssertEqual(try store.taskState(id: running.id), "running")
        XCTAssertEqual(try store.taskState(id: completed.id), "done")
        let retried = try (0..<2).map { _ in try XCTUnwrap(store.claimNext(now: 104, leaseSeconds: 600, kind: .ai)).assetID }
        XCTAssertEqual(Set(retried), ["missing", "deferred"])
    }

    func testPausePersistsAndCountsAreSeparate() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        do {
            let store = try Store(url: url)
            XCTAssertFalse(try store.scanEnabled())
            try store.enqueueAIAssets(["one", "two"], priority: 1)
            try store.setScanEnabled(true)
            let task = try XCTUnwrap(store.claimNext(now: 100, leaseSeconds: 600, kind: .ai))
            try store.markNoLocalPreview(id: task.id, token: task.token, now: 101)
            try store.setScanEnabled(false)
        }
        let store = try Store(url: url)
        let progress = try store.scanProgress()
        XCTAssertFalse(progress.enabled)
        XCTAssertEqual(progress.pending, 1)
        XCTAssertEqual(progress.skipped, 1)
        XCTAssertEqual(progress.done, 0)
        try store.setScanEnabled(true)
        XCTAssertNotNil(try store.claimNext(now: 102, leaseSeconds: 600, kind: .ai))
    }
}
