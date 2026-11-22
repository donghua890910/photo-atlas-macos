import CSQLite
import Foundation

/// Reads location labels already cached by Photos in the default library.
public actor PhotosLocationCache {
    private let connection: Connection

    public init(databaseURL: URL? = nil) throws {
        let url = databaseURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures/Photos Library.photoslibrary/database/Photos.sqlite")
        connection = try Connection(url: url)
    }

    public func candidates(for id: String, latitude: Double, longitude: Double) throws -> LocationCandidates? {
        guard let uuid = PersonKeywords.assetUUID(for: id), (-90...90).contains(latitude),
              (-180...180).contains(longitude),
              let data = try connection.archive(for: uuid, latitude: latitude, longitude: longitude),
              let keywords = Self.keywords(from: data), !keywords.isEmpty else { return nil }
        return LocationCandidates(status: .localAddress, keywords: keywords)
    }

    private static func keywords(from data: Data) -> [String]? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = true
        unarchiver.decodingFailurePolicy = .setErrorAndReturn
        for className in ["PLRevGeoLocationInfo", "PLRevGeoMapItem", "PLRevGeoMapItemAdditionalPlaceInfo", "CNPostalAddress"] {
            unarchiver.setClass(CachedLocationRecord.self, forClassName: className)
        }
        let root = unarchiver.decodeObject(of: CachedLocationRecord.self, forKey: NSKeyedArchiveRootObjectKey)
        unarchiver.finishDecoding()
        guard unarchiver.error == nil, let root else { return nil }
        let safeNames = root.names.filter { name in
            name.count <= 100 && name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        }
        return Array(PersonKeywords.plan(existing: [], names: safeNames).additions.prefix(30))
    }

    private final class Connection {
        private let db: OpaquePointer
        private let statement: OpaquePointer

        init(url: URL) throws {
            var connection: OpaquePointer?
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
            guard sqlite3_open_v2(url.path, &connection, flags, nil) == SQLITE_OK, let connection else {
                if let connection { sqlite3_close(connection) }
                throw StoreError.database("无法读取 Photos 地点缓存")
            }
            sqlite3_busy_timeout(connection, 100)
            let sql = """
                SELECT a.ZLATITUDE, a.ZLONGITUDE, x.ZREVERSELOCATIONDATA
                FROM ZASSET a JOIN ZADDITIONALASSETATTRIBUTES x ON x.Z_PK=a.ZADDITIONALATTRIBUTES
                WHERE a.ZUUID=? AND x.ZREVERSELOCATIONDATAISVALID=1
                  AND typeof(a.ZLATITUDE) IN ('integer','real') AND typeof(a.ZLONGITUDE) IN ('integer','real')
                  AND typeof(x.ZREVERSELOCATIONDATA)='blob' AND length(x.ZREVERSELOCATIONDATA) BETWEEN 1 AND 32768
                LIMIT 2
                """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                sqlite3_close(connection)
                throw StoreError.database("Photos 地点缓存格式不可用")
            }
            db = connection
            self.statement = statement
        }

        deinit {
            sqlite3_finalize(statement)
            sqlite3_close(db)
        }

        func archive(for uuid: UUID, latitude: Double, longitude: Double) throws -> Data? {
            defer {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
            }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(statement, 1, uuid.uuidString, -1, transient) == SQLITE_OK else {
                throw StoreError.database("无法查询 Photos 地点缓存")
            }
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return nil }
            guard step == SQLITE_ROW else { throw StoreError.database("无法查询 Photos 地点缓存") }
            guard abs(sqlite3_column_double(statement, 0) - latitude) <= 0.000001,
                  abs(sqlite3_column_double(statement, 1) - longitude) <= 0.000001,
                  let bytes = sqlite3_column_blob(statement, 2) else { return nil }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 2)))
            guard sqlite3_step(statement) == SQLITE_DONE else { return nil }
            return data
        }
    }
}

@objc(PhotoAtlasCachedLocationRecord)
private final class CachedLocationRecord: NSObject, NSSecureCoding {
    static let supportsSecureCoding = true
    let names: [String]

    required init?(coder: NSCoder) {
        if coder.containsValue(forKey: "postalAddress") || coder.containsValue(forKey: "mapItem") {
            let postal = Self.record(in: coder, key: "postalAddress")
            let map = Self.record(in: coder, key: "mapItem")
            names = (postal?.names ?? []) + (map?.names ?? [])
        } else if coder.containsValue(forKey: "sortedPlaceInfos") {
            let records = coder.decodeObject(of: [NSArray.self, CachedLocationRecord.self], forKey: "sortedPlaceInfos")
                as? [CachedLocationRecord]
            names = records?.flatMap(\.names) ?? []
        } else if coder.containsValue(forKey: "placeType") {
            // Photos types for administrative areas, cities, neighborhoods and regions.
            let types = [1, 2, 3, 4, 6, 11]
            let type = coder.decodeObject(of: NSNumber.self, forKey: "placeType")?.intValue
            names = type.map(types.contains) == true ? Self.strings(in: coder, keys: ["name"]) : []
        } else {
            names = Self.strings(in: coder, keys: ["_country", "_state", "_subAdministrativeArea", "_city", "_subLocality"])
        }
    }

    func encode(with coder: NSCoder) {}

    private static func record(in coder: NSCoder, key: String) -> CachedLocationRecord? {
        guard coder.containsValue(forKey: key) else { return nil }
        return coder.decodeObject(of: CachedLocationRecord.self, forKey: key)
    }

    private static func strings(in coder: NSCoder, keys: [String]) -> [String] {
        keys.compactMap { key in
            guard coder.containsValue(forKey: key) else { return nil }
            return coder.decodeObject(of: NSString.self, forKey: key) as String?
        }
    }
}
