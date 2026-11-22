import XCTest
@testable import AtlasCore

final class ScanControlTests: XCTestCase {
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
