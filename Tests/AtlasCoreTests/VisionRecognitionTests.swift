import AppKit
import CSQLite
import XCTest
@testable import AtlasCore

final class VisionRecognitionTests: XCTestCase {
    func testOverlappingPersonDetectionsDoNotInflateTheCount() {
        let regions = VisionRecognition.distinctPersonBounds([
            (CGRect(x: 0.06, y: 0.17, width: 0.28, height: 0.79), 0.67),
            (CGRect(x: 0.54, y: 0, width: 0.29, height: 0.81), 0.73),
            (CGRect(x: 0.06, y: 0, width: 0.27, height: 0.82), 0.75)
        ])

        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(regions.first?.minY, 0)
    }

    func testLocalSubjectDetailsRequireSpecificWellSupportedLabels() {
        let result = VisionRecognition.makeResult(
            labels: [("people", 0.92), ("flag", 0.70), ("helmet", 0.36)],
            lines: [],
            subjects: [.init(kind: .person, centerX: 0.20), .init(kind: .person, centerX: 0.78)],
            subjectLabels: [("helmet", 0.63), ("jacket", 0.85), ("clothing", 0.99), ("dog", 0.98), ("glove", 0.30)]
        )

        XCTAssertTrue(result.description.contains("左侧和右侧共可见 2 名人物"))
        XCTAssertTrue(result.description.contains("人物所在区域可见外套、头盔"))
        XCTAssertTrue(result.description.contains("旗帜"))
        XCTAssertFalse(result.keywords.contains("狗"))
        XCTAssertFalse(result.keywords.contains("手套"))
    }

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

    func testCommonObjectsUseSpecificChineseDescriptionsAndKeywords() {
        let dining = VisionRecognition.makeResult(
            labels: [("tableware", 1), ("table", 0.90), ("bowl", 0.80), ("cup", 0.70), ("bottle", 0.16)],
            lines: []
        )
        XCTAssertEqual(dining.category, "桌子")
        XCTAssertEqual(dining.description, "画面中可见桌子、碗、杯子。")
        XCTAssertEqual(dining.keywords, ["桌子", "碗", "杯子", "餐具"])

        let cottage = VisionRecognition.makeResult(
            labels: [("landscape", 0.92), ("fence", 0.90), ("house", 0.82), ("window", 0.70), ("door", 0.65)],
            lines: []
        )
        XCTAssertEqual(cottage.description, "画面中可见围栏、房屋、窗户、门。")
        XCTAssertEqual(cottage.keywords, ["围栏", "房屋", "窗户", "门", "风景"])
    }

    func testDistinctObjectsKeepTheirWritebackKeywordsAndDescription() {
        let result = VisionRecognition.makeResult(
            labels: [("cat", 0.99), ("adult_cat", 0.98), ("kitten", 0.97), ("glasses", 0.96),
                     ("eyeglasses", 0.95), ("house_single", 0.94), ("house", 0.93),
                     ("car", 0.92), ("automobile", 0.91), ("fence", 0.90), ("window", 0.89),
                     ("door", 0.88), ("tree", 0.87), ("grass", 0.86), ("sky", 0.85),
                     ("bottle", 0.16)],
            lines: ["Sample sign"],
            subjects: [.init(kind: .cat, centerX: 0.45)]
        )

        XCTAssertEqual(result.keywords, ["猫", "眼镜", "房屋", "汽车", "围栏", "窗户", "门", "树", "草地", "天空", "Sample sign"])
        XCTAssertEqual(result.description,
                       "画面中央可见 1 只猫。还可见眼镜、房屋、汽车、围栏、窗户、门、树、草地、天空。\n照片文字：\nSample sign")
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
