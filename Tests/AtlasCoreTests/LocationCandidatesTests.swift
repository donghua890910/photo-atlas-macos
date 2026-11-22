import XCTest
@testable import AtlasCore

final class LocationCandidatesTests: XCTestCase {
    func testAutomaticWriteRejectsAnAddressAfterGPSIsRemoved() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try Store(url: directory.appendingPathComponent("atlas.sqlite"))
        let id = "A1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        try store.cache(assetID: id, description: "照片", keywords: ["风景"], sensitive: false)
        try store.enqueueAIAssets([id], priority: 1, automaticallyWrite: true)
        try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .localAddress, keywords: ["旧地址"]))
        try store.setScanEnabled(true)

        try store.approveWrite(assetID: id, description: "", keywords: [], automatic: true,
                               currentLocation: LocationCandidates(status: .noCoordinates, keywords: []))

        XCTAssertEqual(try store.result(assetID: id)?.keywords, ["风景"])
        XCTAssertEqual(try store.locationCandidates(assetID: id)?.status, .noCoordinates)
    }

    func testAutomaticBackfillRecoversPreparedAndUncertainWritesDifferently() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try Store(url: directory.appendingPathComponent("atlas.sqlite"))
        let prepared = "A1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        let started = "F1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        try store.setScanEnabled(true)
        for id in [prepared, started] {
            try store.cache(assetID: id, description: "照片", keywords: ["风景"], sensitive: false)
            try store.saveSnapshot(assetID: id, description: "原说明", keywords: [])
            try store.beginWrite(assetID: id)
            try store.confirmWrite(assetID: id, description: "原说明", keywords: ["风景"])
            try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .localAddress, keywords: ["厦门市"]))
        }
        try store.enqueueCachedLocationWrites()
        let untouched = try XCTUnwrap(store.prepareAutomaticLocationWrite(assetID: prepared, description: "原说明", keywords: ["风景"]))
        let interrupted = try XCTUnwrap(store.prepareAutomaticLocationWrite(assetID: started, description: "原说明", keywords: ["风景"]))
        try store.beginPeopleWrite(operationID: interrupted.id)

        try store.recoverAutomaticLocationWrites()

        XCTAssertNil(try store.peopleOperation(id: untouched.id))
        XCTAssertEqual(try store.nextAutomaticLocationWrite(), prepared)
        XCTAssertEqual(try store.uncertainAutomaticLocationOperationIDs(), [interrupted.id])
        XCTAssertEqual(try store.peopleOperation(id: interrupted.id)?.state, "needs_verification")
    }

    func testAutomaticWriteIncludesResolvedGPSAndBackfillUsesSeparateUndoJournal() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try Store(url: directory.appendingPathComponent("atlas.sqlite"))
        let pending = "A1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        let alreadyWritten = "F1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        try store.setScanEnabled(true)
        for id in [pending, alreadyWritten] {
            try store.cache(assetID: id, description: "新生成的说明", keywords: ["照片"], sensitive: false)
        }
        try store.saveSnapshot(assetID: alreadyWritten, description: "原说明", keywords: ["原词"])
        try store.beginWrite(assetID: alreadyWritten)
        try store.confirmWrite(assetID: alreadyWritten, description: "原说明", keywords: ["原词", "照片"])
        for id in [pending, alreadyWritten] {
            try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .localAddress, keywords: ["福建省", "厦门市", "思明区"]))
        }

        try store.enqueueAIAssets([pending], priority: 1, automaticallyWrite: true)
        try store.approveWrite(assetID: pending, description: "", keywords: [], automatic: true)
        XCTAssertEqual(try store.result(assetID: pending)?.keywords, ["照片", "福建省", "厦门市", "思明区"])

        try store.enqueueCachedLocationWrites()
        XCTAssertEqual(try store.nextAutomaticLocationWrite(), alreadyWritten)
        let operation = try XCTUnwrap(store.prepareAutomaticLocationWrite(assetID: alreadyWritten,
            description: "原说明", keywords: ["原词", "照片", "福建省"]))
        XCTAssertEqual(operation.addedKeywords, ["厦门市", "思明区"])
        try store.beginPeopleWrite(operationID: operation.id)
        try store.markPeopleWriteReturned(operationID: operation.id)
        try store.confirmPeopleWrite(operationID: operation.id, description: "原说明",
            keywords: ["原词", "照片", "福建省", "厦门市", "思明区"])
        try store.enqueueCachedLocationWrites()
        XCTAssertNil(try store.nextAutomaticLocationWrite())
        XCTAssertEqual(try store.writeReceipt(assetID: alreadyWritten)?.addedKeywords, ["照片"])
        XCTAssertTrue(try XCTUnwrap(store.latestLocationOperation(assetID: alreadyWritten)).undoEligible)
    }

    func testLocationStatesStaySeparateFromAIAndWriteState() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try Store(url: url)
        let id = "A1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .coordinatesNoLocalAddress, keywords: []))
        XCTAssertEqual(try store.locationCandidates(assetID: id)?.status, .coordinatesNoLocalAddress)
        XCTAssertNil(try store.result(assetID: id))
        try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .localAddress, keywords: ["中国", "福建省", "中国"]))
        XCTAssertEqual(try store.locationCandidates(assetID: id)?.keywords, ["中国", "福建省"])
        XCTAssertThrowsError(try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .noCoordinates, keywords: ["猜测地点"])))
    }

    func testLocationWriteJournalSeparatesSourcesAndProtectsOriginalKeywords() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try Store(url: url)
        let id = "A1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        try store.cache(assetID: id, description: "照片", keywords: ["家庭"], sensitive: false)
        try store.recordPersonCandidates(assetID: id, names: ["小明"])
        try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .localAddress, keywords: ["中国", "福建省"]))
        let operation = try XCTUnwrap(store.prepareLocationWrite(assetID: id, description: "原说明", keywords: ["中国", "家庭"]))
        XCTAssertEqual(operation.addedKeywords, ["福建省"])
        XCTAssertNil(try store.latestPeopleOperation(assetID: id))
        XCTAssertEqual(try store.latestLocationOperation(assetID: id)?.id, operation.id)
        XCTAssertThrowsError(try store.preparePeopleWrite(assetID: id, description: "原说明", keywords: ["中国", "家庭"]))
        XCTAssertThrowsError(try store.saveSnapshot(assetID: id, description: "原说明", keywords: ["中国", "家庭"]))
        try store.beginPeopleWrite(operationID: operation.id)
        try store.markPeopleWriteReturned(operationID: operation.id)
        try store.confirmPeopleWrite(operationID: operation.id, description: "原说明", keywords: ["中国", "家庭", "福建省"])
        try store.beginPeopleUndo(operationID: operation.id)
        XCTAssertThrowsError(try store.confirmPeopleUndo(operationID: operation.id, description: "原说明", keywords: ["家庭"]))
        try store.confirmPeopleUndo(operationID: operation.id, description: "原说明", keywords: ["中国", "家庭"])
        XCTAssertEqual(try store.latestLocationOperation(assetID: id)?.state, "undone")
    }

    func testLocationWriteRequiresTrustedAddressAndRespectsManualProhibition() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try Store(url: url)
        let id = "A1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .localAddress, keywords: ["中国"]))
        XCTAssertThrowsError(try store.prepareLocationWrite(assetID: id, description: "", keywords: []))
        try store.cache(assetID: id, description: "照片", keywords: ["文件"], sensitive: true)
        try store.markPendingSensitive(assetID: id)
        XCTAssertThrowsError(try store.prepareLocationWrite(assetID: id, description: "", keywords: []))
    }

    func testInterruptedLocationWriteNeedsVerificationAndCannotAutoUndo() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let id = "A1B2C3D4-1111-4222-8333-123456789ABC/L0/001"
        let operationID: String
        do {
            let store = try Store(url: url)
            try store.cache(assetID: id, description: "照片", keywords: ["家庭"], sensitive: false)
            try store.recordLocationCandidates(assetID: id, value: LocationCandidates(status: .localAddress, keywords: ["中国"]))
            operationID = try XCTUnwrap(store.prepareLocationWrite(assetID: id, description: "原说明", keywords: ["原词"])).id
            try store.beginPeopleWrite(operationID: operationID)
        }
        let store = try Store(url: url)
        try store.markPeopleNeedsVerification(operationID: operationID)
        try store.confirmPeopleWrite(operationID: operationID, description: "原说明", keywords: ["原词", "中国"])
        XCTAssertFalse(try XCTUnwrap(store.latestLocationOperation(assetID: id)).undoEligible)
        XCTAssertThrowsError(try store.beginPeopleUndo(operationID: operationID))
    }
}
