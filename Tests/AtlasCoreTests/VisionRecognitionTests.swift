import AppKit
import CSQLite
import XCTest
@testable import AtlasCore

final class VisionRecognitionTests: XCTestCase {
    func testDetectedPersonAddsCountAndPositionInsteadOfAnArtCaption() {
        let result = VisionRecognition.makeResult(
            labels: [("art", 0.55), ("decoration", 0.55), ("flag", 0.55), ("people", 0.55), ("helmet", 0.31)],
            lines: [],
            subjects: [.init(kind: .person, centerX: 0.22)]
        )

        XCTAssertEqual(result.category, "人物")
        XCTAssertTrue(result.description.contains("画面左侧可见 1 名人物。"))
        XCTAssertTrue(result.description.contains("旗帜"))
        XCTAssertTrue(result.description.contains("头盔"))
        XCTAssertFalse(result.keywords.contains("艺术"))
    }

    func testSpecificObjectsAppearInDescriptionBeforeBroadCategories() {
        let result = VisionRecognition.makeResult(
            labels: [("tableware", 1), ("utensil", 1), ("cup", 0.96), ("spoon", 0.94), ("plate", 0.92), ("structure", 0.82)],
            lines: []
        )

        XCTAssertEqual(result.category, "杯子")
        XCTAssertTrue(result.description.contains("杯子、勺子、盘子"))
        XCTAssertFalse(result.description.contains("构筑物"))
        XCTAssertFalse(result.keywords.contains("构筑物"))
    }

    func testDocumentTextIsSearchableAndFlaggedWithoutAnExternalModel() async throws {
        let image = NSImage(size: NSSize(width: 1200, height: 800), flipped: false) { canvas in
            NSColor.white.setFill()
            NSBezierPath.fill(canvas)
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 60), .foregroundColor: NSColor.black]
            ("护照测试文件" as NSString).draw(at: NSPoint(x: 60, y: 630), withAttributes: attributes)
            ("Photo Atlas Invoice 2026" as NSString).draw(at: NSPoint(x: 60, y: 520), withAttributes: attributes)
            ("繁體中文購物證明" as NSString).draw(at: NSPoint(x: 60, y: 410), withAttributes: attributes)
            return true
        }
        let jpeg = try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
            .representation(using: .jpeg, properties: [:]))

        let result = try await VisionRecognition.analyze(image: jpeg)

        XCTAssertTrue(result.description.contains("护照"))
        XCTAssertTrue(result.keywords.contains("Photo Atlas Invoice 2026"))
        XCTAssertTrue(result.description.contains("購物證明"))
        XCTAssertTrue(result.sensitive)
    }

    func testWeakLabelsDoNotBecomeAutomaticPhotoMetadata() throws {
        let result = VisionRecognition.makeResult(labels: [("dog", 0.04)], lines: [])
        XCTAssertFalse(result.keywords.contains("狗"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try Store(url: url)
        try store.enqueueAIAssets(["uncertain"], priority: 1, automaticallyWrite: true)
        let task = try XCTUnwrap(store.claimNext(now: 100, leaseSeconds: 600, kind: .ai))
        try store.cacheAndFinishAI(id: task.id, token: task.token, now: 101, description: result.description,
                                   keywords: result.keywords, sensitive: result.sensitive, category: result.category)
        try store.setScanEnabled(true)
        XCTAssertNil(try store.nextAutomaticWrite())
        XCTAssertEqual(try store.scanProgress().unclassified, 1)
        XCTAssertEqual(try store.enqueueAIAssets(["uncertain"], priority: 1, automaticallyWrite: true), 0)

        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(database, "SELECT count(*) FROM automatic_writes", -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(statement, 0), 0)
    }
}
