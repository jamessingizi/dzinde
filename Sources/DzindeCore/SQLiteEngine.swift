import Foundation
import SQLite3

public enum SQLiteValue: Sendable, Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public var intValue: Int64? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int64(v)
        case .text(let s): return Int64(s)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        case .text(let s): return Double(s)
        default: return nil
        }
    }

    public var stringValue: String? {
        switch self {
        case .text(let s): return s
        case .blob(let d): return String(data: d, encoding: .utf8)
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        case .null: return nil
        }
    }

    public var dataValue: Data? {
        switch self {
        case .blob(let d): return d
        case .text(let s): return s.data(using: .utf8)
        default: return nil
        }
    }
}

public struct SQLiteRow: Sendable {
    public let columns: [String]
    public let values: [String: SQLiteValue]

    public func int(_ key: String, default def: Int = 0) -> Int {
        Int(values[key]?.intValue ?? Int64(def))
    }

    public func int64(_ key: String, default def: Int64 = 0) -> Int64 {
        values[key]?.intValue ?? def
    }

    public func double(_ key: String, default def: Double = 0) -> Double {
        values[key]?.doubleValue ?? def
    }

    public func string(_ key: String, default def: String = "") -> String {
        values[key]?.stringValue ?? def
    }

    public func data(_ key: String) -> Data? {
        values[key]?.dataValue
    }

    public func bool(_ key: String) -> Bool {
        int(key) != 0
    }
}

public enum DzindeError: Error, LocalizedError, Sendable {
    case sqlite(code: Int32, message: String)
    case fileNotFound(String)
    case fileAlreadyExists(String)
    case invalidDatabase(String)
    case recordNotFound(String)
    case invalidOperation(String)
    case importFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sqlite(let code, let msg): return "Database error (\(code)): \(msg)"
        case .fileNotFound(let p): return "File not found: \(p)"
        case .fileAlreadyExists(let p): return "A file already exists at \(p)"
        case .invalidDatabase(let msg): return msg
        case .recordNotFound(let msg): return msg
        case .invalidOperation(let msg): return msg
        case .importFailed(let msg): return "Import failed: \(msg)"
        }
    }
}

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private func rmnocaseCompare(
    _ context: UnsafeMutableRawPointer?,
    _ lhsLen: Int32,
    _ lhsPtr: UnsafeRawPointer?,
    _ rhsLen: Int32,
    _ rhsPtr: UnsafeRawPointer?
) -> Int32 {
    let lhs: String
    if let lhsPtr, lhsLen > 0 {
        let buf = UnsafeBufferPointer(start: lhsPtr.assumingMemoryBound(to: UInt8.self), count: Int(lhsLen))
        lhs = String(decoding: buf, as: UTF8.self)
    } else {
        lhs = ""
    }
    let rhs: String
    if let rhsPtr, rhsLen > 0 {
        let buf = UnsafeBufferPointer(start: rhsPtr.assumingMemoryBound(to: UInt8.self), count: Int(rhsLen))
        rhs = String(decoding: buf, as: UTF8.self)
    } else {
        rhs = ""
    }
    return Int32(lhs.compare(rhs, options: [.caseInsensitive], range: nil, locale: rmnocaseLocale).rawValue)
}

/// RootsMagic's RMNOCASE is Unicode collation ignoring case: it matched every index of a RootsMagic 11 file
/// (1,047 entries; code-point order got 7 wrong, e.g. "(online, reprint)" sorts before "(online)").
/// The root locale keeps the order the same on every Mac, whatever its region; an index must not depend on that.
private let rmnocaseLocale = Locale(identifier: "")

public final class SQLiteConnection: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var txDepth = 0
    private var columnCache: [String: Set<String>] = [:]
    public let path: String

    public init(path: String) throws {
        self.path = path
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let opened = db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open database"
            if let db { sqlite3_close(db) }
            throw DzindeError.sqlite(code: rc, message: msg)
        }
        self.handle = opened
        let crc = sqlite3_create_collation_v2(
            opened,
            "RMNOCASE",
            SQLITE_UTF8,
            nil,
            rmnocaseCompare,
            nil
        )
        if crc != SQLITE_OK {
            let msg = String(cString: sqlite3_errmsg(opened))
            sqlite3_close(opened)
            self.handle = nil
            throw DzindeError.sqlite(code: crc, message: msg)
        }
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA busy_timeout=5000;")
    }

    deinit {
        close()
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let h = handle {
            sqlite3_close_v2(h)
            handle = nil
        }
    }

    private func requireHandle() throws -> OpaquePointer {
        guard let h = handle else {
            throw DzindeError.invalidOperation("Database connection is closed")
        }
        return h
    }

    public func execute(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let h = try requireHandle()
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(h, sql, nil, nil, &errPtr)
        if rc != SQLITE_OK {
            let msg = errPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(h))
            if let errPtr { sqlite3_free(errPtr) }
            throw DzindeError.sqlite(code: rc, message: msg)
        }
    }

    @discardableResult
    public func run(_ sql: String, _ params: [SQLiteValue] = []) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let h = try requireHandle()
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(h, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw DzindeError.sqlite(code: rc, message: String(cString: sqlite3_errmsg(h)) + " | SQL: " + sql)
        }
        defer { sqlite3_finalize(stmt) }
        try bind(stmt, params)
        let stepRC = sqlite3_step(stmt)
        if stepRC != SQLITE_DONE && stepRC != SQLITE_ROW {
            throw DzindeError.sqlite(code: stepRC, message: String(cString: sqlite3_errmsg(h)))
        }
        return sqlite3_last_insert_rowid(h)
    }

    public func query(_ sql: String, _ params: [SQLiteValue] = []) throws -> [SQLiteRow] {
        lock.lock()
        defer { lock.unlock() }
        let h = try requireHandle()
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(h, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw DzindeError.sqlite(code: rc, message: String(cString: sqlite3_errmsg(h)) + " | SQL: " + sql)
        }
        defer { sqlite3_finalize(stmt) }
        try bind(stmt, params)

        let colCount = sqlite3_column_count(stmt)
        var colNames: [String] = []
        colNames.reserveCapacity(Int(colCount))
        for i in 0..<colCount {
            colNames.append(String(cString: sqlite3_column_name(stmt, i)))
        }

        var results: [SQLiteRow] = []
        while true {
            let stepRC = sqlite3_step(stmt)
            if stepRC == SQLITE_ROW {
                var dict: [String: SQLiteValue] = [:]
                dict.reserveCapacity(Int(colCount))
                for i in 0..<colCount {
                    let type = sqlite3_column_type(stmt, i)
                    let val: SQLiteValue
                    switch type {
                    case SQLITE_NULL:
                        val = .null
                    case SQLITE_INTEGER:
                        val = .int(sqlite3_column_int64(stmt, i))
                    case SQLITE_FLOAT:
                        val = .double(sqlite3_column_double(stmt, i))
                    case SQLITE_TEXT:
                        if let cstr = sqlite3_column_text(stmt, i) {
                            let len = sqlite3_column_bytes(stmt, i)
                            let buf = UnsafeBufferPointer(start: cstr, count: Int(len))
                            val = .text(String(decoding: buf, as: UTF8.self))
                        } else {
                            val = .text("")
                        }
                    case SQLITE_BLOB:
                        let len = sqlite3_column_bytes(stmt, i)
                        if let ptr = sqlite3_column_blob(stmt, i), len > 0 {
                            val = .blob(Data(bytes: ptr, count: Int(len)))
                        } else {
                            val = .blob(Data())
                        }
                    default:
                        val = .null
                    }
                    dict[colNames[Int(i)]] = val
                }
                results.append(SQLiteRow(columns: colNames, values: dict))
            } else if stepRC == SQLITE_DONE {
                break
            } else {
                throw DzindeError.sqlite(code: stepRC, message: String(cString: sqlite3_errmsg(h)))
            }
        }
        return results
    }

    public func queryOne(_ sql: String, _ params: [SQLiteValue] = []) throws -> SQLiteRow? {
        try query(sql, params).first
    }

    public func scalarInt(_ sql: String, _ params: [SQLiteValue] = []) throws -> Int {
        guard let r = try queryOne(sql, params), let firstKey = r.columns.first else { return 0 }
        return r.int(firstKey)
    }

    public func scalarString(_ sql: String, _ params: [SQLiteValue] = []) throws -> String {
        guard let r = try queryOne(sql, params), let firstKey = r.columns.first else { return "" }
        return r.string(firstKey)
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        let nested = txDepth > 0
        let sp = "dz_sp_\(txDepth)"
        if nested {
            try execute("SAVEPOINT \(sp);")
        } else {
            try execute("BEGIN IMMEDIATE;")
        }
        txDepth += 1
        do {
            let result = try body()
            txDepth -= 1
            if nested {
                try execute("RELEASE SAVEPOINT \(sp);")
            } else {
                try execute("COMMIT;")
            }
            return result
        } catch {
            txDepth -= 1
            if nested {
                try? execute("ROLLBACK TO SAVEPOINT \(sp);")
                try? execute("RELEASE SAVEPOINT \(sp);")
            } else {
                try? execute("ROLLBACK;")
            }
            throw error
        }
    }

    public func tableColumns(_ table: String) throws -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        if let cached = columnCache[table] { return cached }
        let rows = try query("PRAGMA table_info(\(table));")
        let cols = Set(rows.map { $0.string("name") })
        columnCache[table] = cols
        return cols
    }

    public func invalidateColumnCache() {
        lock.lock()
        defer { lock.unlock() }
        columnCache.removeAll()
    }

    @discardableResult
    public func insert(into table: String, values: [String: SQLiteValue]) throws -> Int64 {
        let cols = try tableColumns(table)
        var filtered = values.filter { cols.contains($0.key) }
        if cols.contains("UTCModDate") && filtered["UTCModDate"] == nil {
            filtered["UTCModDate"] = .double(RMSchema.utcNow())
        }
        let keys = filtered.keys.sorted()
        let placeholders = Array(repeating: "?", count: keys.count).joined(separator: ",")
        let sql = "INSERT INTO \(table) (\(keys.joined(separator: ","))) VALUES (\(placeholders));"
        return try run(sql, keys.map { filtered[$0]! })
    }

    public func update(table: String, primaryKey: String, id: Int64, values: [String: SQLiteValue]) throws {
        let cols = try tableColumns(table)
        var filtered = values.filter { cols.contains($0.key) && $0.key != primaryKey }
        if cols.contains("UTCModDate") && filtered["UTCModDate"] == nil {
            filtered["UTCModDate"] = .double(RMSchema.utcNow())
        }
        guard !filtered.isEmpty else { return }
        let keys = filtered.keys.sorted()
        let sets = keys.map { "\($0)=?" }.joined(separator: ",")
        let sql = "UPDATE \(table) SET \(sets) WHERE \(primaryKey)=?;"
        var params = keys.map { filtered[$0]! }
        params.append(.int(id))
        try run(sql, params)
    }

    private func bind(_ stmt: OpaquePointer, _ params: [SQLiteValue]) throws {
        for (idx, val) in params.enumerated() {
            let pos = Int32(idx + 1)
            let rc: Int32
            switch val {
            case .null:
                rc = sqlite3_bind_null(stmt, pos)
            case .int(let v):
                rc = sqlite3_bind_int64(stmt, pos, v)
            case .double(let v):
                rc = sqlite3_bind_double(stmt, pos, v)
            case .text(let s):
                rc = s.withCString { cstr in
                    sqlite3_bind_text(stmt, pos, cstr, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                }
            case .blob(let d):
                rc = d.withUnsafeBytes { raw in
                    sqlite3_bind_blob(stmt, pos, raw.baseAddress, Int32(d.count), SQLITE_TRANSIENT_DESTRUCTOR)
                }
            }
            if rc != SQLITE_OK {
                throw DzindeError.sqlite(code: rc, message: "Bind failed at index \(pos)")
            }
        }
    }
}

public enum OwnerType: Int, Sendable, Codable {
    case person = 0
    case family = 1
    case event = 2
    case source = 3
    case citation = 4
    case place = 5
    case task = 6
    case name = 7
    case media = 11
    case placeDetail = 14
    case repository = 18
    case fan = 19
    case note = 30
}

public enum RMSchema {
    public static let dzConfigRecType = 1001

    /// Delphi TDateTime (days since 1899-12-30), matching RootsMagic UTCModDate.
    public static func utcNow() -> Double {
        Date().timeIntervalSince1970 / 86400.0 + 25569.0
    }

    /// 36-hex GEDCOM _UID: 16 random bytes + 2-byte PAF checksum.
    public static func uniqueID() -> String {
        let uuid = UUID().uuid
        let bytes: [UInt8] = [
            uuid.0, uuid.1, uuid.2, uuid.3, uuid.4, uuid.5, uuid.6, uuid.7,
            uuid.8, uuid.9, uuid.10, uuid.11, uuid.12, uuid.13, uuid.14, uuid.15
        ]
        var a: UInt16 = 0
        var s: UInt16 = 0
        for b in bytes {
            a = (a + UInt16(b)) & 0xFF
            s = (s + a) & 0xFF
        }
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        return hex + String(format: "%02X%02X", a, s)
    }

    /// Exact RootsMagic 11 32-table SQLite schema plus non-intrusive Dzinde sync & Gramps extension tables.
    public static let schemaSQL: String = """
    CREATE TABLE IF NOT EXISTS AddressLinkTable (LinkID INTEGER PRIMARY KEY, OwnerType INTEGER, AddressID INTEGER, OwnerID INTEGER, AddressNum INTEGER, Details TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS AddressTable (AddressID INTEGER PRIMARY KEY, AddressType INTEGER, Name TEXT COLLATE RMNOCASE, Street1 TEXT, Street2 TEXT, City TEXT, State TEXT, Zip TEXT, Country TEXT, Phone1 TEXT, Phone2 TEXT, Fax TEXT, Email TEXT, URL TEXT, Latitude INTEGER, Longitude INTEGER, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS AncestryTable (LinkID INTEGER PRIMARY KEY, LinkType INTEGER, rmID INTEGER, anID TEXT, Modified INTEGER, anVersion TEXT, anDate FLOAT, Status INTEGER, UTCModDate FLOAT, TreeID TEXT);
    CREATE TABLE IF NOT EXISTS ChangeTable (RecID INTEGER PRIMARY KEY, OwnerType INTEGER, OwnerID INTEGER, Date FLOAT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS ChildTable (RecID INTEGER PRIMARY KEY, ChildID INTEGER, FamilyID INTEGER, RelFather INTEGER, RelMother INTEGER, ChildOrder INTEGER, IsPrivate INTEGER, ProofFather INTEGER, ProofMother INTEGER, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS CitationLinkTable (LinkID INTEGER PRIMARY KEY, CitationID INTEGER, OwnerType INTEGER, OwnerID INTEGER, SortOrder INTEGER, Quality TEXT, IsPrivate INTEGER, Flags INTEGER, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS CitationTable (CitationID INTEGER PRIMARY KEY, SourceID INTEGER, Comments TEXT, ActualText TEXT, RefNumber TEXT, Footnote TEXT, ShortFootnote TEXT, Bibliography TEXT, Fields BLOB, UTCModDate FLOAT, CitationName TEXT COLLATE RMNOCASE);
    CREATE TABLE IF NOT EXISTS ConfigTable (RecID INTEGER PRIMARY KEY, RecType INTEGER, Title TEXT, DataRec BLOB, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS DNATable (RecID INTEGER PRIMARY KEY, ID1 INTEGER, ID2 INTEGER, Label1 TEXT, Label2 TEXT, DNAProvider INTEGER, SharedCM FLOAT, SharedPercent FLOAT, LargeSeg FLOAT, SharedSegs INTEGER, Date TEXT, Relate1 INTEGER, Relate2 INTEGER, CommonAnc INTEGER, CommonAncType INTEGER, Verified INTEGER, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS EventTable (EventID INTEGER PRIMARY KEY, EventType INTEGER, OwnerType INTEGER, OwnerID INTEGER, FamilyID INTEGER, PlaceID INTEGER, SiteID INTEGER, Date TEXT, SortDate BIGINT, IsPrimary INTEGER, IsPrivate INTEGER, Proof INTEGER, Status INTEGER, Sentence TEXT, Details TEXT, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS ExclusionTable (RecID INTEGER PRIMARY KEY, ExclusionType INTEGER, ID1 INTEGER, ID2 INTEGER, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS FANTable (FanID INTEGER PRIMARY KEY, ID1 INTEGER, ID2 INTEGER, FanTypeID INTEGER, PlaceID INTEGER, SiteID INTEGER, Date TEXT, SortDate BIGINT, Description TEXT, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS FANTypeTable (FANTypeID INTEGER PRIMARY KEY, Name TEXT COLLATE RMNOCASE, Role1 TEXT, Role2 TEXT, Sentence1 TEXT, Sentence2 TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS FactTypeTable (FactTypeID INTEGER PRIMARY KEY, OwnerType INTEGER, Name TEXT COLLATE RMNOCASE, Abbrev TEXT, GedcomTag TEXT, UseValue INTEGER, UseDate INTEGER, UsePlace INTEGER, Sentence TEXT, Flags INTEGER, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS FamilySearchTable (LinkID INTEGER PRIMARY KEY, LinkType INTEGER, rmID INTEGER, fsID TEXT, Modified INTEGER, fsVersion TEXT, fsDate FLOAT, Status INTEGER, UTCModDate FLOAT, TreeID TEXT);
    CREATE TABLE IF NOT EXISTS FamilyTable (FamilyID INTEGER PRIMARY KEY, FatherID INTEGER, MotherID INTEGER, ChildID INTEGER, HusbOrder INTEGER, WifeOrder INTEGER, IsPrivate INTEGER, Proof INTEGER, SpouseLabel INTEGER, FatherLabel INTEGER, MotherLabel INTEGER, SpouseLabelStr TEXT, FatherLabelStr TEXT, MotherLabelStr TEXT, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS GroupTable (RecID INTEGER PRIMARY KEY, GroupID INTEGER, StartID INTEGER, EndID INTEGER, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS HealthTable (RecID INTEGER PRIMARY KEY, OwnerID INTEGER, Condition INTEGER, SubCondition TEXT, Date FLOAT, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS MediaLinkTable (LinkID INTEGER PRIMARY KEY, MediaID INTEGER, OwnerType INTEGER, OwnerID INTEGER, IsPrimary INTEGER, Include1 INTEGER, Include2 INTEGER, Include3 INTEGER, Include4 INTEGER, SortOrder INTEGER, RectLeft INTEGER, RectTop INTEGER, RectRight INTEGER, RectBottom INTEGER, Comments TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS MultimediaTable (MediaID INTEGER PRIMARY KEY, MediaType INTEGER, MediaPath TEXT, MediaFile TEXT COLLATE RMNOCASE, URL TEXT, Thumbnail BLOB, Caption TEXT COLLATE RMNOCASE, RefNumber TEXT COLLATE RMNOCASE, Date TEXT, SortDate BIGINT, Description TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS NameTable (NameID INTEGER PRIMARY KEY, OwnerID INTEGER, Surname TEXT COLLATE RMNOCASE, Given TEXT COLLATE RMNOCASE, Prefix TEXT COLLATE RMNOCASE, Suffix TEXT COLLATE RMNOCASE, Nickname TEXT COLLATE RMNOCASE, NameType INTEGER, Date TEXT, SortDate BIGINT, IsPrimary INTEGER, IsPrivate INTEGER, Proof INTEGER, Sentence TEXT, Note TEXT, BirthYear INTEGER, DeathYear INTEGER, Display INTEGER, Language TEXT, UTCModDate FLOAT, SurnameMP TEXT, GivenMP TEXT, NicknameMP TEXT);
    CREATE TABLE IF NOT EXISTS PayloadTable (RecID INTEGER PRIMARY KEY, RecType INTEGER, OwnerType INTEGER, OwnerID INTEGER, Title TEXT, DataRec BLOB, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS PersonTable (PersonID INTEGER PRIMARY KEY, UniqueID TEXT, Sex INTEGER, ParentID INTEGER, SpouseID INTEGER, Color INTEGER, Color1 INTEGER, Color2 INTEGER, Color3 INTEGER, Color4 INTEGER, Color5 INTEGER, Color6 INTEGER, Color7 INTEGER, Color8 INTEGER, Color9 INTEGER, Relate1 INTEGER, Relate2 INTEGER, Flags INTEGER, Living INTEGER, IsPrivate INTEGER, Proof INTEGER, Bookmark INTEGER, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS PlaceTable (PlaceID INTEGER PRIMARY KEY, PlaceType INTEGER, Name TEXT COLLATE RMNOCASE, Abbrev TEXT, Normalized TEXT, Latitude INTEGER, Longitude INTEGER, LatLongExact INTEGER, MasterID INTEGER, Note TEXT, Reverse TEXT COLLATE RMNOCASE, fsID INTEGER, anID INTEGER, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS RoleTable (RoleID INTEGER PRIMARY KEY, RoleName TEXT COLLATE RMNOCASE, EventType INTEGER, RoleType INTEGER, Sentence TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS SourceTable (SourceID INTEGER PRIMARY KEY, Name TEXT COLLATE RMNOCASE, RefNumber TEXT, ActualText TEXT, Comments TEXT, IsPrivate INTEGER, TemplateID INTEGER, Fields BLOB, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS SourceTemplateTable (TemplateID INTEGER PRIMARY KEY, Name TEXT COLLATE RMNOCASE, Description TEXT, Favorite INTEGER, Category TEXT, Footnote TEXT, ShortFootnote TEXT, Bibliography TEXT, FieldDefs BLOB, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS TagTable (TagID INTEGER PRIMARY KEY, TagType INTEGER, TagValue INTEGER, TagName TEXT COLLATE RMNOCASE, Description TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS TaskLinkTable (LinkID INTEGER PRIMARY KEY, TaskID INTEGER, OwnerType INTEGER, OwnerID INTEGER, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS TaskTable (TaskID INTEGER PRIMARY KEY, TaskType INTEGER, RefNumber TEXT, Name TEXT COLLATE RMNOCASE, Status INTEGER, Priority INTEGER, Date1 TEXT, Date2 TEXT, Date3 TEXT, SortDate1 BIGINT, SortDate2 BIGINT, SortDate3 BIGINT, Filename TEXT, Details TEXT, Results TEXT, UTCModDate FLOAT, Exclude INTEGER);
    CREATE TABLE IF NOT EXISTS URLTable (LinkID INTEGER PRIMARY KEY, OwnerType INTEGER, OwnerID INTEGER, LinkType INTEGER, Name TEXT, URL TEXT, Note TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS WitnessTable (WitnessID INTEGER PRIMARY KEY, EventID INTEGER, PersonID INTEGER, WitnessOrder INTEGER, Role INTEGER, Sentence TEXT, Note TEXT, Given TEXT COLLATE RMNOCASE, Surname TEXT COLLATE RMNOCASE, Prefix TEXT COLLATE RMNOCASE, Suffix TEXT COLLATE RMNOCASE, UTCModDate FLOAT);

    -- Non-intrusive Dzinde extensions (Gramps-inspired hierarchy, reusable notes/tags, and sync-ready change journal)
    CREATE TABLE IF NOT EXISTS DzindeEntityUUID (EntityType TEXT NOT NULL, LocalID INTEGER NOT NULL, EntityUUID TEXT NOT NULL UNIQUE, CreatedAt FLOAT NOT NULL, PRIMARY KEY (EntityType, LocalID));
    CREATE TABLE IF NOT EXISTS DzindeSyncLog (Seq INTEGER PRIMARY KEY AUTOINCREMENT, EntityType TEXT NOT NULL, EntityUUID TEXT NOT NULL, LocalID INTEGER NOT NULL, Operation TEXT NOT NULL, Summary TEXT NOT NULL, PayloadJSON TEXT, Timestamp FLOAT NOT NULL, SyncedAt FLOAT);
    CREATE TABLE IF NOT EXISTS DzindePlaceHierarchy (PlaceID INTEGER PRIMARY KEY, ParentPlaceID INTEGER NOT NULL DEFAULT 0, PlaceCategory TEXT NOT NULL DEFAULT '', HistoricalNamesJSON TEXT, StartDate TEXT, EndDate TEXT, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS DzindeNoteTable (NoteID INTEGER PRIMARY KEY AUTOINCREMENT, NoteUUID TEXT NOT NULL UNIQUE, Title TEXT COLLATE RMNOCASE, Category TEXT NOT NULL DEFAULT 'General', Body TEXT NOT NULL DEFAULT '', IsPrivate INTEGER NOT NULL DEFAULT 0, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS DzindeNoteLinkTable (LinkID INTEGER PRIMARY KEY AUTOINCREMENT, NoteID INTEGER NOT NULL, OwnerType INTEGER NOT NULL, OwnerID INTEGER NOT NULL, UTCModDate FLOAT);
    CREATE TABLE IF NOT EXISTS DzindeTagLinkTable (LinkID INTEGER PRIMARY KEY AUTOINCREMENT, TagID INTEGER NOT NULL, OwnerType INTEGER NOT NULL, OwnerID INTEGER NOT NULL, ColorHex TEXT NOT NULL DEFAULT '#266D4E', UTCModDate FLOAT);

    CREATE INDEX IF NOT EXISTS idxAddressName ON AddressTable (Name);
    CREATE INDEX IF NOT EXISTS idxChangeID ON ChangeTable (OwnerID);
    CREATE INDEX IF NOT EXISTS idxChildFamilyID ON ChildTable (FamilyID);
    CREATE INDEX IF NOT EXISTS idxChildID ON ChildTable (ChildID);
    CREATE INDEX IF NOT EXISTS idxChildOrder ON ChildTable (ChildOrder);
    CREATE INDEX IF NOT EXISTS idxCitationLinkOwnerID ON CitationLinkTable (OwnerID);
    CREATE INDEX IF NOT EXISTS idxCitationName ON CitationTable (CitationName);
    CREATE INDEX IF NOT EXISTS idxCitationSourceID ON CitationTable (SourceID);
    CREATE INDEX IF NOT EXISTS idxDnaId1 ON DNATable (ID1);
    CREATE INDEX IF NOT EXISTS idxDnaId2 ON DNATable (ID2);
    CREATE INDEX IF NOT EXISTS idxFactTypeAbbrev ON FactTypeTable (Abbrev);
    CREATE INDEX IF NOT EXISTS idxFactTypeGedcomTag ON FactTypeTable (GedcomTag);
    CREATE INDEX IF NOT EXISTS idxFactTypeName ON FactTypeTable (Name);
    CREATE INDEX IF NOT EXISTS idxFamilyFatherID ON FamilyTable (FatherID);
    CREATE INDEX IF NOT EXISTS idxFamilyMotherID ON FamilyTable (MotherID);
    CREATE INDEX IF NOT EXISTS idxFanId1 ON FANTable (ID1);
    CREATE INDEX IF NOT EXISTS idxFanId2 ON FANTable (ID2);
    CREATE INDEX IF NOT EXISTS idxFANTypeName ON FANTypeTable (Name);
    CREATE INDEX IF NOT EXISTS idxGiven ON NameTable (Given);
    CREATE INDEX IF NOT EXISTS idxGivenMP ON NameTable (GivenMP);
    CREATE INDEX IF NOT EXISTS idxHealthOwnerId ON HealthTable (OwnerID);
    CREATE INDEX IF NOT EXISTS idxMediaFile ON MultimediaTable (MediaFile);
    CREATE INDEX IF NOT EXISTS idxMediaOwnerID ON MediaLinkTable (OwnerID);
    CREATE INDEX IF NOT EXISTS idxNameOwnerID ON NameTable (OwnerID);
    CREATE INDEX IF NOT EXISTS idxNamePrimary ON NameTable (IsPrimary);
    CREATE INDEX IF NOT EXISTS idxOwnerDate ON EventTable (OwnerID, SortDate);
    CREATE INDEX IF NOT EXISTS idxOwnerEvent ON EventTable (OwnerID, EventType);
    CREATE INDEX IF NOT EXISTS idxPlaceName ON PlaceTable (Name);
    CREATE INDEX IF NOT EXISTS idxRecType ON ConfigTable (RecType);
    CREATE INDEX IF NOT EXISTS idxReversePlaceName ON PlaceTable (Reverse);
    CREATE INDEX IF NOT EXISTS idxRoleEventType ON RoleTable (EventType);
    CREATE INDEX IF NOT EXISTS idxSourceName ON SourceTable (Name);
    CREATE INDEX IF NOT EXISTS idxSourceTemplateName ON SourceTemplateTable (Name);
    CREATE INDEX IF NOT EXISTS idxSurname ON NameTable (Surname);
    CREATE INDEX IF NOT EXISTS idxSurnameGiven ON NameTable (Surname, Given, BirthYear, DeathYear);
    CREATE INDEX IF NOT EXISTS idxTagType ON TagTable (TagType);
    CREATE INDEX IF NOT EXISTS idxTaskName ON TaskTable (Name);
    CREATE INDEX IF NOT EXISTS idxTaskOwnerID ON TaskLinkTable (OwnerID);
    CREATE INDEX IF NOT EXISTS idxURLOwnerID ON URLTable (OwnerID);
    CREATE INDEX IF NOT EXISTS idxWitnessEventID ON WitnessTable (EventID);
    CREATE INDEX IF NOT EXISTS idxWitnessPersonID ON WitnessTable (PersonID);
    CREATE UNIQUE INDEX IF NOT EXISTS idxExclusionIndex ON ExclusionTable (ExclusionType, ID1, ID2);
    CREATE INDEX IF NOT EXISTS idxDzindeSyncPending ON DzindeSyncLog (SyncedAt, Seq);
    CREATE INDEX IF NOT EXISTS idxDzindeNoteLinkOwner ON DzindeNoteLinkTable (OwnerType, OwnerID);
    CREATE INDEX IF NOT EXISTS idxDzindeTagLinkOwner ON DzindeTagLinkTable (OwnerType, OwnerID);
    """

    private static let suffix = "< [Date]>< [PlaceDetails]>< [Place]>."

    public static let factTypes: [(Int, Int, String, String, String, Int, Int, Int, String)] = [
        (1, 0, "Birth", "Birth", "BIRT", 0, 1, 1, "[person] was born" + suffix),
        (2, 0, "Death", "Death", "DEAT", 1, 1, 1, "[person] died< [Desc]>< [Date]>< [person:Age]>< [PlaceDetails]>< [Place]>."),
        (3, 0, "Christen", "Christen", "CHR", 0, 1, 1, "[person] was christened" + suffix),
        (4, 0, "Burial", "Burial", "BURI", 0, 1, 1, "[person] was buried" + suffix),
        (5, 0, "Cremation", "Cremation", "CREM", 0, 1, 1, "[person] was cremated" + suffix),
        (6, 0, "Adoption", "Adoption", "ADOP", 0, 1, 1, "[person] was adopted" + suffix),
        (7, 0, "Baptism", "Baptism", "BAPM", 0, 1, 1, "[person] was baptized" + suffix),
        (8, 0, "Bar Mitzvah", "Bar Mitzvah", "BARM", 0, 1, 1, "[person] celebrated his bar mitzvah" + suffix),
        (9, 0, "Bas Mitzvah", "Bas Mitzvah", "BASM", 0, 1, 1, "[person] celebrated her bas mitzvah" + suffix),
        (10, 0, "Blessing", "Blessing", "BLES", 0, 1, 1, "[person] was blessed" + suffix),
        (11, 0, "Christen (adult)", "Chr (adult)", "CHRA", 0, 1, 1, "[person] was christened as an adult" + suffix),
        (12, 0, "Confirmation", "Confirmation", "CONF", 0, 1, 1, "[person] was confirmed" + suffix),
        (13, 0, "First communion", "First comm", "FCOM", 0, 1, 1, "[person] received first communion" + suffix),
        (14, 0, "Ordination", "Ordination", "ORDN", 0, 1, 1, "[person] was ordained" + suffix),
        (15, 0, "Naturalization", "Naturalization", "NATU", 0, 1, 1, "[person] was naturalized" + suffix),
        (16, 0, "Emigration", "Emigration", "EMIG", 0, 1, 1, "[person] emigrated< [Date]>< from [Place:plain]>< [PlaceDetails]>."),
        (17, 0, "Immigration", "Immigration", "IMMI", 0, 1, 1, "[person] immigrated< [Date]>< to [Place:plain]>< [PlaceDetails]>."),
        (18, 0, "Census", "Census", "CENS", 0, 1, 1, "[person] appeared in the census" + suffix),
        (19, 0, "Probate", "Probate", "PROB", 0, 1, 1, "[person] had [person:hisher] estate probated" + suffix),
        (20, 0, "Will", "Will", "WILL", 0, 1, 1, "[person] signed a will" + suffix),
        (21, 0, "Graduation", "Graduation", "GRAD", 0, 1, 1, "[person] graduated" + suffix),
        (22, 0, "Retirement", "Retirement", "RETI", 0, 1, 1, "[person] retired" + suffix),
        (23, 0, "Description", "Description", "DSCR", 1, 1, 1, "[person] was described as [Desc]" + suffix),
        (24, 0, "Education", "Education", "EDUC", 1, 1, 1, "[person] was educated< [Desc]>" + suffix),
        (25, 0, "Nationality", "Nationality", "NATI", 1, 1, 1, "[person] was [Desc]" + suffix),
        (26, 0, "Occupation", "Occupation", "OCCU", 1, 1, 1, "[person] worked as [Desc:A]< [Date]>< [PlaceDetails]>< [Place]>."),
        (27, 0, "Property", "Property", "PROP", 1, 1, 1, "[person] owned [Desc]" + suffix),
        (28, 0, "Religion", "Religion", "RELI", 1, 1, 1, "[person] was [Desc]" + suffix),
        (29, 0, "Residence", "Residence", "RESI", 1, 1, 1, "[person] lived< [Desc]>< [PlaceDetails]>< [Place]>< [Date]>."),
        (30, 0, "Soc Sec No", "SSN", "SSN", 1, 0, 0, "[person] had Social Security Number [Desc]."),
        (31, 0, "LDS Baptism", "LDS Bapt", "BAPL", 0, 1, 1, "[person] was baptized into the LDS Church" + suffix),
        (32, 0, "LDS Endowment", "LDS Endow", "ENDL", 0, 1, 1, "[person] was endowed" + suffix),
        (33, 0, "LDS Seal to parents", "LDS SealPar", "SLGC", 0, 1, 1, "[person] was sealed to [person:hisher] parents" + suffix),
        (34, 0, "Ancestral File Number", "AFN", "AFN", 1, 0, 0, "[person] has Ancestral File Number [Desc]."),
        (35, 0, "Reference No", "Ref #", "REFN", 1, 0, 0, "[person] has reference number [Desc]."),
        (36, 0, "Caste", "Caste", "CAST", 1, 1, 1, "[person] was associated with [Desc]" + suffix),
        (37, 0, "Title (Nobility)", "Title", "TITL", 1, 1, 1, "[person] held the title of [Desc]" + suffix),
        (38, 0, "LDS Confirmation", "LDS Conf", "CONL", 0, 1, 1, "[person] was confirmed a member of the LDS Church" + suffix),
        (39, 0, "LDS Initiatory", "LDS Init", "WAC", 0, 1, 1, "[person] received LDS initiatory" + suffix),
        (300, 1, "Marriage", "Marriage", "MARR", 0, 1, 1, "[couple] <#Couple#was|were> married" + suffix),
        (301, 1, "Annulment", "Annulment", "ANUL", 0, 1, 1, "[couple] had their marriage annulled" + suffix),
        (302, 1, "Divorce", "Divorce", "DIV", 0, 1, 1, "[couple] <#Couple#was|were> divorced" + suffix),
        (303, 1, "Divorce filed", "Div. filed", "DIVF", 0, 1, 1, "[couple] filed for divorce" + suffix),
        (304, 1, "Engagement", "Engagement", "ENGA", 0, 1, 1, "[couple] <#Couple#was|were> engaged" + suffix),
        (305, 1, "Marriage Bann", "Marr Bann", "MARB", 0, 1, 1, "[couple] had marriage banns published" + suffix),
        (306, 1, "Marriage Contract", "Marr Contract", "MARC", 0, 1, 1, "[couple] signed a marriage contract" + suffix),
        (307, 1, "Marriage License", "Marr Lic", "MARL", 0, 1, 1, "[couple] obtained a marriage license" + suffix),
        (308, 1, "Marriage Settlement", "Marr Settlement", "MARS", 0, 1, 1, "[couple] made a marriage settlement" + suffix),
        (309, 1, "LDS Seal to spouse", "LDS SealSp", "SLGS", 0, 1, 1, "[couple] were sealed together" + suffix),
        (310, 1, "Residence (family)", "Residence (fam)", "RESI", 1, 1, 1, "[couple] lived< [Desc]>< [PlaceDetails]>< [Place]>< [Date]>."),
        (311, 1, "Census (family)", "Census (fam)", "CENS", 0, 1, 1, "[couple] appeared in the census" + suffix),
        (312, 1, "Separation", "Separation", "SEPA", 0, 1, 1, "[couple] separated" + suffix),
        (999, 0, "Miscellaneous", "Misc", "EVEN", 1, 1, 1, "[person]< [Desc]>" + suffix),
        (1000, 0, "Degree", "Degree", "DEGR", 1, 1, 1, "[person] received a< [Desc]> degree" + suffix),
        (1001, 0, "Military", "Military", "_MILT", 1, 1, 1, "[person] served in the military< with the [Desc]>" + suffix),
        (1002, 0, "Mission", "Mission", "_MISN", 1, 1, 1, "[person] served a mission" + suffix),
        (1003, 0, "Stillborn", "Stillborn", "_STILL", 0, 1, 1, "[person] was stillborn" + suffix),
        (1004, 0, "Illness", "Illness", "_ILLN", 1, 1, 1, "[person] was ill< with [Desc]>" + suffix),
        (1005, 0, "Living", "Living", "_LIVING", 0, 1, 1, "[person] was living" + suffix),
        (1006, 0, "Election", "Elected", "_ELEC", 1, 1, 1, "[person] was elected< as [Desc]>" + suffix),
        (1007, 0, "Excommunication", "Excomm", "_EXCM", 0, 1, 1, "[person] was excommunicated" + suffix),
        (1008, 0, "Namesake", "Namesake", "_NAMS", 1, 1, 0, "[person] was named after [Desc]."),
        (1009, 0, "Alternate name", "Alt. Name", "_AKA", 1, 1, 0, "[person] was also known as [Desc]< [Date]>."),
        (1010, 0, "DNA test", "DNA", "_DNA", 1, 1, 0, "[person] had a DNA test performed< [Desc]>< [Date]>."),
        (1011, 0, "Physical description", "Physical", "_PHYS", 1, 1, 0, "[person] was described as [Desc]< [Date]>."),
    ]

    public static let roles: [(Int, String, Int, String)] = [
        (1, "Doctor", 1, "[ThisPerson] delivered [person]" + suffix),
        (20, "Heir", 1, "[ThisPerson] was named an heir in the will of [person]" + suffix),
        (20, "Executor", 1, "[ThisPerson] was named executor of the will of [person]" + suffix),
        (18, "Household member", 1, "[ThisPerson] appeared in the household of [person] in the census" + suffix),
        (311, "Household member", 1, "[ThisPerson] appeared in the census in the household of [couple]" + suffix),
        (3, "Godparent", 1, "[ThisPerson] was a godparent at the christening of [person]" + suffix),
        (7, "Godparent", 1, "[ThisPerson] was a godparent at the baptism of [person]" + suffix),
        (300, "Officiant", 1, "[ThisPerson] officiated at the marriage of [couple]" + suffix),
        (4, "Informant", 1, "[ThisPerson] was the informant for the burial of [person]" + suffix),
        (2, "Informant", 1, "[ThisPerson] reported the death of [person]" + suffix),
    ]

    public static let fanTypes: [(String, String, String, String, String)] = [
        ("Friend", "Friend", "Friend", "[ThisPerson] was a friend of [person]< [Date]>.", ""),
        ("Neighbor", "Neighbor", "Neighbor", "[ThisPerson] was a neighbor of [person]< [Date]>< [Place]>.", ""),
        ("Godparent", "Godparent", "Godchild", "[ThisPerson] was the godparent of [person]< [Date]>.", "[ThisPerson] was the godchild of [person]< [Date]>."),
        ("Employment", "Employer", "Employee", "[ThisPerson] employed [person]< [Date]>< [Place]>.", "[ThisPerson] worked for [person]< [Date]>< [Place]>."),
        ("Teacher", "Teacher", "Student", "[ThisPerson] taught [person]< [Date]>.", "[ThisPerson] was a student of [person]< [Date]>."),
        ("Guardian", "Guardian", "Ward", "[ThisPerson] was the guardian of [person]< [Date]>.", "[ThisPerson] was the ward of [person]< [Date]>."),
        ("Business partner", "Partner", "Partner", "[ThisPerson] was in business with [person]< [Date]>< [Place]>.", ""),
        ("Fellow soldier", "Soldier", "Soldier", "[ThisPerson] served in the military with [person]< [Date]>.", ""),
        ("Classmate", "Classmate", "Classmate", "[ThisPerson] was a classmate of [person]< [Date]>.", ""),
        ("Clergy", "Clergy", "Parishioner", "[ThisPerson] was the minister of [person]< [Date]>.", "[ThisPerson] was a parishioner of [person]< [Date]>."),
        ("DNA match", "Match", "Match", "[ThisPerson] shares DNA with [person].", ""),
    ]

    private static func tf(_ fields: [(String, String, String, String, String)]) -> String {
        var out = "<Root><Fields>"
        for (t, n, d, h, det) in fields {
            out += "<Field><FieldName>\(n)</FieldName><DisplayName>\(d)</DisplayName><Type>\(t)</Type><Hint>\(h)</Hint><LongHint></LongHint><CitationField>\(det)</CitationField></Field>"
        }
        out += "</Fields></Root>"
        return out
    }

    public static let sourceTemplates: [(String, String, String, String, String, String, String)] = [
        ("Book (basic)", "A published book", "Published sources",
         "[Author], <i>[Title]</i> ([PubPlace]: [Publisher], [PubDate])<, [Page]>.",
         "[Author:Surname], <i>[Title:Abbrev]</i><, [Page]>.",
         "[Author:Reverse]. <i>[Title]</i>. [PubPlace]: [Publisher], [PubDate].",
         tf([("Name", "Author", "Author", "e.g. John /Smith/", "False"), ("Text", "Title", "Title", "", "False"),
             ("Place", "PubPlace", "Publication place", "", "False"), ("Text", "Publisher", "Publisher", "", "False"),
             ("Date", "PubDate", "Publication date", "", "False"), ("Text", "Page", "Page", "page(s) cited", "True")])),
        ("Census, U.S. Federal (basic)", "U.S. federal population schedule", "Census records",
         "[Year] U.S. census, [County] County, [State], population schedule<, [CivilDivision]>, <p. [Page]>, <dwelling [Dwelling]>, <family [Family]>, [Person]<; [Repository]>.",
         "[Year] U.S. census, [County] Co., [State], pop. sch.<, p. [Page]>, [Person].",
         "U.S. [State]. [County] County. [Year] U.S. census, population schedule.",
         tf([("Text", "Year", "Census year", "e.g. 1880", "False"), ("Text", "State", "State", "", "False"),
             ("Text", "County", "County", "", "False"), ("Text", "CivilDivision", "Civil division", "township, ward", "True"),
             ("Text", "Page", "Page", "", "True"), ("Text", "Dwelling", "Dwelling", "", "True"),
             ("Text", "Family", "Family", "", "True"), ("Name", "Person", "Person of interest", "", "True"),
             ("Text", "Repository", "Repository / database", "e.g. NARA microfilm", "False")])),
        ("Vital record (certificate)", "Birth, marriage or death certificate", "Vital records",
         "[Jurisdiction], [RecordType]< no. [CertNo]><, [Person]>< ([EventDate])>, [Office]<, [Location]>.",
         "[Jurisdiction], [RecordType]< no. [CertNo]><, [Person]>.",
         "[Jurisdiction]. [RecordType]s. [Office]<, [Location]>.",
         tf([("Text", "Jurisdiction", "Jurisdiction", "e.g. Ohio Department of Health", "False"),
             ("Text", "RecordType", "Record type", "e.g. death certificate", "False"), ("Text", "Office", "Issuing office", "", "False"),
             ("Place", "Location", "Office location", "", "False"), ("Text", "CertNo", "Certificate number", "", "True"),
             ("Name", "Person", "Person", "", "True"), ("Date", "EventDate", "Event date", "", "True")])),
        ("Website (basic)", "An online page", "Online sources",
         "\"[PageTitle],\" <i>[Website]</i> ([URL] : accessed [AccessDate])<, [Item]>.",
         "\"[PageTitle:Abbrev],\" <i>[Website]</i><, [Item]>.",
         "<i>[Website]</i>. [URL] : [AccessDate].",
         tf([("Text", "Website", "Website title", "", "False"), ("Text", "URL", "URL", "", "False"),
             ("Text", "PageTitle", "Page title", "", "True"), ("Date", "AccessDate", "Access date", "", "True"),
             ("Text", "Item", "Item of interest", "", "True")])),
        ("Newspaper article", "An item in a newspaper", "Published sources",
         "\"[Headline],\" <i>[Newspaper]</i> ([NewsPlace]), [IssueDate]<, p. [Page]>< col. [Column]>.",
         "\"[Headline:Abbrev],\" <i>[Newspaper]</i>, [IssueDate]<, p. [Page]>.",
         "<i>[Newspaper]</i>. [NewsPlace].",
         tf([("Text", "Newspaper", "Newspaper", "", "False"), ("Place", "NewsPlace", "Place of publication", "", "False"),
             ("Text", "Headline", "Headline", "", "True"), ("Date", "IssueDate", "Issue date", "", "True"),
             ("Text", "Page", "Page", "", "True"), ("Text", "Column", "Column", "", "True")])),
        ("Cemetery marker", "A gravestone or monument", "Cemetery records",
         "[Cemetery] ([CemPlace]), [Person] marker<, [Section]>; <photographed by [Photographer]>< [PhotoDate]>.",
         "[Cemetery], [Person] marker.",
         "[CemPlace]. [Cemetery]. Grave markers.",
         tf([("Text", "Cemetery", "Cemetery", "", "False"), ("Place", "CemPlace", "Cemetery location", "", "False"),
             ("Name", "Person", "Person", "", "True"), ("Text", "Section", "Section / plot", "", "True"),
             ("Name", "Photographer", "Photographer", "", "True"), ("Date", "PhotoDate", "Photo date", "", "True")])),
        ("Church register", "Parish or congregational register", "Church records",
         "[Church] ([ChurchPlace]), \"[Register],\" [Entry]<, p. [Page]>.",
         "[Church], \"[Register:Abbrev],\" [Entry].",
         "[ChurchPlace]. [Church]. \"[Register].\"",
         tf([("Text", "Church", "Church", "", "False"), ("Place", "ChurchPlace", "Church location", "", "False"),
             ("Text", "Register", "Register", "e.g. Baptisms 1820-1860", "False"), ("Text", "Entry", "Entry", "person and date", "True"),
             ("Text", "Page", "Page", "", "True")])),
        ("Family Bible", "Family Bible record", "Family records",
         "[Family] Family Bible, <i>[BibleTitle]</i> ([PubPlace]: [Publisher], [PubDate]), \"[Page]\"; <owned by [Owner]>< ([OwnerPlace])>.",
         "[Family] Family Bible, \"[Page].\"",
         "[Family] Family Bible. <i>[BibleTitle]</i>. [PubPlace]: [Publisher], [PubDate].",
         tf([("Text", "Family", "Family", "", "False"), ("Text", "BibleTitle", "Bible title", "", "False"),
             ("Place", "PubPlace", "Publication place", "", "False"), ("Text", "Publisher", "Publisher", "", "False"),
             ("Date", "PubDate", "Publication date", "", "False"), ("Name", "Owner", "Current owner", "", "False"),
             ("Place", "OwnerPlace", "Owner location", "", "False"), ("Text", "Page", "Page / section", "", "True")])),
        ("Interview", "Oral interview", "Personal knowledge",
         "[Informant] ([InfAddress]), interview by [Interviewer], [IntDate]<; [Item]>.",
         "[Informant:Surname] interview, [IntDate].",
         "[Informant:Reverse]. Interview. [IntDate].",
         tf([("Name", "Informant", "Informant", "", "False"), ("Place", "InfAddress", "Informant address", "", "False"),
             ("Name", "Interviewer", "Interviewer", "", "False"), ("Date", "IntDate", "Interview date", "", "False"),
             ("Text", "Item", "Item of interest", "", "True")])),
    ]

    public static func seed(_ con: SQLiteConnection) throws {
        let now = utcNow()
        try con.transaction {
            for (fid, own, name, abbr, tag, uv, ud, up, sent) in factTypes {
                try con.run(
                    "INSERT OR IGNORE INTO FactTypeTable VALUES (?,?,?,?,?,?,?,?,?,?,?);",
                    [.int(Int64(fid)), .int(Int64(own)), .text(name), .text(abbr), .text(tag),
                     .int(Int64(uv)), .int(Int64(ud)), .int(Int64(up)), .text(sent), .int(0), .double(now)]
                )
            }
            for (idx, role) in roles.enumerated() {
                try con.run(
                    "INSERT OR IGNORE INTO RoleTable VALUES (?,?,?,?,?,?);",
                    [.int(Int64(idx + 1)), .text(role.1), .int(Int64(role.0)), .int(Int64(role.2)), .text(role.3), .double(now)]
                )
            }
            for (idx, fan) in fanTypes.enumerated() {
                try con.run(
                    "INSERT OR IGNORE INTO FANTypeTable VALUES (?,?,?,?,?,?,?);",
                    [.int(Int64(idx + 1)), .text(fan.0), .text(fan.1), .text(fan.2), .text(fan.3), .text(fan.4), .double(now)]
                )
            }
            for (idx, tmpl) in sourceTemplates.enumerated() {
                try con.run(
                    "INSERT OR IGNORE INTO SourceTemplateTable VALUES (?,?,?,?,?,?,?,?,?,?);",
                    [.int(Int64(10001 + idx)), .text(tmpl.0), .text(tmpl.1), .int(0), .text(tmpl.2),
                     .text(tmpl.3), .text(tmpl.4), .text(tmpl.5), .text(tmpl.6), .double(now)]
                )
            }
        }
    }
}
