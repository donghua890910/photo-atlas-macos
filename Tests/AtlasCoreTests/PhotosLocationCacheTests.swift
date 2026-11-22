import CSQLite
import Foundation
import XCTest
@testable import AtlasCore

@objc(PhotoAtlasLocationArchiveFixture)
private final class LocationArchiveFixture: NSObject, NSSecureCoding {
    static let supportsSecureCoding = true
    let fields: [String: String]
    let postalAddress: LocationArchiveFixture?
    let mapItem: LocationArchiveFixture?
    let places: [LocationArchiveFixture]?
    let placeType: Int?

    init(fields: [String: String] = [:], postalAddress: LocationArchiveFixture? = nil,
         mapItem: LocationArchiveFixture? = nil, places: [LocationArchiveFixture]? = nil, placeType: Int? = nil) {
        self.fields = fields
        self.postalAddress = postalAddress
        self.mapItem = mapItem
        self.places = places
        self.placeType = placeType
    }

    required init?(coder: NSCoder) { return nil }

    func encode(with coder: NSCoder) {
        for (key, value) in fields { coder.encode(value, forKey: key) }
        if let postalAddress { coder.encode(postalAddress, forKey: "postalAddress") }
        if let mapItem { coder.encode(mapItem, forKey: "mapItem") }
        if let places { coder.encode(places, forKey: "sortedPlaceInfos") }
        if let placeType { coder.encode(NSNumber(value: placeType), forKey: "placeType") }
    }
}

final class PhotosLocationCacheTests: XCTestCase {
    func testLocalLabelsRequireMatchingAssetAndCoordinates() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let uuid = "7D6FE702-D835-4B98-A98D-A7A2D5E8DA81"
        let alternateUUID = "EA4D0261-5594-4CF6-AA09-629DAF072C8E"
        let address = LocationArchiveFixture(fields: [
            "_country": "中国", "_state": "上海", "_city": "上海", "_subLocality": "浦东新区",
            "_street": "测试街道"
        ])
        let mapItem = LocationArchiveFixture(places: [
            .init(fields: ["name": "陆家嘴"], placeType: 6),
            .init(fields: ["name": "测试道路"], placeType: 17)
        ])
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.setClassName("PLRevGeoLocationInfo", for: LocationArchiveFixture.self)
        archiver.encode(LocationArchiveFixture(postalAddress: address, mapItem: mapItem), forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()
        try createDatabase(url, uuid: uuid, invalidUUID: alternateUUID, archive: archiver.encodedData)

        let cache = try PhotosLocationCache(databaseURL: url)
        let matches = try await cache.candidates(for: uuid + "/L0/001", latitude: 31.23, longitude: 121.47)
        XCTAssertEqual(matches?.status, .localAddress)
        XCTAssertEqual(matches?.keywords, ["中国", "上海", "浦东新区", "陆家嘴"])
        let changedCoordinates = try await cache.candidates(for: uuid + "/L0/001", latitude: 31.24, longitude: 121.47)
        XCTAssertNil(changedCoordinates)
        let invalidCache = try await cache.candidates(for: alternateUUID + "/L0/001", latitude: 31.23, longitude: 121.47)
        XCTAssertNil(invalidCache)
    }

    private func createDatabase(_ url: URL, uuid: String, invalidUUID: String, archive: Data) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { throw StoreError.invalidInput }
        defer { sqlite3_close(db) }
        let hex = archive.map { String(format: "%02x", $0) }.joined()
        let sql = """
            CREATE TABLE ZASSET (Z_PK INTEGER PRIMARY KEY, ZUUID TEXT, ZLATITUDE REAL,
              ZLONGITUDE REAL, ZADDITIONALATTRIBUTES INTEGER);
            CREATE TABLE ZADDITIONALASSETATTRIBUTES (Z_PK INTEGER PRIMARY KEY,
              ZREVERSELOCATIONDATAISVALID INTEGER, ZREVERSELOCATIONDATA BLOB);
            INSERT INTO ZASSET VALUES (1, '\(uuid)', 31.23, 121.47, 1),
              (2, '\(invalidUUID)', 31.23, 121.47, 2);
            INSERT INTO ZADDITIONALASSETATTRIBUTES VALUES (1, 1, x'\(hex)'), (2, 0, x'\(hex)');
            """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError.invalidInput }
    }
}
