import Foundation

public final class GenealogyDatabase: @unchecked Sendable {
    public let connection: SQLiteConnection
    public var path: String { connection.path }
    public var fileName: String { URL(fileURLWithPath: path).lastPathComponent }

    public static let healthConditions: [String] = [
        "Cancer", "Heart disease", "Stroke", "Diabetes", "High blood pressure", "High cholesterol",
        "Asthma", "Alzheimer's / dementia", "Depression", "Mental illness", "Kidney disease",
        "Liver disease", "Osteoporosis", "Arthritis", "Birth defect", "Genetic disorder",
        "Allergy", "Vision", "Hearing", "Other"
    ]

    public static let dnaProviders: [(Int, String)] = [
        (0, "None"), (1, "AncestryDNA"), (2, "23andMe"), (3, "FamilyTreeDNA"),
        (4, "MyHeritage"), (5, "LivingDNA"), (6, "GEDmatch"), (7, "Other")
    ]

    public init(connection: SQLiteConnection) throws {
        self.connection = connection
        try upgrade()
    }

    public static func create(at path: String, overwrite: Bool = false) throws -> GenealogyDatabase {
        let fm = FileManager.default
        if fm.fileExists(atPath: path) {
            if overwrite {
                try fm.removeItem(atPath: path)
                try? fm.removeItem(atPath: path + "-wal")
                try? fm.removeItem(atPath: path + "-shm")
            } else {
                throw DzindeError.fileAlreadyExists(path)
            }
        }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let con = try SQLiteConnection(path: path)
        try con.execute(RMSchema.schemaSQL)
        try RMSchema.seed(con)
        let db = try GenealogyDatabase(connection: con)
        _ = try db.databaseUUID()
        return db
    }

    public static func open(at path: String) throws -> GenealogyDatabase {
        guard FileManager.default.fileExists(atPath: path) else {
            throw DzindeError.fileNotFound(path)
        }
        let con = try SQLiteConnection(path: path)
        do {
            _ = try con.queryOne("SELECT 1 FROM PersonTable LIMIT 1;")
        } catch {
            con.close()
            throw DzindeError.invalidDatabase("Not a valid RootsMagic / Dzinde .rmtree database.")
        }
        return try GenealogyDatabase(connection: con)
    }

    public func close() {
        connection.close()
    }

    public func upgrade() throws {
        try connection.execute(RMSchema.schemaSQL)
        connection.invalidateColumnCache()
        if try connection.queryOne("SELECT 1 FROM FactTypeTable LIMIT 1;") == nil {
            try RMSchema.seed(connection)
        }
        _ = try databaseUUID()
        // Earlier Dzinde builds (and the Python app) sorted RMNOCASE by code point, so their name indexes are out of
        // RootsMagic's order. Rebuild them once. ponytail: a file edited by the Python app afterwards needs
        // Tools › File Maintenance › Rebuild Indexes; a per-open order check would catch it, at a cost on big trees.
        let marker: [SQLiteValue] = [.int(Int64(RMSchema.dzConfigRecType)), .text("Collation")]
        if try connection.queryOne("SELECT 1 FROM ConfigTable WHERE RecType=? AND Title=? AND DataRec='unicode';", marker) == nil {
            try connection.transaction {
                try connection.execute("REINDEX RMNOCASE;")
                try connection.run("DELETE FROM ConfigTable WHERE RecType=? AND Title=?;", marker)
                try connection.run("INSERT INTO ConfigTable (RecType, Title, DataRec) VALUES (?, ?, 'unicode');", marker)
            }
        }
    }

    // MARK: - Settings & Sync Metadata

    public func databaseUUID() throws -> String {
        if let row = try connection.queryOne(
            "SELECT DataRec FROM ConfigTable WHERE RecType=? AND Title=?;",
            [.int(Int64(RMSchema.dzConfigRecType)), .text("DatabaseUUID")]
        ), let existing = row.string("DataRec").nilIfEmpty {
            return existing
        }
        let fresh = UUID().uuidString.lowercased()
        try connection.insert(into: "ConfigTable", values: [
            "RecType": .int(Int64(RMSchema.dzConfigRecType)),
            "Title": .text("DatabaseUUID"),
            "DataRec": .text(fresh)
        ])
        return fresh
    }

    public func settings() throws -> DzindeSettings {
        var s = DzindeSettings()
        if let row = try connection.queryOne(
            "SELECT DataRec FROM ConfigTable WHERE RecType=? AND Title=?;",
            [.int(Int64(RMSchema.dzConfigRecType)), .text("Settings")]
        ), let raw = row.data("DataRec"),
           let dict = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            if let v = dict["dateFormat"] as? String { s.dateFormat = v }
            if let v = dict["surnameCaps"] as? Bool { s.surnameCaps = v }
            if let v = dict["nameFormat"] as? String { s.nameFormat = v }
            if let v = dict["showIds"] as? Bool { s.showIds = v }
            if let v = dict["theme"] as? String { s.theme = v }
            if let v = dict["fontScale"] as? Double { s.fontScale = v }
            if let v = dict["rootPersonId"] as? Int { s.rootPersonId = v }
            if let v = dict["livingYears"] as? Int { s.livingYears = v }
            if let v = dict["mediaFolder"] as? String { s.mediaFolder = v }
            if let v = dict["backupFolder"] as? String { s.backupFolder = v }
            if let v = dict["exportFolder"] as? String { s.exportFolder = v }
            if let v = dict["activeColorSet"] as? Int { s.activeColorSet = v }
            if let v = dict["showLds"] as? Bool { s.showLds = v }
            if let v = dict["enabledDashboardWidgets"] as? [String] { s.enabledDashboardWidgets = v }
            if let prep = dict["preparer"] as? [String: Any] {
                s.preparer = PreparerInfo(
                    name: prep["name"] as? String ?? "",
                    address: prep["address"] as? String ?? "",
                    email: prep["email"] as? String ?? "",
                    phone: prep["phone"] as? String ?? ""
                )
            }
            if let provs = dict["webSearchProviders"] as? [[String: Any]] {
                s.webSearchProviders = provs.compactMap {
                    guard let n = $0["name"] as? String, let u = $0["url"] as? String else { return nil }
                    return WebSearchProvider(name: n, url: u)
                }
            }
        }
        return s
    }

    /// Merges into the stored record, so keys this app doesn't model (the Python Dzinde's
    /// colour names, list columns…) survive a save.
    public func saveSettings(_ s: DzindeSettings) throws {
        let row = try connection.queryOne(
            "SELECT RecID, DataRec FROM ConfigTable WHERE RecType=? AND Title=?;",
            [.int(Int64(RMSchema.dzConfigRecType)), .text("Settings")]
        )
        var merged = row?.data("DataRec").flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let ours = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any] ?? [:]
        merged.merge(ours) { _, new in new }
        let data = try JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys])
        let jsonStr = String(data: data, encoding: .utf8) ?? "{}"
        if let row {
            try connection.update(table: "ConfigTable", primaryKey: "RecID", id: row.int64("RecID"), values: [
                "DataRec": .text(jsonStr)
            ])
        } else {
            try connection.insert(into: "ConfigTable", values: [
                "RecType": .int(Int64(RMSchema.dzConfigRecType)),
                "Title": .text("Settings"),
                "DataRec": .text(jsonStr)
            ])
        }
    }

    // MARK: - Sync Change Log Boundary

    @discardableResult
    public func ensureEntityUUID(entityType: String, localID: Int, preferredUUID: String? = nil) throws -> String {
        if let existing = try connection.queryOne(
            "SELECT EntityUUID FROM DzindeEntityUUID WHERE EntityType=? AND LocalID=?;",
            [.text(entityType), .int(Int64(localID))]
        ) {
            return existing.string("EntityUUID")
        }
        let uid = preferredUUID?.nilIfEmpty ?? UUID().uuidString.lowercased()
        try connection.run(
            "INSERT OR IGNORE INTO DzindeEntityUUID (EntityType, LocalID, EntityUUID, CreatedAt) VALUES (?,?,?,?);",
            [.text(entityType), .int(Int64(localID)), .text(uid), .double(Date().timeIntervalSince1970)]
        )
        return uid
    }

    public func logSyncChange(
        entityType: String,
        localID: Int,
        operation: String,
        summary: String,
        payload: [String: String] = [:],
        preferredUUID: String? = nil
    ) {
        do {
            let uuid = try ensureEntityUUID(entityType: entityType, localID: localID, preferredUUID: preferredUUID)
            let payloadJSON: String
            if payload.isEmpty {
                payloadJSON = "{}"
            } else if let d = try? JSONSerialization.data(withJSONObject: payload), let s = String(data: d, encoding: .utf8) {
                payloadJSON = s
            } else {
                payloadJSON = "{}"
            }
            try connection.run(
                "INSERT INTO DzindeSyncLog (EntityType, EntityUUID, LocalID, Operation, Summary, PayloadJSON, Timestamp, SyncedAt) VALUES (?,?,?,?,?,?,?,NULL);",
                [.text(entityType), .text(uuid), .int(Int64(localID)), .text(operation), .text(summary), .text(payloadJSON), .double(Date().timeIntervalSince1970)]
            )
            // Mirror into RootsMagic's ChangeTable for native RM awareness
            let ownerMap: [String: Int] = ["person": 0, "family": 1, "event": 2, "source": 3, "citation": 4, "place": 5, "task": 6, "media": 11]
            if let ot = ownerMap[entityType] {
                let now = RMSchema.utcNow()
                try connection.run(
                    "INSERT INTO ChangeTable (OwnerType, OwnerID, Date, UTCModDate) VALUES (?,?,?,?);",
                    [.int(Int64(ot)), .int(Int64(localID)), .double(now), .double(now)]
                )
            }
        } catch {
            // Never crash user edits on non-critical audit log failure
        }
    }

    public func syncStatus() throws -> SyncStatusSummary {
        let dbUUID = try databaseUUID()
        let pending = try connection.scalarInt("SELECT COUNT(*) FROM DzindeSyncLog WHERE SyncedAt IS NULL;")
        let total = try connection.scalarInt("SELECT COUNT(*) FROM DzindeSyncLog;")
        let lastRow = try connection.queryOne("SELECT MAX(SyncedAt) AS lastSync FROM DzindeSyncLog WHERE SyncedAt IS NOT NULL;")
        let lastSyncDouble = lastRow?.double("lastSync") ?? 0
        let lastDate = lastSyncDouble > 0 ? Date(timeIntervalSince1970: lastSyncDouble) : nil
        let status = pending == 0
            ? "Local archive ready (0 unsynced changes)"
            : "\(pending) local change\(pending == 1 ? "" : "s") queued for future web sync"
        return SyncStatusSummary(
            databaseUUID: dbUUID,
            pendingChangeCount: pending,
            totalLoggedChanges: total,
            lastSyncedAt: lastDate,
            remoteEndpointConfigured: false,
            statusText: status
        )
    }

    public func recentSyncChanges(limit: Int = 100) throws -> [SyncChangeEntry] {
        let rows = try connection.query(
            "SELECT Seq, EntityType, EntityUUID, LocalID, Operation, Summary, Timestamp, SyncedAt FROM DzindeSyncLog ORDER BY Seq DESC LIMIT ?;",
            [.int(Int64(limit))]
        )
        return rows.map { r in
            let syncedTs = r.double("SyncedAt")
            return SyncChangeEntry(
                id: r.int64("Seq"),
                entityType: r.string("EntityType"),
                entityUUID: r.string("EntityUUID"),
                localID: r.int("LocalID"),
                operation: r.string("Operation"),
                summary: r.string("Summary"),
                timestamp: Date(timeIntervalSince1970: r.double("Timestamp")),
                syncedAt: syncedTs > 0 ? Date(timeIntervalSince1970: syncedTs) : nil
            )
        }
    }

    public func exportSyncDeltaJSON() throws -> String {
        let changes = try recentSyncChanges(limit: 1000)
        let payload: [String: Any] = [
            "schemaVersion": 1,
            "databaseUUID": try databaseUUID(),
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "pendingCount": changes.filter { $0.syncedAt == nil }.count,
            "changes": changes.map { c in
                [
                    "seq": c.id,
                    "entityType": c.entityType,
                    "entityUUID": c.entityUUID,
                    "localID": c.localID,
                    "operation": c.operation,
                    "summary": c.summary,
                    "timestamp": ISO8601DateFormatter().string(from: c.timestamp)
                ] as [String: Any]
            }
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    // MARK: - Names & Soundex

    public static func soundex(_ raw: String) -> String {
        let letters = raw.uppercased().filter { $0.isASCII && $0.isLetter }
        guard let first = letters.first else { return "" }
        let table: [Character: Character] = [
            "B": "1", "F": "1", "P": "1", "V": "1",
            "C": "2", "G": "2", "J": "2", "K": "2", "Q": "2", "S": "2", "X": "2", "Z": "2",
            "D": "3", "T": "3",
            "L": "4",
            "M": "5", "N": "5",
            "R": "6"
        ]
        var out = String(first)
        var last = table[first]
        for ch in letters.dropFirst() {
            let code = table[ch]
            if let code, code != last {
                out.append(code)
            }
            if ch != "H" && ch != "W" {
                last = code
            }
        }
        while out.count < 4 { out.append("0") }
        return String(out.prefix(4))
    }

    public func primaryNameRow(for personID: Int) throws -> SQLiteRow? {
        if let r = try connection.queryOne("SELECT * FROM NameTable WHERE OwnerID=? AND IsPrimary=1 LIMIT 1;", [.int(Int64(personID))]) {
            return r
        }
        return try connection.queryOne("SELECT * FROM NameTable WHERE OwnerID=? ORDER BY NameID LIMIT 1;", [.int(Int64(personID))])
    }

    public func formatName(_ n: SQLiteRow?, style: String = "given_surname", surnameCaps: Bool = false) -> String {
        guard let n else { return "" }
        var surname = n.string("Surname")
        if surnameCaps { surname = surname.uppercased() }
        let given = n.string("Given")
        let prefix = n.string("Prefix")
        let suffix = n.string("Suffix")
        let nickname = n.string("Nickname")
        switch style {
        case "surname_given":
            let base = [surname, given].filter { !$0.isEmpty }.joined(separator: ", ")
            return suffix.isEmpty ? base : "\(base), \(suffix)"
        case "full":
            let mid = nickname.isEmpty ? given : "\(given) \"\(nickname)\""
            return [prefix, mid, surname, suffix].filter { !$0.isEmpty }.joined(separator: " ")
        default:
            let base = [given, surname].filter { !$0.isEmpty }.joined(separator: " ")
            return suffix.isEmpty ? base : "\(base) \(suffix)"
        }
    }

    public func personName(_ personID: Int, style: String? = nil, surnameCaps: Bool? = nil) throws -> String {
        guard personID > 0 else { return "" }
        let s = try settings()
        return formatName(try primaryNameRow(for: personID), style: style ?? s.nameFormat, surnameCaps: surnameCaps ?? s.surnameCaps)
    }

    public func refreshNameYears(for personID: Int) throws {
        let birth = try firstEvent(ownerType: 0, ownerID: personID, types: [1, 3, 7])
        let death = try firstEvent(ownerType: 0, ownerID: personID, types: [2, 4, 5])
        let by = birth.map { RMDate.year($0.string("Date")) } ?? 0
        let dy = death.map { RMDate.year($0.string("Date")) } ?? 0
        try connection.run(
            "UPDATE NameTable SET BirthYear=?, DeathYear=? WHERE OwnerID=?;",
            [.int(Int64(by)), .int(Int64(dy)), .int(Int64(personID))]
        )
    }

    @discardableResult
    public func saveName(
        nameID: Int? = nil,
        ownerID: Int,
        given: String,
        surname: String,
        prefix: String = "",
        suffix: String = "",
        nickname: String = "",
        nameType: NameKind = .standard,
        dateText: String = "",
        isPrimary: Bool = false,
        isPrivate: Bool = false,
        proof: ProofLevel = .none,
        note: String = ""
    ) throws -> Int {
        let encoded = RMDate.encode(dateText)
        let sortDate = RMDate.sortDate(encoded)
        var values: [String: SQLiteValue] = [
            "OwnerID": .int(Int64(ownerID)),
            "Given": .text(given),
            "Surname": .text(surname),
            "Prefix": .text(prefix),
            "Suffix": .text(suffix),
            "Nickname": .text(nickname),
            "NameType": .int(Int64(nameType.rawValue)),
            "Date": .text(encoded),
            "SortDate": .int(sortDate),
            "IsPrimary": .int(isPrimary ? 1 : 0),
            "IsPrivate": .int(isPrivate ? 1 : 0),
            "Proof": .int(Int64(proof.rawValue)),
            "Note": .text(note),
            "SurnameMP": .text(Self.soundex(surname)),
            "GivenMP": .text(Self.soundex(given)),
            "NicknameMP": .text(Self.soundex(nickname))
        ]
        let nid: Int = try connection.transaction {
            let resolvedID: Int
            if let existing = nameID, existing > 0 {
                try connection.update(table: "NameTable", primaryKey: "NameID", id: Int64(existing), values: values)
                resolvedID = existing
            } else {
                values.merge(["Sentence": .text(""), "Display": .int(0), "Language": .text("")]) { current, _ in current }
                resolvedID = Int(try connection.insert(into: "NameTable", values: values))
            }
            if isPrimary {
                try connection.run("UPDATE NameTable SET IsPrimary=0 WHERE OwnerID=? AND NameID<>?;", [.int(Int64(ownerID)), .int(Int64(resolvedID))])
            }
            try refreshNameYears(for: ownerID)
            return resolvedID
        }
        logSyncChange(entityType: "person", localID: ownerID, operation: "update", summary: "Updated name: \(given) \(surname)")
        return nid
    }

    public func deleteName(_ nameID: Int) throws {
        guard let row = try connection.queryOne("SELECT OwnerID, IsPrimary FROM NameTable WHERE NameID=?;", [.int(Int64(nameID))]) else { return }
        if row.bool("IsPrimary") {
            throw DzindeError.invalidOperation("Cannot delete the primary name; promote another name first.")
        }
        try connection.transaction {
            try connection.run("DELETE FROM NameTable WHERE NameID=?;", [.int(Int64(nameID))])
            try deleteOwnerLinks(ownerType: OwnerType.name.rawValue, ownerID: nameID)
        }
        logSyncChange(entityType: "person", localID: row.int("OwnerID"), operation: "update", summary: "Removed alternate name")
    }

    // MARK: - People CRUD & Queries

    @discardableResult
    public func addPerson(
        given: String,
        surname: String,
        sex: Sex = .unknown,
        prefix: String = "",
        suffix: String = "",
        nickname: String = "",
        birthDate: String = "",
        birthPlace: String = "",
        deathDate: String = "",
        deathPlace: String = "",
        living: Bool = false,
        note: String = "",
        uniqueID: String? = nil
    ) throws -> Int {
        let uid = uniqueID?.nilIfEmpty ?? RMSchema.uniqueID()
        let pid = try connection.transaction { () -> Int in
            let id = Int(try connection.insert(into: "PersonTable", values: [
                "UniqueID": .text(uid),
                "Sex": .int(Int64(sex.rawValue)),
                "ParentID": .int(0),
                "SpouseID": .int(0),
                "Color": .int(0),
                "Color1": .int(0), "Color2": .int(0), "Color3": .int(0), "Color4": .int(0),
                "Color5": .int(0), "Color6": .int(0), "Color7": .int(0), "Color8": .int(0), "Color9": .int(0),
                "Relate1": .int(0),
                "Relate2": .int(0),
                "Flags": .int(0),
                "Living": .int(living ? 1 : 0),
                "IsPrivate": .int(0),
                "Proof": .int(0),
                "Bookmark": .int(0),
                "Note": .text(note)
            ]))
            try saveName(
                ownerID: id,
                given: given,
                surname: surname,
                prefix: prefix,
                suffix: suffix,
                nickname: nickname,
                nameType: .standard,
                isPrimary: true
            )
            if !birthDate.trimmingCharacters(in: .whitespaces).isEmpty || !birthPlace.trimmingCharacters(in: .whitespaces).isEmpty {
                try addFact(ownerType: .person, ownerID: id, factTypeID: 1, date: birthDate, place: birthPlace)
            }
            if !deathDate.trimmingCharacters(in: .whitespaces).isEmpty || !deathPlace.trimmingCharacters(in: .whitespaces).isEmpty {
                try addFact(ownerType: .person, ownerID: id, factTypeID: 2, date: deathDate, place: deathPlace)
            }
            return id
        }
        logSyncChange(entityType: "person", localID: pid, operation: "create", summary: "Added \(given) \(surname)".trimmingCharacters(in: .whitespaces), preferredUUID: uid)
        return pid
    }

    public func updatePerson(
        _ personID: Int,
        sex: Sex? = nil,
        living: Bool? = nil,
        isPrivate: Bool? = nil,
        proof: ProofLevel? = nil,
        bookmark: Bool? = nil,
        color: Int? = nil,
        note: String? = nil
    ) throws {
        var vals: [String: SQLiteValue] = [:]
        if let sex { vals["Sex"] = .int(Int64(sex.rawValue)) }
        if let living { vals["Living"] = .int(living ? 1 : 0) }
        if let isPrivate { vals["IsPrivate"] = .int(isPrivate ? 1 : 0) }
        if let proof { vals["Proof"] = .int(Int64(proof.rawValue)) }
        if let bookmark { vals["Bookmark"] = .int(bookmark ? 1 : 0) }
        if let color {
            let s = try settings()
            let col = s.activeColorSet == 0 ? "Color" : "Color\(s.activeColorSet)"
            vals[col] = .int(Int64(color))
        }
        if let note { vals["Note"] = .text(note) }
        try connection.update(table: "PersonTable", primaryKey: "PersonID", id: Int64(personID), values: vals)
        logSyncChange(entityType: "person", localID: personID, operation: "update", summary: "Updated person #\(personID)")
    }

    public func deletePerson(_ personID: Int) throws {
        let name = (try? personName(personID)) ?? "#\(personID)"
        try connection.transaction {
            let fams = try connection.query("SELECT FamilyID, FatherID, MotherID FROM FamilyTable WHERE FatherID=? OR MotherID=?;", [.int(Int64(personID)), .int(Int64(personID))])
            for f in fams {
                let fid = f.int("FamilyID")
                let col = f.int("FatherID") == personID ? "FatherID" : "MotherID"
                try connection.run("UPDATE FamilyTable SET \(col)=0 WHERE FamilyID=?;", [.int(Int64(fid))])
                try pruneFamily(fid)
            }
            let childRows = try connection.query("SELECT FamilyID FROM ChildTable WHERE ChildID=?;", [.int(Int64(personID))])
            for c in childRows {
                let fid = c.int("FamilyID")
                try connection.run("DELETE FROM ChildTable WHERE ChildID=? AND FamilyID=?;", [.int(Int64(personID)), .int(Int64(fid))])
                try pruneFamily(fid)
            }
            let events = try connection.query("SELECT EventID FROM EventTable WHERE OwnerType=0 AND OwnerID=?;", [.int(Int64(personID))])
            for e in events {
                try deleteEventInternal(e.int("EventID"))
            }
            let names = try connection.query("SELECT NameID FROM NameTable WHERE OwnerID=?;", [.int(Int64(personID))])
            for n in names {
                try deleteOwnerLinks(ownerType: OwnerType.name.rawValue, ownerID: n.int("NameID"))
            }
            try connection.run("DELETE FROM NameTable WHERE OwnerID=?;", [.int(Int64(personID))])
            try connection.run("DELETE FROM WitnessTable WHERE PersonID=?;", [.int(Int64(personID))])
            try connection.run("DELETE FROM FANTable WHERE ID1=? OR ID2=?;", [.int(Int64(personID)), .int(Int64(personID))])
            try connection.run("DELETE FROM DNATable WHERE ID1=? OR ID2=?;", [.int(Int64(personID)), .int(Int64(personID))])
            try connection.run("DELETE FROM HealthTable WHERE OwnerID=?;", [.int(Int64(personID))])
            try deleteOwnerLinks(ownerType: OwnerType.person.rawValue, ownerID: personID)
            try removeFromAllGroups(personID)
            try connection.run("DELETE FROM PersonTable WHERE PersonID=?;", [.int(Int64(personID))])
        }
        logSyncChange(entityType: "person", localID: personID, operation: "delete", summary: "Deleted \(name)")
    }

    private func deleteOwnerLinks(ownerType: Int, ownerID: Int) throws {
        for table in ["CitationLinkTable", "MediaLinkTable", "TaskLinkTable", "URLTable", "AddressLinkTable", "DzindeNoteLinkTable", "DzindeTagLinkTable"] {
            try connection.run("DELETE FROM \(table) WHERE OwnerType=? AND OwnerID=?;", [.int(Int64(ownerType)), .int(Int64(ownerID))])
        }
    }

    public func allPeople(search: String = "", includeAlternateNames: Bool = false, limit: Int = -1) throws -> [PersonSummary] {
        let s = try settings()
        let colorCol = s.activeColorSet == 0 ? "Color" : "Color\(s.activeColorSet)"
        var clauses: [String] = []
        var params: [SQLiteValue] = []
        if !includeAlternateNames {
            clauses.append("n.IsPrimary=1")
        }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            if q.contains(",") {
                let parts = q.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                clauses.append("n.Surname LIKE ? AND n.Given LIKE ?")
                params.append(.text((parts.first ?? "") + "%"))
                params.append(.text((parts.count > 1 ? parts[1] : "") + "%"))
            } else if let numericID = Int(q) {
                clauses.append("n.OwnerID=?")
                params.append(.int(Int64(numericID)))
            } else {
                for word in q.split(whereSeparator: \.isWhitespace) {
                    let w = String(word)
                    clauses.append("(n.Surname LIKE ? OR n.Given LIKE ? OR n.Nickname LIKE ?)")
                    params.append(.text("%" + w + "%"))
                    params.append(.text("%" + w + "%"))
                    params.append(.text("%" + w + "%"))
                }
            }
        }
        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        params.append(.int(Int64(limit)))
        let sql = """
        SELECT p.PersonID, p.UniqueID, p.Sex, p.Living, p.IsPrivate, p.Bookmark, p.ParentID, p.SpouseID,
               p.\(colorCol) AS ActiveColor,
               n.Surname, n.Given, n.Prefix, n.Suffix, n.Nickname, n.BirthYear, n.DeathYear,
               (SELECT pl.Name FROM EventTable e JOIN PlaceTable pl ON pl.PlaceID=e.PlaceID
                WHERE e.OwnerType=0 AND e.OwnerID=p.PersonID AND e.EventType=1 ORDER BY e.IsPrimary DESC LIMIT 1) AS BirthPlace
        FROM NameTable n
        JOIN PersonTable p ON p.PersonID = n.OwnerID
        \(whereSQL)
        ORDER BY n.Surname COLLATE RMNOCASE, n.Given COLLATE RMNOCASE, n.BirthYear
        LIMIT ?;
        """
        let rows = try connection.query(sql, params)
        var seen = Set<Int>()
        var results: [PersonSummary] = []
        results.reserveCapacity(rows.count)
        for r in rows {
            let pid = r.int("PersonID")
            if !includeAlternateNames && !seen.insert(pid).inserted { continue }
            results.append(PersonSummary(
                id: pid,
                uniqueID: r.string("UniqueID"),
                name: formatName(r, style: s.nameFormat, surnameCaps: s.surnameCaps),
                given: r.string("Given"),
                surname: r.string("Surname"),
                suffix: r.string("Suffix"),
                sex: Sex(rawValue: r.int("Sex")) ?? .unknown,
                birth: r.string("BirthPlace").isEmpty ? nil : FactBrief(id: 0, type: 1, date: "", place: r.string("BirthPlace")),
                death: nil,
                birthYear: r.int("BirthYear"),
                deathYear: r.int("DeathYear"),
                living: r.bool("Living"),
                isPrivate: r.bool("IsPrivate"),
                color: r.int("ActiveColor"),
                bookmark: r.bool("Bookmark"),
                parentFamilyID: r.int("ParentID"),
                spouseFamilyID: r.int("SpouseID"),
                hasParents: r.int("ParentID") > 0,
                photoPath: nil
            ))
        }
        return results
    }

    public func personSummary(_ personID: Int, settings cachedSettings: DzindeSettings? = nil) throws -> PersonSummary? {
        guard personID > 0,
              let p = try connection.queryOne("SELECT * FROM PersonTable WHERE PersonID=?;", [.int(Int64(personID))])
        else { return nil }
        let s = try cachedSettings ?? settings()
        let n = try primaryNameRow(for: personID)
        let b = try firstEvent(ownerType: 0, ownerID: personID, types: [1, 3, 7])
        let d = try firstEvent(ownerType: 0, ownerID: personID, types: [2, 4, 5])
        let colorCol = s.activeColorSet == 0 ? "Color" : "Color\(s.activeColorSet)"
        let hasParents = (try connection.scalarInt("SELECT COUNT(*) FROM ChildTable WHERE ChildID=?;", [.int(Int64(personID))])) > 0
        let photo = try primaryPhotoPath(for: personID)
        return PersonSummary(
            id: personID,
            uniqueID: p.string("UniqueID"),
            name: formatName(n, style: s.nameFormat, surnameCaps: s.surnameCaps),
            given: n?.string("Given") ?? "",
            surname: n?.string("Surname") ?? "",
            suffix: n?.string("Suffix") ?? "",
            sex: Sex(rawValue: p.int("Sex")) ?? .unknown,
            birth: try b.map { try factBrief($0, dateFormat: s.dateFormat) },
            death: try d.map { try factBrief($0, dateFormat: s.dateFormat) },
            birthYear: b.map { RMDate.year($0.string("Date")) } ?? (n?.int("BirthYear") ?? 0),
            deathYear: d.map { RMDate.year($0.string("Date")) } ?? (n?.int("DeathYear") ?? 0),
            living: p.bool("Living"),
            isPrivate: p.bool("IsPrivate"),
            color: p.int(colorCol),
            bookmark: p.bool("Bookmark"),
            parentFamilyID: p.int("ParentID"),
            spouseFamilyID: p.int("SpouseID"),
            hasParents: hasParents,
            photoPath: photo
        )
    }

    /// `hidingLiving` leaves out events this person only witnessed when they belong to someone living.
    public func personDetail(_ personID: Int, hidingLiving: Bool = false) throws -> PersonDetail {
        let s = try settings()
        guard let p = try connection.queryOne("SELECT * FROM PersonTable WHERE PersonID=?;", [.int(Int64(personID))]),
              let summary = try personSummary(personID, settings: s)
        else {
            throw DzindeError.recordNotFound("Person #\(personID) not found")
        }
        let nameRows = try connection.query("SELECT * FROM NameTable WHERE OwnerID=? ORDER BY IsPrimary DESC, NameID;", [.int(Int64(personID))])
        let names = nameRows.map { r in
            PersonNameRecord(
                id: r.int("NameID"),
                ownerID: personID,
                given: r.string("Given"),
                surname: r.string("Surname"),
                prefix: r.string("Prefix"),
                suffix: r.string("Suffix"),
                nickname: r.string("Nickname"),
                nameType: NameKind(rawValue: r.int("NameType")) ?? .standard,
                dateText: RMDate.format(r.string("Date"), style: s.dateFormat),
                isPrimary: r.bool("IsPrimary"),
                isPrivate: r.bool("IsPrivate"),
                proof: ProofLevel(rawValue: r.int("Proof")) ?? .none,
                note: r.string("Note")
            )
        }
        let facts = try factsFor(ownerType: .person, ownerID: personID, includeShared: true, hidingLiving: hidingLiving, settings: s)
        let parents = try parentLinks(for: personID, primaryFamilyID: p.int("ParentID"), settings: s)
        let spouses = try spouseFamilies(for: personID, settings: s)
        let siblingIDs = try siblingIDs(for: personID)
        let siblings = try siblingIDs.compactMap { try personSummary($0, settings: s) }
        let citations = try citationsFor(ownerType: .person, ownerID: personID)
        let media = try mediaLinks(ownerType: .person, ownerID: personID, dateFormat: s.dateFormat)
        let tasks = try taskLinks(ownerType: .person, ownerID: personID, dateFormat: s.dateFormat)
        let webTags = try webTagsFor(ownerType: .person, ownerID: personID)
        let groups = try groupsForPerson(personID)
        let tags = try tagsFor(ownerType: .person, ownerID: personID)
        let reusableNotes = try reusableNotesFor(ownerType: .person, ownerID: personID)
        let associations = try associationsFor(personID: personID, settings: s)
        let dnaMatches = try dnaMatchesFor(personID: personID, settings: s)
        let health = try healthRecordsFor(personID: personID)
        let relToRoot = (s.rootPersonId > 0 && s.rootPersonId != personID)
            ? (try? AnalysisTools.relationshipSummary(in: self, from: s.rootPersonId, to: personID)) ?? ""
            : (s.rootPersonId == personID ? "Root person" : "")

        let narrative = try lifeStory(facts, settings: s)

        return PersonDetail(
            summary: summary,
            names: names,
            facts: facts,
            parents: parents,
            spouses: spouses,
            siblings: siblings,
            citations: citations,
            media: media,
            tasks: tasks,
            webTags: webTags,
            groups: groups,
            tags: tags,
            reusableNotes: reusableNotes,
            associations: associations,
            dnaMatches: dnaMatches,
            healthRecords: health,
            note: p.string("Note"),
            proof: ProofLevel(rawValue: p.int("Proof")) ?? .none,
            relationshipToRoot: relToRoot,
            narrativeSummary: narrative
        )
    }

    // MARK: - Families & Relationships

    public func parentLinks(for personID: Int, primaryFamilyID: Int? = nil, settings s: DzindeSettings? = nil) throws -> [ParentFamilyLink] {
        let cfg = try s ?? settings()
        let pFam = try primaryFamilyID ?? (connection.queryOne("SELECT ParentID FROM PersonTable WHERE PersonID=?;", [.int(Int64(personID))])?.int("ParentID") ?? 0)
        let rows = try connection.query(
            """
            SELECT c.*, f.FatherID, f.MotherID
            FROM ChildTable c
            JOIN FamilyTable f ON f.FamilyID = c.FamilyID
            WHERE c.ChildID = ?
            ORDER BY (c.FamilyID = ?) DESC, c.RecID;
            """,
            [.int(Int64(personID)), .int(Int64(pFam))]
        )
        return try rows.map { r in
            let fid = r.int("FamilyID")
            let fatherID = r.int("FatherID")
            let motherID = r.int("MotherID")
            return ParentFamilyLink(
                familyID: fid,
                father: fatherID > 0 ? try personSummary(fatherID, settings: cfg) : nil,
                mother: motherID > 0 ? try personSummary(motherID, settings: cfg) : nil,
                relFather: ChildRelationship(rawValue: r.int("RelFather")) ?? .birth,
                relMother: ChildRelationship(rawValue: r.int("RelMother")) ?? .birth,
                isPrimary: fid == pFam || rows.count == 1
            )
        }
    }

    public func primaryParentIDs(for personID: Int) throws -> (father: Int, mother: Int, family: Int) {
        let pFam = try connection.queryOne("SELECT ParentID FROM PersonTable WHERE PersonID=?;", [.int(Int64(personID))])?.int("ParentID") ?? 0
        if pFam > 0, let f = try connection.queryOne("SELECT FatherID, MotherID FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(pFam))]) {
            return (f.int("FatherID"), f.int("MotherID"), pFam)
        }
        if let first = try connection.queryOne(
            "SELECT c.FamilyID, f.FatherID, f.MotherID FROM ChildTable c JOIN FamilyTable f ON f.FamilyID=c.FamilyID WHERE c.ChildID=? ORDER BY c.RecID LIMIT 1;",
            [.int(Int64(personID))]
        ) {
            return (first.int("FatherID"), first.int("MotherID"), first.int("FamilyID"))
        }
        return (0, 0, 0)
    }

    public func spouseFamilies(for personID: Int, settings s: DzindeSettings? = nil) throws -> [FamilyDetail] {
        let cfg = try s ?? settings()
        let rows = try connection.query("SELECT * FROM FamilyTable WHERE FatherID=? OR MotherID=?;", [.int(Int64(personID)), .int(Int64(personID))])
        let sorted = rows.sorted { a, b in
            let oa = a.int("FatherID") == personID ? a.int("HusbOrder") : a.int("WifeOrder")
            let ob = b.int("FatherID") == personID ? b.int("HusbOrder") : b.int("WifeOrder")
            if oa != ob { return oa < ob }
            return a.int("FamilyID") < b.int("FamilyID")
        }
        return try sorted.map { r in
            let fid = r.int("FamilyID")
            let fatherID = r.int("FatherID")
            let motherID = r.int("MotherID")
            let spouseID = fatherID == personID ? motherID : fatherID
            let mar = try firstEvent(ownerType: 1, ownerID: fid, types: [300])
            let children = try childMembers(for: fid, settings: cfg)
            let facts = try factsFor(ownerType: .family, ownerID: fid, includeShared: false, settings: cfg)
            return FamilyDetail(
                id: fid,
                father: fatherID > 0 ? try personSummary(fatherID, settings: cfg) : nil,
                mother: motherID > 0 ? try personSummary(motherID, settings: cfg) : nil,
                spouse: spouseID > 0 ? try personSummary(spouseID, settings: cfg) : nil,
                marriage: try mar.map { try factBrief($0, dateFormat: cfg.dateFormat) },
                children: children,
                facts: facts,
                isPrivate: r.bool("IsPrivate"),
                proof: ProofLevel(rawValue: r.int("Proof")) ?? .none,
                note: r.string("Note")
            )
        }
    }

    public func childMembers(for familyID: Int, settings s: DzindeSettings? = nil) throws -> [ChildMember] {
        let cfg = try s ?? settings()
        let rows = try connection.query(
            "SELECT ChildID, RelFather, RelMother FROM ChildTable WHERE FamilyID=? ORDER BY ChildOrder, RecID;",
            [.int(Int64(familyID))]
        )
        var out: [ChildMember] = []
        for r in rows {
            let cid = r.int("ChildID")
            guard let ps = try personSummary(cid, settings: cfg) else { continue }
            let sc = try connection.scalarInt("SELECT COUNT(*) FROM FamilyTable WHERE FatherID=? OR MotherID=?;", [.int(Int64(cid)), .int(Int64(cid))])
            out.append(ChildMember(
                person: ps,
                relFather: ChildRelationship(rawValue: r.int("RelFather")) ?? .birth,
                relMother: ChildRelationship(rawValue: r.int("RelMother")) ?? .birth,
                spouseCount: sc
            ))
        }
        return out
    }

    public func childIDs(for familyID: Int) throws -> [Int] {
        try connection.query("SELECT ChildID FROM ChildTable WHERE FamilyID=? ORDER BY ChildOrder, RecID;", [.int(Int64(familyID))])
            .map { $0.int("ChildID") }
    }

    public func siblingIDs(for personID: Int) throws -> [Int] {
        let fams = try connection.query("SELECT FamilyID FROM ChildTable WHERE ChildID=?;", [.int(Int64(personID))]).map { $0.int("FamilyID") }
        var seen = Set<Int>([personID])
        var out: [Int] = []
        for fid in fams {
            for cid in try childIDs(for: fid) where seen.insert(cid).inserted {
                out.append(cid)
            }
        }
        return out
    }

    @discardableResult
    public func addFamily(fatherID: Int = 0, motherID: Int = 0) throws -> Int {
        let fid = try connection.transaction { () -> Int in
            let id = Int(try connection.insert(into: "FamilyTable", values: [
                "FatherID": .int(Int64(fatherID)),
                "MotherID": .int(Int64(motherID)),
                "ChildID": .int(0),
                "HusbOrder": .int(0),
                "WifeOrder": .int(0),
                "IsPrivate": .int(0),
                "Proof": .int(0),
                "SpouseLabel": .int(0),
                "FatherLabel": .int(0),
                "MotherLabel": .int(0),
                "SpouseLabelStr": .text(""),
                "FatherLabelStr": .text(""),
                "MotherLabelStr": .text(""),
                "Note": .text("")
            ]))
            if fatherID > 0 {
                let n = try connection.scalarInt("SELECT COUNT(*) FROM FamilyTable WHERE FatherID=? OR MotherID=?;", [.int(Int64(fatherID)), .int(Int64(fatherID))])
                try connection.run("UPDATE FamilyTable SET HusbOrder=? WHERE FamilyID=?;", [.int(Int64(n)), .int(Int64(id))])
                try connection.run("UPDATE PersonTable SET SpouseID=? WHERE PersonID=? AND SpouseID=0;", [.int(Int64(id)), .int(Int64(fatherID))])
            }
            if motherID > 0 {
                let n = try connection.scalarInt("SELECT COUNT(*) FROM FamilyTable WHERE FatherID=? OR MotherID=?;", [.int(Int64(motherID)), .int(Int64(motherID))])
                try connection.run("UPDATE FamilyTable SET WifeOrder=? WHERE FamilyID=?;", [.int(Int64(n)), .int(Int64(id))])
                try connection.run("UPDATE PersonTable SET SpouseID=? WHERE PersonID=? AND SpouseID=0;", [.int(Int64(id)), .int(Int64(motherID))])
            }
            return id
        }
        logSyncChange(entityType: "family", localID: fid, operation: "create", summary: "Created family #\(fid)")
        return fid
    }

    @discardableResult
    public func linkSpouse(personID: Int, spouseID: Int) throws -> Int {
        guard personID != spouseID else { throw DzindeError.invalidOperation("Choose someone else: a person can't be their own spouse.") }
        if let existing = try connection.queryOne(
            "SELECT FamilyID FROM FamilyTable WHERE (FatherID=? AND MotherID=?) OR (FatherID=? AND MotherID=?);",
            [.int(Int64(personID)), .int(Int64(spouseID)), .int(Int64(spouseID)), .int(Int64(personID))]
        ) {
            return existing.int("FamilyID")
        }
        let sex = try connection.queryOne("SELECT Sex FROM PersonTable WHERE PersonID=?;", [.int(Int64(personID))])?.int("Sex") ?? 2
        let isFemale = sex == 1
        let singleSQL = isFemale
            ? "SELECT FamilyID FROM FamilyTable WHERE MotherID=? AND FatherID=0 LIMIT 1;"
            : "SELECT FamilyID FROM FamilyTable WHERE FatherID=? AND MotherID=0 LIMIT 1;"
        if let single = try connection.queryOne(singleSQL, [.int(Int64(personID))]) {
            let fid = single.int("FamilyID")
            let col = isFemale ? "FatherID" : "MotherID"
            try connection.run("UPDATE FamilyTable SET \(col)=? WHERE FamilyID=?;", [.int(Int64(spouseID)), .int(Int64(fid))])
            try connection.run("UPDATE PersonTable SET SpouseID=? WHERE PersonID=? AND SpouseID=0;", [.int(Int64(fid)), .int(Int64(spouseID))])
            logSyncChange(entityType: "family", localID: fid, operation: "update", summary: "Linked spouse to family #\(fid)")
            return fid
        }
        return isFemale ? try addFamily(fatherID: spouseID, motherID: personID) : try addFamily(fatherID: personID, motherID: spouseID)
    }

    public func linkChild(familyID: Int, childID: Int, relFather: ChildRelationship = .birth, relMother: ChildRelationship = .birth, isPrivate: Bool = false) throws {
        try connection.transaction {
            if try connection.queryOne("SELECT 1 FROM ChildTable WHERE FamilyID=? AND ChildID=?;", [.int(Int64(familyID)), .int(Int64(childID))]) != nil {
                return
            }
            let order = (try connection.scalarInt("SELECT COALESCE(MAX(ChildOrder),0) FROM ChildTable WHERE FamilyID=?;", [.int(Int64(familyID))])) + 1
            try connection.insert(into: "ChildTable", values: [
                "ChildID": .int(Int64(childID)),
                "FamilyID": .int(Int64(familyID)),
                "RelFather": .int(Int64(relFather.rawValue)),
                "RelMother": .int(Int64(relMother.rawValue)),
                "ChildOrder": .int(Int64(order)),
                "IsPrivate": .int(isPrivate ? 1 : 0),
                "ProofFather": .int(0),
                "ProofMother": .int(0),
                "Note": .text("")
            ])
            try connection.run("UPDATE PersonTable SET ParentID=? WHERE PersonID=? AND ParentID=0;", [.int(Int64(familyID)), .int(Int64(childID))])
        }
        logSyncChange(entityType: "family", localID: familyID, operation: "update", summary: "Added child #\(childID) to family #\(familyID)")
    }

    /// Nobody can be their own ancestor. Imports skip this so that a flawed file still opens; Possible Problems reports it.
    private func checkCanBeParent(_ parentID: Int, of childID: Int) throws {
        let loops = try connection.queryOne("""
            WITH RECURSIVE anc(id) AS (
              SELECT ?
              UNION
              SELECT p.id FROM anc JOIN ChildTable c ON c.ChildID=anc.id
              JOIN (SELECT FamilyID, FatherID AS id FROM FamilyTable UNION ALL SELECT FamilyID, MotherID FROM FamilyTable) p
                ON p.FamilyID=c.FamilyID WHERE p.id>0)
            SELECT 1 FROM anc WHERE id=?;
            """, [.int(Int64(parentID)), .int(Int64(childID))]) != nil
        if loops {
            throw DzindeError.invalidOperation("\(try personName(parentID)) can't be a parent of \(try personName(childID)): they are the same person or a descendant.")
        }
    }

    @discardableResult
    public func linkParent(of childID: Int, parentID: Int, asFather: Bool) throws -> Int {
        try checkCanBeParent(parentID, of: childID)
        let (_, _, existingFam) = try primaryParentIDs(for: childID)
        var targetFam = existingFam
        if targetFam > 0 {
            let col = asFather ? "FatherID" : "MotherID"
            let current = try connection.scalarInt("SELECT \(col) FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(targetFam))])
            if current == 0 {
                try connection.run("UPDATE FamilyTable SET \(col)=? WHERE FamilyID=?;", [.int(Int64(parentID)), .int(Int64(targetFam))])
                try connection.run("UPDATE PersonTable SET SpouseID=? WHERE PersonID=? AND SpouseID=0;", [.int(Int64(targetFam)), .int(Int64(parentID))])
                logSyncChange(entityType: "family", localID: targetFam, operation: "update", summary: "Linked parent #\(parentID) to family #\(targetFam)")
                return targetFam
            } else {
                targetFam = 0
            }
        }
        let fid = asFather ? try addFamily(fatherID: parentID, motherID: 0) : try addFamily(fatherID: 0, motherID: parentID)
        try linkChild(familyID: fid, childID: childID)
        return fid
    }

    /// `familyID` 0 means the other parent isn't known: the child joins this parent alone, never a partner picked by guesswork.
    @discardableResult
    public func addChildToPerson(parentID: Int, childID: Int, familyID: Int = 0, relFather: ChildRelationship = .birth, relMother: ChildRelationship = .birth) throws -> Int {
        try checkCanBeParent(parentID, of: childID)
        var fid = familyID
        if fid == 0 {
            let fams = try connection.query("SELECT FamilyID FROM FamilyTable WHERE (FatherID=? AND MotherID=0) OR (MotherID=? AND FatherID=0) ORDER BY FamilyID LIMIT 1;", [.int(Int64(parentID)), .int(Int64(parentID))])
            if let existing = fams.first {
                fid = existing.int("FamilyID")
            } else {
                let sex = try connection.queryOne("SELECT Sex FROM PersonTable WHERE PersonID=?;", [.int(Int64(parentID))])?.int("Sex") ?? 2
                fid = sex == 1 ? try addFamily(fatherID: 0, motherID: parentID) : try addFamily(fatherID: parentID, motherID: 0)
            }
        }
        try linkChild(familyID: fid, childID: childID, relFather: relFather, relMother: relMother)
        return fid
    }

    public func unlinkChild(familyID: Int, childID: Int) throws {
        try connection.transaction {
            try connection.run("DELETE FROM ChildTable WHERE FamilyID=? AND ChildID=?;", [.int(Int64(familyID)), .int(Int64(childID))])
            try pruneFamily(familyID)
            try fixPersonFamilyPointers()
        }
        logSyncChange(entityType: "family", localID: familyID, operation: "update", summary: "Unlinked child #\(childID)")
    }

    public func unlinkSpouse(familyID: Int, personID: Int) throws {
        guard let f = try connection.queryOne("SELECT FatherID, MotherID FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(familyID))]) else { return }
        let col = f.int("FatherID") == personID ? "FatherID" : "MotherID"
        try connection.transaction {
            try connection.run("UPDATE FamilyTable SET \(col)=0 WHERE FamilyID=?;", [.int(Int64(familyID))])
            try pruneFamily(familyID)
            try fixPersonFamilyPointers()
        }
        logSyncChange(entityType: "family", localID: familyID, operation: "update", summary: "Unlinked spouse #\(personID)")
    }

    public func swapCouple(familyID: Int) throws {
        try connection.run(
            "UPDATE FamilyTable SET FatherID=MotherID, MotherID=FatherID, HusbOrder=WifeOrder, WifeOrder=HusbOrder WHERE FamilyID=?;",
            [.int(Int64(familyID))]
        )
        logSyncChange(entityType: "family", localID: familyID, operation: "update", summary: "Swapped couple in family #\(familyID)")
    }

    public func deleteFamily(_ familyID: Int) throws {
        try connection.transaction {
            let evs = try connection.query("SELECT EventID FROM EventTable WHERE OwnerType=1 AND OwnerID=?;", [.int(Int64(familyID))])
            for e in evs { try deleteEventInternal(e.int("EventID")) }
            try deleteOwnerLinks(ownerType: OwnerType.family.rawValue, ownerID: familyID)
            try connection.run("DELETE FROM ChildTable WHERE FamilyID=?;", [.int(Int64(familyID))])
            try connection.run("DELETE FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(familyID))])
            try fixPersonFamilyPointers()
        }
        logSyncChange(entityType: "family", localID: familyID, operation: "delete", summary: "Deleted family #\(familyID)")
    }

    private func pruneFamily(_ familyID: Int) throws {
        guard let f = try connection.queryOne("SELECT FatherID, MotherID FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(familyID))]) else { return }
        let kids = try connection.scalarInt("SELECT COUNT(*) FROM ChildTable WHERE FamilyID=?;", [.int(Int64(familyID))])
        if f.int("FatherID") == 0 && f.int("MotherID") == 0 && kids == 0 {
            try deleteFamily(familyID)
        } else {
            try fixPersonFamilyPointers()
        }
    }

    func fixPersonFamilyPointers() throws {
        try connection.execute("""
        UPDATE PersonTable SET ParentID=COALESCE((SELECT FamilyID FROM ChildTable
          WHERE ChildID=PersonTable.PersonID ORDER BY RecID LIMIT 1), 0)
        WHERE ParentID NOT IN (SELECT FamilyID FROM ChildTable WHERE ChildID=PersonTable.PersonID);
        UPDATE PersonTable SET SpouseID=COALESCE((SELECT FamilyID FROM FamilyTable
          WHERE FatherID=PersonTable.PersonID OR MotherID=PersonTable.PersonID ORDER BY FamilyID LIMIT 1), 0)
        WHERE SpouseID NOT IN (SELECT FamilyID FROM FamilyTable
          WHERE FatherID=PersonTable.PersonID OR MotherID=PersonTable.PersonID);
        """)
    }

    // MARK: - Facts & Sentences

    public func factTypes() throws -> [FactTypeRecord] {
        try connection.query("SELECT * FROM FactTypeTable ORDER BY OwnerType, Name COLLATE RMNOCASE;").map { r in
            FactTypeRecord(
                id: r.int("FactTypeID"),
                ownerType: r.int("OwnerType"),
                name: r.string("Name"),
                abbrev: r.string("Abbrev"),
                gedcomTag: r.string("GedcomTag"),
                useValue: r.bool("UseValue"),
                useDate: r.bool("UseDate"),
                usePlace: r.bool("UsePlace"),
                sentence: r.string("Sentence")
            )
        }
    }

    public func firstEvent(ownerType: Int, ownerID: Int, types: [Int]) throws -> SQLiteRow? {
        guard !types.isEmpty else { return nil }
        let placeholders = Array(repeating: "?", count: types.count).joined(separator: ",")
        var params: [SQLiteValue] = [.int(Int64(ownerType)), .int(Int64(ownerID))]
        params.append(contentsOf: types.map { .int(Int64($0)) })
        let rows = try connection.query(
            "SELECT * FROM EventTable WHERE OwnerType=? AND OwnerID=? AND EventType IN (\(placeholders)) ORDER BY IsPrimary DESC, SortDate;",
            params
        )
        for preferred in types {
            if let hit = rows.first(where: { $0.int("EventType") == preferred }) {
                return hit
            }
        }
        return nil
    }

    public func factBrief(_ row: SQLiteRow, dateFormat: String) throws -> FactBrief {
        FactBrief(
            id: row.int("EventID"),
            type: row.int("EventType"),
            date: RMDate.format(row.string("Date"), style: dateFormat),
            place: try placeName(row.int("PlaceID"))
        )
    }

    @discardableResult
    public func addFact(
        ownerType: OwnerType,
        ownerID: Int,
        factTypeID: Int,
        date: String = "",
        place: String = "",
        placeDetails: String = "",
        description: String = "",
        note: String = "",
        isPrivate: Bool = false,
        proof: ProofLevel = .none,
        sentence: String = ""
    ) throws -> Int {
        let placeID = try getOrCreatePlace(place)
        let siteID = (!placeDetails.trimmingCharacters(in: .whitespaces).isEmpty && placeID > 0)
            ? try getOrCreatePlace(placeDetails, placeType: 2, masterID: placeID)
            : 0
        let enc = RMDate.encode(date)
        let existingCount = try connection.scalarInt(
            "SELECT COUNT(*) FROM EventTable WHERE OwnerType=? AND OwnerID=? AND EventType=?;",
            [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID)), .int(Int64(factTypeID))]
        )
        let eid = Int(try connection.insert(into: "EventTable", values: [
            "EventType": .int(Int64(factTypeID)),
            "OwnerType": .int(Int64(ownerType.rawValue)),
            "OwnerID": .int(Int64(ownerID)),
            "FamilyID": .int(0),
            "PlaceID": .int(Int64(placeID)),
            "SiteID": .int(Int64(siteID)),
            "Date": .text(enc),
            "SortDate": .int(RMDate.sortDate(enc)),
            "IsPrimary": .int(existingCount == 0 ? 1 : 0),
            "IsPrivate": .int(isPrivate ? 1 : 0),
            "Proof": .int(Int64(proof.rawValue)),
            "Status": .int(0),
            "Sentence": .text(sentence),
            "Details": .text(description),
            "Note": .text(note)
        ]))
        if ownerType == .person {
            try refreshNameYears(for: ownerID)
        }
        logSyncChange(entityType: "event", localID: eid, operation: "create", summary: "Added fact #\(eid)")
        return eid
    }

    public func updateFact(
        _ eventID: Int,
        factTypeID: Int? = nil,
        date: String? = nil,
        place: String? = nil,
        placeDetails: String? = nil,
        description: String? = nil,
        note: String? = nil,
        sentence: String? = nil,
        isPrivate: Bool? = nil,
        proof: ProofLevel? = nil,
        isPrimary: Bool? = nil
    ) throws {
        guard let existing = try connection.queryOne("SELECT * FROM EventTable WHERE EventID=?;", [.int(Int64(eventID))]) else {
            throw DzindeError.recordNotFound("Fact #\(eventID) not found")
        }
        var vals: [String: SQLiteValue] = [:]
        if let factTypeID { vals["EventType"] = .int(Int64(factTypeID)) }
        if let date {
            let enc = RMDate.encode(date)
            vals["Date"] = .text(enc)
            vals["SortDate"] = .int(RMDate.sortDate(enc))
        }
        var resolvedPlaceID = existing.int("PlaceID")
        if let place {
            resolvedPlaceID = try getOrCreatePlace(place)
            vals["PlaceID"] = .int(Int64(resolvedPlaceID))
        }
        if let placeDetails {
            let siteID = (!placeDetails.trimmingCharacters(in: .whitespaces).isEmpty && resolvedPlaceID > 0)
                ? try getOrCreatePlace(placeDetails, placeType: 2, masterID: resolvedPlaceID)
                : 0
            vals["SiteID"] = .int(Int64(siteID))
        }
        if let description { vals["Details"] = .text(description) }
        if let note { vals["Note"] = .text(note) }
        if let sentence { vals["Sentence"] = .text(sentence) }
        if let isPrivate { vals["IsPrivate"] = .int(isPrivate ? 1 : 0) }
        if let proof { vals["Proof"] = .int(Int64(proof.rawValue)) }
        if let isPrimary { vals["IsPrimary"] = .int(isPrimary ? 1 : 0) }

        try connection.transaction {
            try connection.update(table: "EventTable", primaryKey: "EventID", id: Int64(eventID), values: vals)
            if isPrimary == true {
                let ft = factTypeID ?? existing.int("EventType")
                try connection.run(
                    "UPDATE EventTable SET IsPrimary=0 WHERE OwnerType=? AND OwnerID=? AND EventType=? AND EventID<>?;",
                    [.int(Int64(existing.int("OwnerType"))), .int(Int64(existing.int("OwnerID"))), .int(Int64(ft)), .int(Int64(eventID))]
                )
            }
            if existing.int("OwnerType") == 0 {
                try refreshNameYears(for: existing.int("OwnerID"))
            }
        }
        logSyncChange(entityType: "event", localID: eventID, operation: "update", summary: "Updated fact #\(eventID)")
    }

    public func deleteFact(_ eventID: Int) throws {
        let existing = try connection.queryOne("SELECT OwnerType, OwnerID FROM EventTable WHERE EventID=?;", [.int(Int64(eventID))])
        try connection.transaction {
            try deleteEventInternal(eventID)
            if let existing, existing.int("OwnerType") == 0 {
                try refreshNameYears(for: existing.int("OwnerID"))
            }
        }
        logSyncChange(entityType: "event", localID: eventID, operation: "delete", summary: "Deleted fact #\(eventID)")
    }

    private func deleteEventInternal(_ eventID: Int) throws {
        try deleteOwnerLinks(ownerType: OwnerType.event.rawValue, ownerID: eventID)
        try connection.run("DELETE FROM WitnessTable WHERE EventID=?;", [.int(Int64(eventID))])
        try connection.run("DELETE FROM EventTable WHERE EventID=?;", [.int(Int64(eventID))])
    }

    public func factsFor(ownerType: OwnerType, ownerID: Int, includeShared: Bool = true, hidingLiving: Bool = false, settings s: DzindeSettings? = nil) throws -> [FactRecord] {
        let cfg = try s ?? settings()
        let ftRows = try connection.query("SELECT * FROM FactTypeTable;")
        var ftMap: [Int: SQLiteRow] = [:]
        for r in ftRows { ftMap[r.int("FactTypeID")] = r }

        var results: [FactRecord] = []
        let owned = try connection.query(
            "SELECT * FROM EventTable WHERE OwnerType=? AND OwnerID=? ORDER BY SortDate, EventID;",
            [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))]
        )
        for e in owned {
            results.append(try makeFactRecord(e, ftMap: ftMap, settings: cfg, shared: nil))
        }
        if ownerType == .person && includeShared {
            let sharedRows = try connection.query(
                """
                SELECT w.WitnessID, w.Role, e.*
                FROM WitnessTable w
                JOIN EventTable e ON e.EventID = w.EventID
                WHERE w.PersonID = ? AND NOT (? AND EXISTS (
                    SELECT 1 FROM PersonTable p WHERE p.Living <> 0 AND (
                        (e.OwnerType = 0 AND p.PersonID = e.OwnerID) OR
                        (e.OwnerType = 1 AND EXISTS (SELECT 1 FROM FamilyTable f WHERE f.FamilyID = e.OwnerID AND p.PersonID IN (f.FatherID, f.MotherID))))))
                ORDER BY e.SortDate;
                """,
                [.int(Int64(ownerID)), .int(hidingLiving ? 1 : 0)]
            )
            for w in sharedRows {
                let roleName = try roleTitle(w.int("Role"))
                let principalID = w.int("OwnerType") == 0 ? w.int("OwnerID") : 0
                let principalName = try eventOwnerLabel(ownerType: w.int("OwnerType"), ownerID: w.int("OwnerID"))
                let info = SharedFactInfo(witnessID: w.int("WitnessID"), role: roleName, principalName: principalName, principalID: principalID)
                results.append(try makeFactRecord(w, ftMap: ftMap, settings: cfg, shared: info))
            }
        }
        results.sort { a, b in
            if a.sortDate != b.sortDate { return a.sortDate < b.sortDate }
            return a.id < b.id
        }
        return results
    }

    private func makeFactRecord(_ e: SQLiteRow, ftMap: [Int: SQLiteRow], settings s: DzindeSettings, shared: SharedFactInfo?) throws -> FactRecord {
        let eid = e.int("EventID")
        let typeID = e.int("EventType")
        let ft = ftMap[typeID]
        let typeName = ft?.string("Name") ?? "Fact \(typeID)"
        let cites = try connection.scalarInt("SELECT COUNT(*) FROM CitationLinkTable WHERE OwnerType=2 AND OwnerID=?;", [.int(Int64(eid))])
        let media = try connection.scalarInt("SELECT COUNT(*) FROM MediaLinkTable WHERE OwnerType=2 AND OwnerID=?;", [.int(Int64(eid))])
        let wits = try connection.scalarInt("SELECT COUNT(*) FROM WitnessTable WHERE EventID=?;", [.int(Int64(eid))])
        let tmpl = e.string("Sentence").nilIfEmpty ?? ft?.string("Sentence").nilIfEmpty ?? "[person]< [Desc]>< [Date]>< [Place]>."
        let rendered = try renderSentence(template: tmpl, eventRow: e, settings: s)
        return FactRecord(
            id: eid,
            typeID: typeID,
            typeName: typeName,
            ownerType: e.int("OwnerType"),
            ownerID: e.int("OwnerID"),
            dateText: RMDate.format(e.string("Date"), style: s.dateFormat),
            dateRaw: e.string("Date"),
            sortDate: e.int64("SortDate", default: RMDate.emptySort),
            placeID: e.int("PlaceID"),
            place: try placeName(e.int("PlaceID")),
            placeDetails: try placeName(e.int("SiteID")),
            description: e.string("Details"),
            note: e.string("Note"),
            sentence: e.string("Sentence"),
            renderedSentence: rendered,
            isPrimary: e.bool("IsPrimary"),
            isPrivate: e.bool("IsPrivate"),
            proof: ProofLevel(rawValue: e.int("Proof")) ?? .none,
            citationCount: cites,
            mediaCount: media,
            witnessCount: wits,
            shared: shared
        )
    }

    /// The first sentence names the person; later ones say he, she or they. Undated facts come before the death.
    private func lifeStory(_ facts: [FactRecord], settings s: DzindeSettings) throws -> String {
        let told = facts.prefix(8)
        let ending = told.filter { [2, 4, 5].contains($0.typeID) }.sorted { $0.typeID < $1.typeID } // death, then burial or cremation, even if only the year is known
        var sentences: [String] = []
        for fact in told.filter({ f in !ending.contains(f) }) + ending {
            var text = fact.renderedSentence
            if !sentences.isEmpty, fact.shared == nil, let e = try connection.queryOne("SELECT * FROM EventTable WHERE EventID=?;", [.int(Int64(fact.id))]) {
                let own = e.string("Sentence")
                let template = own.isEmpty ? try connection.queryOne("SELECT Sentence FROM FactTypeTable WHERE FactTypeID=?;", [.int(Int64(fact.typeID))])?.string("Sentence") ?? "" : own
                text = try renderSentence(template: template, eventRow: e, settings: s, firstMention: false)
            }
            if !text.isEmpty { sentences.append(text) }
        }
        return sentences.joined(separator: " ")
    }

    public func renderSentence(template: String, eventRow e: SQLiteRow, settings s: DzindeSettings, subjectID: Int? = nil, firstMention: Bool = true, thisPersonID: Int? = nil) throws -> String {
        let ownerType = e.int("OwnerType")
        let ownerID = e.int("OwnerID")
        let fam: SQLiteRow? = ownerType == 1
            ? try connection.queryOne("SELECT FatherID, MotherID FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(ownerID))])
            : nil
        let subj = subjectID ?? (ownerType == 0 ? ownerID : (fam.map { $0.int("FatherID") > 0 ? $0.int("FatherID") : $0.int("MotherID") } ?? 0))

        func personRef(_ pid: Int, mod: String, first: Bool) -> String {
            guard pid > 0 else { return "" }
            let n = try? primaryNameRow(for: pid)
            let pSex = (try? connection.queryOne("SELECT Sex FROM PersonTable WHERE PersonID=?;", [.int(Int64(pid))])?.int("Sex")) ?? 2
            let pronouns: (String, String, String) = pSex == 0 ? ("he", "him", "his") : (pSex == 1 ? ("she", "her", "her") : ("they", "them", "their"))
            switch mod.lowercased() {
            case "hisher": return pronouns.2
            case "heshe": return pronouns.0
            case "himher": return pronouns.1
            case "given": return n?.string("Given") ?? ""
            case "surname": return n?.string("Surname") ?? ""
            case "full": return formatName(n, style: "full")
            case "age":
                if let b = try? firstEvent(ownerType: 0, ownerID: pid, types: [1]) {
                    let a = RMDate.ageText(b.string("Date"), e.string("Date"))
                    return a.isEmpty ? "" : "at the age of \(a)"
                }
                return ""
            default:
                if !first { return pronouns.0.prefix(1).uppercased() + pronouns.0.dropFirst() }
                return formatName(n, style: "given_surname")
            }
        }

        func coupleNameStr(_ f: SQLiteRow) -> String {
            let a = (try? personName(f.int("FatherID"), style: "given_surname", surnameCaps: false)) ?? ""
            let b = (try? personName(f.int("MotherID"), style: "given_surname", surnameCaps: false)) ?? ""
            return [a, b].filter { !$0.isEmpty }.joined(separator: " and ")
        }

        return TemplateEngine.render(template) { name, mod in
            switch name.lowercased() {
            case "#couple":
                // Both need a name to show: one of them may be private and left out of a report.
                guard let fam else { return "" }
                return ["FatherID", "MotherID"].allSatisfy { fam.int($0) > 0 && (try? primaryNameRow(for: fam.int($0))) != nil } ? "1" : ""
            case "person":
                if let fam, mod.isEmpty { return firstMention ? coupleNameStr(fam) : "They" }
                return personRef(subj, mod: mod, first: firstMention)
            case "couple":
                guard let fam else { return personRef(subj, mod: mod, first: firstMention) }
                if mod.lowercased() == "hisher" { return "their" }
                return firstMention ? coupleNameStr(fam) : "They"
            case "spouse":
                guard let fam else { return "" }
                let other = subj == fam.int("FatherID") ? fam.int("MotherID") : fam.int("FatherID")
                return personRef(other, mod: mod, first: true)
            case "thisperson":
                return personRef(thisPersonID ?? 0, mod: mod, first: true)
            case "date":
                let raw = e.string("Date")
                if mod.lowercased() == "year" {
                    let y = RMDate.year(raw)
                    return y != 0 ? String(y) : ""
                }
                if mod.lowercased() == "plain" { return RMDate.format(raw, style: s.dateFormat) }
                return RMDate.sentenceForm(raw, style: s.dateFormat)
            case "place":
                let p = (try? placeName(e.int("PlaceID"))) ?? ""
                guard !p.isEmpty else { return "" }
                if mod.lowercased() == "short" { return p.split(separator: ",").first.map(String.init) ?? p }
                return mod.lowercased() == "plain" ? p : "in " + p
            case "placedetails":
                let p = (try? placeName(e.int("SiteID"))) ?? ""
                return (!p.isEmpty && mod.lowercased() != "plain") ? "at " + p : p
            case "desc", "description":
                let details = e.string("Details")
                // Gramps labels events "Death of Garner, Lewis". That's a title, not part of a sentence.
                if details.contains(" of "), let label = try? connection.queryOne("SELECT Name FROM FactTypeTable WHERE FactTypeID=?;", [.int(Int64(e.int("EventType")))])?.string("Name") {
                    let surname = (try? primaryNameRow(for: subj))?.string("Surname") ?? ""
                    let titled = details.dropFirst("\(label) of ".count).split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
                    if details.hasPrefix("\(label) of "), titled.count == 2, surname.hasPrefix(titled[0]) { return "" }
                }
                return TemplateEngine.applyTextModifier(details, modifier: mod)
            case "age":
                if let b = try? firstEvent(ownerType: 0, ownerID: subj, types: [1]) {
                    return RMDate.ageText(b.string("Date"), e.string("Date"))
                }
                return ""
            default:
                return ""
            }
        }
    }

    public func roleTitle(_ roleID: Int) throws -> String {
        guard roleID > 0 else { return "Witness" }
        return try connection.queryOne("SELECT RoleName FROM RoleTable WHERE RoleID=?;", [.int(Int64(roleID))])?.string("RoleName") ?? "Witness"
    }

    public func eventOwnerLabel(ownerType: Int, ownerID: Int) throws -> String {
        if ownerType == 0 { return try personName(ownerID) }
        if let f = try connection.queryOne("SELECT FatherID, MotherID FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(ownerID))]) {
            let a = try personName(f.int("FatherID"))
            let b = try personName(f.int("MotherID"))
            return [a, b].filter { !$0.isEmpty }.joined(separator: " & ")
        }
        return ""
    }

    public func witnesses(for eventID: Int) throws -> [WitnessRecord] {
        let rows = try connection.query("SELECT * FROM WitnessTable WHERE EventID=? ORDER BY WitnessOrder;", [.int(Int64(eventID))])
        return try rows.map { r in
            let pid = r.int("PersonID")
            let name = pid > 0 ? try personName(pid) : [r.string("Given"), r.string("Surname")].filter { !$0.isEmpty }.joined(separator: " ")
            return WitnessRecord(
                id: r.int("WitnessID"),
                eventID: eventID,
                personID: pid,
                displayName: name,
                roleID: r.int("Role"),
                roleName: try roleTitle(r.int("Role")),
                sentence: r.string("Sentence"),
                note: r.string("Note")
            )
        }
    }

    @discardableResult
    public func addWitness(eventID: Int, personID: Int = 0, roleID: Int = 0, given: String = "", surname: String = "", sentence: String = "", note: String = "") throws -> Int {
        let order = (try connection.scalarInt("SELECT COALESCE(MAX(WitnessOrder),0) FROM WitnessTable WHERE EventID=?;", [.int(Int64(eventID))])) + 1
        return Int(try connection.insert(into: "WitnessTable", values: [
            "EventID": .int(Int64(eventID)),
            "PersonID": .int(Int64(personID)),
            "WitnessOrder": .int(Int64(order)),
            "Role": .int(Int64(roleID)),
            "Sentence": .text(sentence),
            "Note": .text(note),
            "Given": .text(given),
            "Surname": .text(surname),
            "Prefix": .text(""),
            "Suffix": .text("")
        ]))
    }

    // MARK: - Places (RootsMagic + Gramps Hierarchical Historical Places)

    public func placeName(_ placeID: Int) throws -> String {
        guard placeID > 0 else { return "" }
        return try connection.queryOne("SELECT Name FROM PlaceTable WHERE PlaceID=?;", [.int(Int64(placeID))])?.string("Name") ?? ""
    }

    public static func reversePlace(_ name: String) -> String {
        name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.reversed().joined(separator: ", ")
    }

    @discardableResult
    public func getOrCreatePlace(
        _ rawName: String,
        placeType: Int = 0,
        masterID: Int = 0,
        latitude: Double? = nil,
        longitude: Double? = nil,
        parentPlaceID: Int = 0,
        category: String = ""
    ) throws -> Int {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return 0 }
        if let existing = try connection.queryOne(
            "SELECT PlaceID, Latitude, Longitude FROM PlaceTable WHERE Name=? AND PlaceType=? AND MasterID=?;",
            [.text(name), .int(Int64(placeType)), .int(Int64(masterID))]
        ) {
            let pid = existing.int("PlaceID")
            if let lat = latitude, let lon = longitude, existing.int("Latitude") == 0 && existing.int("Longitude") == 0 {
                try updatePlaceCoordinates(pid, latitude: lat, longitude: lon)
            }
            return pid
        }
        let latInt = Int64((latitude ?? 0) * 10_000_000.0)
        let lonInt = Int64((longitude ?? 0) * 10_000_000.0)
        let pid = Int(try connection.insert(into: "PlaceTable", values: [
            "PlaceType": .int(Int64(placeType)),
            "Name": .text(name),
            "Abbrev": .text(""),
            "Normalized": .text(""),
            "Latitude": .int(latInt),
            "Longitude": .int(lonInt),
            "LatLongExact": .int((latitude != nil && longitude != nil) ? 1 : 0),
            "MasterID": .int(Int64(masterID)),
            "Note": .text(""),
            "Reverse": .text(Self.reversePlace(name)),
            "fsID": .int(0),
            "anID": .int(0)
        ]))
        // Auto-infer Gramps hierarchy parent if comma-separated and parentPlaceID == 0
        var resolvedParent = parentPlaceID
        var resolvedCategory = category
        if placeType == 0 && resolvedParent == 0 {
            let parts = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if parts.count > 1 {
                let parentName = parts.dropFirst().joined(separator: ", ")
                resolvedParent = try getOrCreatePlace(parentName, placeType: 0, masterID: 0)
            }
            if resolvedCategory.isEmpty {
                switch parts.count {
                case 1: resolvedCategory = "Country"
                case 2: resolvedCategory = "State / Region"
                case 3: resolvedCategory = "County / City"
                default: resolvedCategory = "Locality"
                }
            }
        }
        if resolvedParent > 0 || !resolvedCategory.isEmpty {
            try upsertPlaceHierarchy(placeID: pid, parentPlaceID: resolvedParent, category: resolvedCategory, historicalNames: [])
        }
        return pid
    }

    public func upsertPlaceHierarchy(placeID: Int, parentPlaceID: Int, category: String, historicalNames: [String]) throws {
        let histJSON: String
        if let d = try? JSONEncoder().encode(historicalNames), let s = String(data: d, encoding: .utf8) {
            histJSON = s
        } else {
            histJSON = "[]"
        }
        try connection.run(
            """
            INSERT INTO DzindePlaceHierarchy (PlaceID, ParentPlaceID, PlaceCategory, HistoricalNamesJSON, StartDate, EndDate, UTCModDate)
            VALUES (?,?,?,?,?,?,?)
            ON CONFLICT(PlaceID) DO UPDATE SET ParentPlaceID=excluded.ParentPlaceID, PlaceCategory=excluded.PlaceCategory,
              HistoricalNamesJSON=excluded.HistoricalNamesJSON, UTCModDate=excluded.UTCModDate;
            """,
            [.int(Int64(placeID)), .int(Int64(parentPlaceID)), .text(category), .text(histJSON), .text(""), .text(""), .double(RMSchema.utcNow())]
        )
    }

    public func updatePlaceCoordinates(_ placeID: Int, latitude: Double, longitude: Double) throws {
        try connection.update(table: "PlaceTable", primaryKey: "PlaceID", id: Int64(placeID), values: [
            "Latitude": .int(Int64(latitude * 10_000_000.0)),
            "Longitude": .int(Int64(longitude * 10_000_000.0)),
            "LatLongExact": .int(1)
        ])
        logSyncChange(entityType: "place", localID: placeID, operation: "update", summary: "Updated coordinates for place #\(placeID)")
    }

    public func updatePlace(
        _ placeID: Int,
        name: String,
        abbrev: String = "",
        normalized: String = "",
        latitude: Double? = nil,
        longitude: Double? = nil,
        note: String = "",
        parentPlaceID: Int = 0,
        category: String = "",
        historicalNames: [String] = []
    ) throws {
        var vals: [String: SQLiteValue] = [
            "Name": .text(name),
            "Abbrev": .text(abbrev),
            "Normalized": .text(normalized),
            "Reverse": .text(Self.reversePlace(name)),
            "Note": .text(note)
        ]
        if let lat = latitude, let lon = longitude {
            vals["Latitude"] = .int(Int64(lat * 10_000_000.0))
            vals["Longitude"] = .int(Int64(lon * 10_000_000.0))
            vals["LatLongExact"] = .int(lat != 0 || lon != 0 ? 1 : 0)
        }
        try connection.update(table: "PlaceTable", primaryKey: "PlaceID", id: Int64(placeID), values: vals)
        try upsertPlaceHierarchy(placeID: placeID, parentPlaceID: parentPlaceID, category: category, historicalNames: historicalNames)
        logSyncChange(entityType: "place", localID: placeID, operation: "update", summary: "Updated place \(name)")
    }

    public func mergePlaces(keepID: Int, dropID: Int) throws {
        guard keepID != dropID else { return }
        try connection.transaction {
            try connection.run("UPDATE EventTable SET PlaceID=? WHERE PlaceID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try connection.run("UPDATE FANTable SET PlaceID=? WHERE PlaceID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try connection.run("UPDATE PlaceTable SET MasterID=? WHERE MasterID=? AND PlaceType=2;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try connection.run("UPDATE DzindePlaceHierarchy SET ParentPlaceID=? WHERE ParentPlaceID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            for table in ["MediaLinkTable", "CitationLinkTable", "TaskLinkTable"] {
                try connection.run("UPDATE \(table) SET OwnerID=? WHERE OwnerType=5 AND OwnerID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            }
            try connection.run("DELETE FROM DzindePlaceHierarchy WHERE PlaceID=?;", [.int(Int64(dropID))])
            try connection.run("DELETE FROM PlaceTable WHERE PlaceID=?;", [.int(Int64(dropID))])
        }
        logSyncChange(entityType: "place", localID: keepID, operation: "update", summary: "Merged place #\(dropID) into #\(keepID)")
    }

    public func allPlaces(includeDetails: Bool = false) throws -> [PlaceRecord] {
        let sql = """
            SELECT p.*, h.ParentPlaceID, h.PlaceCategory, h.HistoricalNamesJSON, COALESCE(u.Uses, 0) AS UsageCount
            FROM PlaceTable p
            LEFT JOIN DzindePlaceHierarchy h ON h.PlaceID=p.PlaceID
            LEFT JOIN (SELECT ID, COUNT(*) AS Uses
                       FROM (SELECT PlaceID AS ID FROM EventTable UNION ALL SELECT SiteID FROM EventTable WHERE SiteID IS NOT PlaceID)
                       GROUP BY ID) u ON u.ID=p.PlaceID
            \(includeDetails ? "" : "WHERE p.PlaceType=0")
            ORDER BY p.Name COLLATE RMNOCASE;
            """
        return try connection.query(sql).map { r in
            let lat = Double(r.int64("Latitude")) / 10_000_000.0
            let lon = Double(r.int64("Longitude")) / 10_000_000.0
            let histStr = r.string("HistoricalNamesJSON")
            let hist = (histStr.data(using: .utf8).flatMap { try? JSONDecoder().decode([String].self, from: $0) }) ?? []
            return PlaceRecord(
                id: r.int("PlaceID"),
                name: r.string("Name"),
                abbrev: r.string("Abbrev"),
                normalized: r.string("Normalized"),
                reverseName: r.string("Reverse"),
                latitude: lat,
                longitude: lon,
                hasCoordinates: r.int64("Latitude") != 0 || r.int64("Longitude") != 0,
                masterID: r.int("MasterID"),
                placeType: r.int("PlaceType"),
                note: r.string("Note"),
                usageCount: r.int("UsageCount"),
                parentPlaceID: r.int("ParentPlaceID"),
                category: r.string("PlaceCategory"),
                historicalNames: hist
            )
        }
    }

    public func mapPoints(forPersonID personID: Int? = nil) throws -> [MapPlacePoint] {
        let s = try settings()
        let sql: String
        let params: [SQLiteValue]
        if let pid = personID {
            sql = """
            SELECT e.EventID, e.EventType, e.Date, e.SortDate, e.OwnerType, e.OwnerID,
                   p.PlaceID, p.Name AS PlaceName, p.Latitude, p.Longitude, ft.Name AS FactName
            FROM EventTable e
            JOIN PlaceTable p ON p.PlaceID = e.PlaceID
            LEFT JOIN FactTypeTable ft ON ft.FactTypeID = e.EventType
            WHERE (p.Latitude <> 0 OR p.Longitude <> 0)
              AND ((e.OwnerType=0 AND e.OwnerID=?)
                   OR (e.OwnerType=1 AND e.OwnerID IN (SELECT FamilyID FROM FamilyTable WHERE FatherID=? OR MotherID=?)))
            ORDER BY e.SortDate;
            """
            params = [.int(Int64(pid)), .int(Int64(pid)), .int(Int64(pid))]
        } else {
            sql = """
            SELECT e.EventID, e.EventType, e.Date, e.SortDate, e.OwnerType, e.OwnerID,
                   p.PlaceID, p.Name AS PlaceName, p.Latitude, p.Longitude, ft.Name AS FactName
            FROM EventTable e
            JOIN PlaceTable p ON p.PlaceID = e.PlaceID
            LEFT JOIN FactTypeTable ft ON ft.FactTypeID = e.EventType
            WHERE p.Latitude <> 0 OR p.Longitude <> 0
            ORDER BY e.SortDate;
            """
            params = []
        }
        let rows = try connection.query(sql, params)
        var grouped: [Int: (String, Double, Double, [MapPlaceEvent])] = [:]
        for r in rows {
            let plid = r.int("PlaceID")
            let lat = Double(r.int64("Latitude")) / 10_000_000.0
            let lon = Double(r.int64("Longitude")) / 10_000_000.0
            let ownerType = r.int("OwnerType")
            let ownerID = r.int("OwnerID")
            let who = try eventOwnerLabel(ownerType: ownerType, ownerID: ownerID)
            let ev = MapPlaceEvent(
                id: r.int("EventID"),
                factName: r.string("FactName", default: "Event"),
                dateText: RMDate.format(r.string("Date"), style: s.dateFormat),
                sortDate: r.int64("SortDate", default: RMDate.emptySort),
                personID: ownerType == 0 ? ownerID : (personID ?? 0),
                personName: who
            )
            if var entry = grouped[plid] {
                entry.3.append(ev)
                grouped[plid] = entry
            } else {
                grouped[plid] = (r.string("PlaceName"), lat, lon, [ev])
            }
        }
        return grouped.map { id, v in
            MapPlacePoint(placeID: id, name: v.0, latitude: v.1, longitude: v.2, events: v.3)
        }.sorted { $0.name < $1.name }
    }

    // MARK: - Sources, Templates & Citations

    public static func fieldsToXML(_ fields: [String: String]) -> String {
        var out = "<Root><Fields>"
        for key in fields.keys.sorted() {
            let val = TemplateEngine.escapeHTML(fields[key] ?? "")
            let k = TemplateEngine.escapeHTML(key)
            out += "<Field><Name>\(k)</Name><Value>\(val)</Value></Field>"
        }
        out += "</Fields></Root>"
        return out
    }

    public static func xmlToFields(_ raw: String?) -> [String: String] {
        guard let raw, !raw.isEmpty else { return [:] }
        var result: [String: String] = [:]
        let pattern = #"<Field>\s*<Name>(.*?)</Name>\s*<Value>(.*?)</Value>\s*</Field>"#
        guard let rx = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [:] }
        let ns = raw as NSString
        for m in rx.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            let k = unescapeXML(ns.substring(with: m.range(at: 1)))
            let v = unescapeXML(ns.substring(with: m.range(at: 2)))
            if !k.isEmpty { result[k] = v }
        }
        return result
    }

    private static func unescapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
         .replacingOccurrences(of: "&gt;", with: ">")
         .replacingOccurrences(of: "&quot;", with: "\"")
         .replacingOccurrences(of: "&apos;", with: "'")
         .replacingOccurrences(of: "&amp;", with: "&")
    }

    public func allSourceTemplates() throws -> [SourceTemplateRecord] {
        try connection.query("SELECT * FROM SourceTemplateTable ORDER BY Category, Name COLLATE RMNOCASE;").map { r in
            SourceTemplateRecord(
                id: r.int("TemplateID"),
                name: r.string("Name"),
                description: r.string("Description"),
                category: r.string("Category"),
                footnote: r.string("Footnote"),
                shortFootnote: r.string("ShortFootnote"),
                bibliography: r.string("Bibliography")
            )
        }
    }

    public func templateFields(_ templateID: Int) throws -> [SourceFieldDefinition] {
        guard templateID > 0 else {
            return [
                SourceFieldDefinition(name: "Footnote", label: "Footnote", hint: "", isCitationField: false),
                SourceFieldDefinition(name: "ShortFootnote", label: "Short footnote", hint: "", isCitationField: false),
                SourceFieldDefinition(name: "Bibliography", label: "Bibliography", hint: "", isCitationField: false),
                SourceFieldDefinition(name: "Page", label: "Page or detail", hint: "", isCitationField: true)
            ]
        }
        guard let raw = try connection.queryOne("SELECT FieldDefs FROM SourceTemplateTable WHERE TemplateID=?;", [.int(Int64(templateID))])?.string("FieldDefs")
        else { return [] }
        // Regex, like xmlToFields: XMLDocument doesn't exist on iOS, where this library also has to build.
        func tag(_ block: String, _ names: String...) -> String {
            for n in names {
                guard let open = block.range(of: "<\(n)>"),
                      let close = block.range(of: "</\(n)>", range: open.upperBound..<block.endIndex) else { continue }
                let v = Self.unescapeXML(String(block[open.upperBound..<close.lowerBound]))
                if !v.isEmpty { return v }
            }
            return ""
        }
        return raw.components(separatedBy: "<Field>").dropFirst().compactMap { block in
            let name = tag(block, "FieldName", "Name")
            guard !name.isEmpty else { return nil }
            let label = tag(block, "DisplayName", "Display")
            return SourceFieldDefinition(name: name, label: label.isEmpty ? name : label, hint: tag(block, "Hint"),
                                         isCitationField: tag(block, "CitationField", "Detail").lowercased() == "true")
        }
    }

    public func allSources() throws -> [SourceRecord] {
        let rows = try connection.query("""
            SELECT s.*, t.Name AS TemplateName,
                   (SELECT COUNT(*) FROM CitationTable c WHERE c.SourceID=s.SourceID) AS CitCount
            FROM SourceTable s
            LEFT JOIN SourceTemplateTable t ON t.TemplateID=s.TemplateID
            ORDER BY s.Name COLLATE RMNOCASE;
            """)
        return rows.map { r in
            SourceRecord(
                id: r.int("SourceID"),
                name: r.string("Name"),
                refNumber: r.string("RefNumber"),
                actualText: r.string("ActualText"),
                comments: r.string("Comments"),
                isPrivate: r.bool("IsPrivate"),
                templateID: r.int("TemplateID"),
                templateName: r.string("TemplateName", default: "Free-form"),
                fields: Self.xmlToFields(r.string("Fields")),
                citationCount: r.int("CitCount")
            )
        }
    }

    @discardableResult
    public func saveSource(
        sourceID: Int? = nil,
        name: String,
        templateID: Int = 0,
        fields: [String: String] = [:],
        refNumber: String = "",
        actualText: String = "",
        comments: String = "",
        isPrivate: Bool = false
    ) throws -> Int {
        let vals: [String: SQLiteValue] = [
            "Name": .text(name),
            "RefNumber": .text(refNumber),
            "ActualText": .text(actualText),
            "Comments": .text(comments),
            "IsPrivate": .int(isPrivate ? 1 : 0),
            "TemplateID": .int(Int64(templateID)),
            "Fields": .text(Self.fieldsToXML(fields))
        ]
        if let sid = sourceID, sid > 0 {
            try connection.update(table: "SourceTable", primaryKey: "SourceID", id: Int64(sid), values: vals)
            logSyncChange(entityType: "source", localID: sid, operation: "update", summary: "Updated source \(name)")
            return sid
        }
        let sid = Int(try connection.insert(into: "SourceTable", values: vals))
        logSyncChange(entityType: "source", localID: sid, operation: "create", summary: "Added source \(name)")
        return sid
    }

    /// Everything that cites a source, for its "Cited by" list.
    public func citationUses(sourceID: Int) throws -> [CitationUse] {
        try connection.query("""
            SELECT l.LinkID, l.OwnerType, l.OwnerID, c.CitationName,
                   e.OwnerType AS EventOwnerType, e.OwnerID AS EventOwnerID, ft.Name AS FactName
            FROM CitationTable c JOIN CitationLinkTable l ON l.CitationID=c.CitationID
            LEFT JOIN EventTable e ON l.OwnerType=2 AND e.EventID=l.OwnerID
            LEFT JOIN FactTypeTable ft ON ft.FactTypeID=e.EventType
            WHERE c.SourceID=? ORDER BY l.LinkID;
            """, [.int(Int64(sourceID))]).map { r in
            let isEvent = r.int("OwnerType") == OwnerType.event.rawValue
            let ownerType = isEvent ? r.int("EventOwnerType") : r.int("OwnerType")
            let ownerID = isEvent ? r.int("EventOwnerID") : r.int("OwnerID")
            return CitationUse(id: r.int("LinkID"), owner: try eventOwnerLabel(ownerType: ownerType, ownerID: ownerID),
                               fact: r.string("FactName"), detail: r.string("CitationName"),
                               personID: try anyPerson(ownerType: ownerType, ownerID: ownerID))
        }
    }

    /// The person to show for a person- or family-owned record; 0 when there is none.
    public func anyPerson(ownerType: Int, ownerID: Int) throws -> Int {
        if ownerType == OwnerType.person.rawValue { return ownerID }
        guard ownerType == OwnerType.family.rawValue,
              let f = try connection.queryOne("SELECT FatherID, MotherID FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(ownerID))]) else { return 0 }
        return f.int("FatherID") > 0 ? f.int("FatherID") : f.int("MotherID")
    }

    public func deleteSource(_ sourceID: Int) throws {
        try connection.transaction {
            let cits = try connection.query("SELECT CitationID FROM CitationTable WHERE SourceID=?;", [.int(Int64(sourceID))])
            for c in cits {
                let cid = c.int("CitationID")
                try connection.run("DELETE FROM CitationLinkTable WHERE CitationID=?;", [.int(Int64(cid))])
                try deleteOwnerLinks(ownerType: OwnerType.citation.rawValue, ownerID: cid)
            }
            try connection.run("DELETE FROM CitationTable WHERE SourceID=?;", [.int(Int64(sourceID))])
            try deleteOwnerLinks(ownerType: OwnerType.source.rawValue, ownerID: sourceID)
            try connection.run("DELETE FROM SourceTable WHERE SourceID=?;", [.int(Int64(sourceID))])
        }
        logSyncChange(entityType: "source", localID: sourceID, operation: "delete", summary: "Deleted source #\(sourceID)")
    }

    @discardableResult
    public func addCitation(
        sourceID: Int,
        ownerType: OwnerType,
        ownerID: Int,
        citationName: String = "",
        fields: [String: String] = [:],
        quality: String = "~~~",
        comments: String = "",
        actualText: String = "",
        refNumber: String = "",
        isPrivate: Bool = false
    ) throws -> Int {
        let cid = try connection.transaction { () -> Int in
            let id = Int(try connection.insert(into: "CitationTable", values: [
                "SourceID": .int(Int64(sourceID)),
                "Comments": .text(comments),
                "ActualText": .text(actualText),
                "RefNumber": .text(refNumber),
                "Footnote": .text(""),
                "ShortFootnote": .text(""),
                "Bibliography": .text(""),
                "Fields": .text(Self.fieldsToXML(fields)),
                "CitationName": .text(citationName)
            ]))
            try linkCitation(id, ownerType: ownerType, ownerID: ownerID, quality: quality, isPrivate: isPrivate)
            return id
        }
        logSyncChange(entityType: "citation", localID: cid, operation: "create", summary: "Cited source #\(sourceID)")
        return cid
    }

    /// Uses one citation in another place as well.
    func linkCitation(_ citationID: Int, ownerType: OwnerType, ownerID: Int, quality: String, isPrivate: Bool = false) throws {
        let order = (try connection.scalarInt(
            "SELECT COALESCE(MAX(SortOrder),0) FROM CitationLinkTable WHERE OwnerType=? AND OwnerID=?;",
            [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))]
        )) + 1
        try connection.insert(into: "CitationLinkTable", values: [
            "CitationID": .int(Int64(citationID)),
            "OwnerType": .int(Int64(ownerType.rawValue)),
            "OwnerID": .int(Int64(ownerID)),
            "SortOrder": .int(Int64(order)),
            "Quality": .text(quality),
            "IsPrivate": .int(isPrivate ? 1 : 0),
            "Flags": .int(0)
        ])
    }

    public func renderCitation(_ citationID: Int, which: String = "Footnote") throws -> String {
        guard let cit = try connection.queryOne("SELECT * FROM CitationTable WHERE CitationID=?;", [.int(Int64(citationID))]) else { return "" }
        guard let src = try connection.queryOne("SELECT * FROM SourceTable WHERE SourceID=?;", [.int(Int64(cit.int("SourceID")))]) else { return "" }
        var fields = Self.xmlToFields(src.string("Fields"))
        for (k, v) in Self.xmlToFields(cit.string("Fields")) { fields[k] = v }
        let tid = src.int("TemplateID")
        if tid == 0 {
            let base = fields[which] ?? src.string("Name")
            if which == "Bibliography" { return base }
            let page = fields["Page"] ?? cit.string("CitationName")
            let combined = (!page.isEmpty && !base.isEmpty) ? "\(base), \(page)" : (base.isEmpty ? page : base)
            return combined.isEmpty || combined.hasSuffix(".") ? combined : combined + "."
        }
        guard let tmplRow = try connection.queryOne("SELECT * FROM SourceTemplateTable WHERE TemplateID=?;", [.int(Int64(tid))]) else {
            return src.string("Name")
        }
        let tmpl = tmplRow.string(which)
        return TemplateEngine.render(tmpl) { name, mod in
            let v = fields[name] ?? ""
            if v.contains("/") { return TemplateEngine.nameValue(v, modifier: mod) }
            return TemplateEngine.applyTextModifier(v, modifier: mod)
        }
    }

    public func citationsFor(ownerType: OwnerType, ownerID: Int) throws -> [CitationRecord] {
        let rows = try connection.query("""
            SELECT l.LinkID, l.Quality, l.CitationID, c.SourceID, c.CitationName, c.RefNumber, c.Fields, c.Comments, c.ActualText,
                   s.Name AS SourceName
            FROM CitationLinkTable l
            JOIN CitationTable c ON c.CitationID = l.CitationID
            LEFT JOIN SourceTable s ON s.SourceID = c.SourceID
            WHERE l.OwnerType=? AND l.OwnerID=?
            ORDER BY l.SortOrder;
            """, [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))])
        return try rows.map { r in
            let cid = r.int("CitationID")
            let fn = try renderCitation(cid, which: "Footnote")
            return CitationRecord(
                id: cid,
                linkID: r.int("LinkID"),
                sourceID: r.int("SourceID"),
                sourceName: r.string("SourceName", default: "(untitled source)"),
                citationName: r.string("CitationName"),
                refNumber: r.string("RefNumber"),
                quality: r.string("Quality", default: "~~~"),
                footnoteHTML: fn,
                footnotePlain: TemplateEngine.stripHTML(fn),
                fields: Self.xmlToFields(r.string("Fields")),
                comments: r.string("Comments"),
                actualText: r.string("ActualText")
            )
        }
    }

    public func unlinkCitation(linkID: Int) throws {
        try connection.run("DELETE FROM CitationLinkTable WHERE LinkID=?;", [.int(Int64(linkID))])
    }

    // MARK: - Media

    public func allMedia() throws -> [MediaRecord] {
        let s = try settings()
        let rows = try connection.query("SELECT * FROM MultimediaTable ORDER BY Caption COLLATE RMNOCASE, MediaFile COLLATE RMNOCASE;")
        return rows.map { makeMediaRecord($0, linkID: 0, isPrimary: false, dateFormat: s.dateFormat) }
    }

    public func mediaLinks(ownerType: OwnerType, ownerID: Int, dateFormat: String = "dmy") throws -> [MediaRecord] {
        let rows = try connection.query("""
            SELECT l.LinkID, l.IsPrimary, mm.*
            FROM MediaLinkTable l
            JOIN MultimediaTable mm ON mm.MediaID = l.MediaID
            WHERE l.OwnerType=? AND l.OwnerID=?
            ORDER BY l.IsPrimary DESC, l.SortOrder;
            """, [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))])
        return rows.map { makeMediaRecord($0, linkID: $0.int("LinkID"), isPrimary: $0.bool("IsPrimary"), dateFormat: dateFormat) }
    }

    private func makeMediaRecord(_ r: SQLiteRow, linkID: Int, isPrimary: Bool, dateFormat: String) -> MediaRecord {
        let dir = r.string("MediaPath")
        let file = r.string("MediaFile")
        let full = dir.isEmpty ? file : (dir.hasSuffix("/") ? dir + file : dir + "/" + file)
        return MediaRecord(
            id: r.int("MediaID"),
            linkID: linkID,
            mediaType: MediaKind(rawValue: r.int("MediaType")) ?? .image,
            mediaPath: dir,
            mediaFile: file,
            fullPath: full,
            url: r.string("URL"),
            caption: r.string("Caption"),
            refNumber: r.string("RefNumber"),
            dateText: RMDate.format(r.string("Date"), style: dateFormat),
            description: r.string("Description"),
            isPrimary: isPrimary,
            fileExists: !full.isEmpty && FileManager.default.fileExists(atPath: full)
        )
    }

    public func primaryPhotoPath(for personID: Int) throws -> String? {
        guard let r = try connection.queryOne("""
            SELECT mm.MediaPath, mm.MediaFile
            FROM MediaLinkTable l
            JOIN MultimediaTable mm ON mm.MediaID = l.MediaID
            WHERE l.OwnerType=0 AND l.OwnerID=? AND mm.MediaType=1
            ORDER BY l.IsPrimary DESC, l.SortOrder LIMIT 1;
            """, [.int(Int64(personID))]) else { return nil }
        let dir = r.string("MediaPath")
        let file = r.string("MediaFile")
        let full = dir.isEmpty ? file : (dir.hasSuffix("/") ? dir + file : dir + "/" + file)
        return FileManager.default.fileExists(atPath: full) ? full : nil
    }

    @discardableResult
    public func addMedia(filePath: String, caption: String = "", mediaType: MediaKind = .image, date: String = "", description: String = "", linkToOwner: (OwnerType, Int)? = nil, isPrimary: Bool = false) throws -> Int {
        let url = URL(fileURLWithPath: filePath)
        let dir = url.deletingLastPathComponent().path + "/"
        let file = url.lastPathComponent
        let enc = RMDate.encode(date)
        let mid = Int(try connection.insert(into: "MultimediaTable", values: [
            "MediaType": .int(Int64(mediaType.rawValue)),
            "MediaPath": .text(dir),
            "MediaFile": .text(file),
            "URL": .text(""),
            "Caption": .text(caption.isEmpty ? url.deletingPathExtension().lastPathComponent : caption),
            "RefNumber": .text(""),
            "Date": .text(enc),
            "SortDate": .int(RMDate.sortDate(enc)),
            "Description": .text(description)
        ]))
        if let (ot, oid) = linkToOwner {
            try linkMedia(mediaID: mid, ownerType: ot, ownerID: oid, isPrimary: isPrimary)
        }
        logSyncChange(entityType: "media", localID: mid, operation: "create", summary: "Added media \(file)")
        return mid
    }

    public func linkMedia(mediaID: Int, ownerType: OwnerType, ownerID: Int, isPrimary: Bool = false) throws {
        if let existing = try connection.queryOne("SELECT LinkID FROM MediaLinkTable WHERE MediaID=? AND OwnerType=? AND OwnerID=?;",
                                                  [.int(Int64(mediaID)), .int(Int64(ownerType.rawValue)), .int(Int64(ownerID))]) {
            if isPrimary {
                try connection.run("UPDATE MediaLinkTable SET IsPrimary=(LinkID=?) WHERE OwnerType=? AND OwnerID=?;",
                                   [.int(existing.int64("LinkID")), .int(Int64(ownerType.rawValue)), .int(Int64(ownerID))])
            }
            return
        }
        let order = (try connection.scalarInt(
            "SELECT COALESCE(MAX(SortOrder),0) FROM MediaLinkTable WHERE OwnerType=? AND OwnerID=?;",
            [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))]
        )) + 1
        let lid = try connection.insert(into: "MediaLinkTable", values: [
            "MediaID": .int(Int64(mediaID)),
            "OwnerType": .int(Int64(ownerType.rawValue)),
            "OwnerID": .int(Int64(ownerID)),
            "IsPrimary": .int(isPrimary ? 1 : 0),
            "Include1": .int(1), "Include2": .int(1), "Include3": .int(1), "Include4": .int(1),
            "SortOrder": .int(Int64(order)),
            "RectLeft": .int(0), "RectTop": .int(0), "RectRight": .int(0), "RectBottom": .int(0),
            "Comments": .text("")
        ])
        if isPrimary {
            try connection.run(
                "UPDATE MediaLinkTable SET IsPrimary=0 WHERE OwnerType=? AND OwnerID=? AND LinkID<>?;",
                [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID)), .int(lid)]
            )
        }
    }

    public func updateMedia(_ mediaID: Int, caption: String? = nil, filePath: String? = nil) throws {
        var vals: [String: SQLiteValue] = [:]
        if let caption { vals["Caption"] = .text(caption) }
        if let filePath {
            let url = URL(fileURLWithPath: filePath)
            vals["MediaPath"] = .text(url.deletingLastPathComponent().path + "/")
            vals["MediaFile"] = .text(url.lastPathComponent)
        }
        try connection.update(table: "MultimediaTable", primaryKey: "MediaID", id: Int64(mediaID), values: vals)
        logSyncChange(entityType: "media", localID: mediaID, operation: "update", summary: "Updated media #\(mediaID)")
    }

    public func deleteMedia(_ mediaID: Int) throws {
        try connection.transaction {
            try connection.run("DELETE FROM MediaLinkTable WHERE MediaID=?;", [.int(Int64(mediaID))])
            try connection.run("DELETE FROM MultimediaTable WHERE MediaID=?;", [.int(Int64(mediaID))])
        }
        logSyncChange(entityType: "media", localID: mediaID, operation: "delete", summary: "Deleted media #\(mediaID)")
    }

    // MARK: - Tasks, Addresses, Associations, DNA, Health, WebTags

    public func allTasks(kind: TaskKind? = nil) throws -> [TaskRecord] {
        let s = try settings()
        let rows: [SQLiteRow]
        if let kind {
            rows = try connection.query("SELECT * FROM TaskTable WHERE TaskType=? ORDER BY Status, Priority=0, Priority, Name COLLATE RMNOCASE;", [.int(Int64(kind.rawValue))])
        } else {
            rows = try connection.query("SELECT * FROM TaskTable ORDER BY Status, Priority=0, Priority, Name COLLATE RMNOCASE;")
        }
        return try rows.map { r in
            let tid = r.int("TaskID")
            var linked = ""
            if let link = try connection.queryOne("SELECT OwnerType, OwnerID FROM TaskLinkTable WHERE TaskID=? LIMIT 1;", [.int(Int64(tid))]) {
                if link.int("OwnerType") == 0 {
                    linked = try personName(link.int("OwnerID"))
                }
            }
            return TaskRecord(
                id: tid,
                taskType: TaskKind(rawValue: r.int("TaskType")) ?? .todo,
                refNumber: r.string("RefNumber"),
                name: r.string("Name"),
                status: TaskStatus(rawValue: r.int("Status")) ?? .open,
                priority: r.int("Priority"),
                startDate: RMDate.format(r.string("Date1"), style: s.dateFormat),
                editDate: RMDate.format(r.string("Date2"), style: s.dateFormat),
                endDate: RMDate.format(r.string("Date3"), style: s.dateFormat),
                details: r.string("Details"),
                results: r.string("Results"),
                linkedOwnerName: linked
            )
        }
    }

    public func taskLinks(ownerType: OwnerType, ownerID: Int, dateFormat: String = "dmy") throws -> [TaskRecord] {
        let rows = try connection.query("""
            SELECT t.* FROM TaskLinkTable l JOIN TaskTable t ON t.TaskID=l.TaskID
            WHERE l.OwnerType=? AND l.OwnerID=? ORDER BY t.Status, t.Priority;
            """, [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))])
        return rows.map { r in
            TaskRecord(
                id: r.int("TaskID"),
                taskType: TaskKind(rawValue: r.int("TaskType")) ?? .todo,
                refNumber: r.string("RefNumber"),
                name: r.string("Name"),
                status: TaskStatus(rawValue: r.int("Status")) ?? .open,
                priority: r.int("Priority"),
                startDate: RMDate.format(r.string("Date1"), style: dateFormat),
                editDate: RMDate.format(r.string("Date2"), style: dateFormat),
                endDate: RMDate.format(r.string("Date3"), style: dateFormat),
                details: r.string("Details"),
                results: r.string("Results"),
                linkedOwnerName: ""
            )
        }
    }

    @discardableResult
    public func saveTask(
        taskID: Int? = nil,
        name: String,
        kind: TaskKind = .todo,
        status: TaskStatus = .open,
        priority: Int = 4,
        startDate: String = "",
        details: String = "",
        results: String = "",
        linkToOwner: (OwnerType, Int)? = nil
    ) throws -> Int {
        let enc1 = RMDate.encode(startDate)
        var vals: [String: SQLiteValue] = [
            "TaskType": .int(Int64(kind.rawValue)),
            "Name": .text(name),
            "Status": .int(Int64(status.rawValue)),
            "Priority": .int(Int64(priority)),
            "Date1": .text(enc1),
            "SortDate1": .int(RMDate.sortDate(enc1)),
            "Details": .text(details),
            "Results": .text(results)
        ]
        let id: Int
        if let existing = taskID, existing > 0 {
            try connection.update(table: "TaskTable", primaryKey: "TaskID", id: Int64(existing), values: vals)
            id = existing
        } else {
            vals.merge([
                "RefNumber": .text(""), "Filename": .text(""), "Exclude": .int(0),
                "Date2": .text("."), "Date3": .text("."),
                "SortDate2": .int(RMDate.emptySort), "SortDate3": .int(RMDate.emptySort)
            ]) { mine, _ in mine }
            id = Int(try connection.insert(into: "TaskTable", values: vals))
            if let (ot, oid) = linkToOwner {
                try connection.insert(into: "TaskLinkTable", values: [
                    "TaskID": .int(Int64(id)),
                    "OwnerType": .int(Int64(ot.rawValue)),
                    "OwnerID": .int(Int64(oid))
                ])
            }
        }
        logSyncChange(entityType: "task", localID: id, operation: taskID == nil ? "create" : "update", summary: "Task: \(name)")
        return id
    }

    public func setTaskStatus(_ taskID: Int, _ status: TaskStatus) throws {
        try connection.update(table: "TaskTable", primaryKey: "TaskID", id: Int64(taskID), values: ["Status": .int(Int64(status.rawValue))])
        logSyncChange(entityType: "task", localID: taskID, operation: "update", summary: "Task #\(taskID): \(status.label)")
    }

    public func deleteTask(_ taskID: Int) throws {
        try connection.transaction {
            try connection.run("DELETE FROM TaskLinkTable WHERE TaskID=?;", [.int(Int64(taskID))])
            try connection.run("DELETE FROM TaskTable WHERE TaskID=?;", [.int(Int64(taskID))])
        }
        logSyncChange(entityType: "task", localID: taskID, operation: "delete", summary: "Deleted task #\(taskID)")
    }

    public func allAddresses(type: Int? = nil) throws -> [AddressRecord] {
        let rows: [SQLiteRow]
        if let type {
            rows = try connection.query("SELECT * FROM AddressTable WHERE AddressType=? ORDER BY Name COLLATE RMNOCASE;", [.int(Int64(type))])
        } else {
            rows = try connection.query("SELECT * FROM AddressTable ORDER BY AddressType, Name COLLATE RMNOCASE;")
        }
        return rows.map { r in
            AddressRecord(
                id: r.int("AddressID"),
                addressType: r.int("AddressType"),
                name: r.string("Name"),
                street1: r.string("Street1"),
                city: r.string("City"),
                state: r.string("State"),
                zip: r.string("Zip"),
                country: r.string("Country"),
                phone: r.string("Phone1"),
                email: r.string("Email"),
                url: r.string("URL"),
                note: r.string("Note")
            )
        }
    }

    @discardableResult
    public func saveAddress(id: Int? = nil, addressType: Int = 1, name: String, street1: String = "", city: String = "", state: String = "", zip: String = "", country: String = "", phone: String = "", email: String = "", url: String = "", note: String = "") throws -> Int {
        let vals: [String: SQLiteValue] = [
            "AddressType": .int(Int64(addressType)),
            "Name": .text(name),
            "Street1": .text(street1),
            "Street2": .text(""),
            "City": .text(city),
            "State": .text(state),
            "Zip": .text(zip),
            "Country": .text(country),
            "Phone1": .text(phone),
            "Phone2": .text(""),
            "Fax": .text(""),
            "Email": .text(email),
            "URL": .text(url),
            "Latitude": .int(0),
            "Longitude": .int(0),
            "Note": .text(note)
        ]
        if let existing = id, existing > 0 {
            try connection.update(table: "AddressTable", primaryKey: "AddressID", id: Int64(existing), values: vals)
            return existing
        }
        return Int(try connection.insert(into: "AddressTable", values: vals))
    }

    public func webTagsFor(ownerType: OwnerType, ownerID: Int) throws -> [WebTagRecord] {
        try connection.query("SELECT * FROM URLTable WHERE OwnerType=? AND OwnerID=?;", [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))]).map {
            WebTagRecord(id: $0.int("LinkID"), name: $0.string("Name"), url: $0.string("URL"), note: $0.string("Note"))
        }
    }

    @discardableResult
    public func addWebTag(ownerType: OwnerType, ownerID: Int, name: String, url: String, note: String = "") throws -> Int {
        Int(try connection.insert(into: "URLTable", values: [
            "OwnerType": .int(Int64(ownerType.rawValue)),
            "OwnerID": .int(Int64(ownerID)),
            "LinkType": .int(0),
            "Name": .text(name),
            "URL": .text(url),
            "Note": .text(note)
        ]))
    }

    public func associationsFor(personID: Int, settings s: DzindeSettings? = nil) throws -> [AssociationRecord] {
        let cfg = try s ?? settings()
        let rows = try connection.query("""
            SELECT f.*, t.Name AS TypeName, t.Role1, t.Role2
            FROM FANTable f LEFT JOIN FANTypeTable t ON t.FANTypeID=f.FanTypeID
            WHERE f.ID1=? OR f.ID2=?;
            """, [.int(Int64(personID)), .int(Int64(personID))])
        return try rows.map { r in
            let otherID = r.int("ID1") == personID ? r.int("ID2") : r.int("ID1")
            return AssociationRecord(
                id: r.int("FanID"),
                person1ID: r.int("ID1"),
                person2ID: r.int("ID2"),
                otherPerson: try personSummary(otherID, settings: cfg),
                typeID: r.int("FanTypeID"),
                typeName: r.string("TypeName", default: "Association"),
                myRole: r.int("ID1") == personID ? r.string("Role1") : r.string("Role2"),
                theirRole: r.int("ID1") == personID ? r.string("Role2") : r.string("Role1"),
                dateText: RMDate.format(r.string("Date"), style: cfg.dateFormat),
                place: try placeName(r.int("PlaceID")),
                description: r.string("Description"),
                note: r.string("Note")
            )
        }
    }

    public func allAssociations() throws -> [AssociationRecord] {
        let cfg = try settings()
        let rows = try connection.query("""
            SELECT f.*, t.Name AS TypeName, t.Role1, t.Role2
            FROM FANTable f LEFT JOIN FANTypeTable t ON t.FANTypeID=f.FanTypeID;
            """)
        return try rows.map { r in
            AssociationRecord(
                id: r.int("FanID"),
                person1ID: r.int("ID1"),
                person2ID: r.int("ID2"),
                otherPerson: try personSummary(r.int("ID2"), settings: cfg),
                typeID: r.int("FanTypeID"),
                typeName: r.string("TypeName", default: "Association"),
                myRole: r.string("Role1"),
                theirRole: r.string("Role2"),
                dateText: RMDate.format(r.string("Date"), style: cfg.dateFormat),
                place: try placeName(r.int("PlaceID")),
                description: r.string("Description"),
                note: r.string("Note")
            )
        }
    }

    public func dnaMatchesFor(personID: Int, settings s: DzindeSettings? = nil) throws -> [DNAMatchRecord] {
        let cfg = try s ?? settings()
        let rows = try connection.query("SELECT * FROM DNATable WHERE ID1=? OR ID2=? ORDER BY SharedCM DESC;", [.int(Int64(personID)), .int(Int64(personID))])
        return try rows.map { r in
            let otherID = r.int("ID1") == personID ? r.int("ID2") : r.int("ID1")
            let cm = r.double("SharedCM")
            return DNAMatchRecord(
                id: r.int("RecID"),
                person1ID: r.int("ID1"),
                person2ID: r.int("ID2"),
                otherPerson: try personSummary(otherID, settings: cfg),
                provider: r.int("DNAProvider"),
                sharedCM: cm,
                sharedPercent: r.double("SharedPercent"),
                largeSegment: r.double("LargeSeg"),
                sharedSegments: r.int("SharedSegs"),
                dateText: r.string("Date"),
                predictedRelationship: Self.predictDNARelationship(sharedCM: cm),
                knownRelationship: (try? AnalysisTools.relationshipSummary(in: self, from: personID, to: otherID)) ?? "",
                note: r.string("Note")
            )
        }
    }

    public static func predictDNARelationship(sharedCM cm: Double) -> String {
        if cm >= 3300 { return "Parent / Child or Identical Twin" }
        if cm >= 2100 { return "Full Sibling" }
        if cm >= 1300 { return "Grandparent / Aunt / Uncle / Half Sibling" }
        if cm >= 680 { return "1st Cousin / Great-Grandparent" }
        if cm >= 340 { return "1st Cousin 1x Removed / Half 1st Cousin" }
        if cm >= 170 { return "2nd Cousin" }
        if cm >= 70 { return "2nd Cousin 1x Removed / 3rd Cousin" }
        if cm >= 20 { return "3rd–4th Cousin" }
        return cm > 0 ? "Distant Cousin" : ""
    }

    public func healthRecordsFor(personID: Int) throws -> [HealthRecord] {
        try connection.query("SELECT * FROM HealthTable WHERE OwnerID=? ORDER BY RecID;", [.int(Int64(personID))]).map { r in
            let idx = r.int("Condition")
            let name = (0..<Self.healthConditions.count).contains(idx) ? Self.healthConditions[idx] : "Other"
            return HealthRecord(
                id: r.int("RecID"),
                ownerID: personID,
                conditionIndex: idx,
                conditionName: name,
                subCondition: r.string("SubCondition"),
                note: r.string("Note")
            )
        }
    }

    // MARK: - Groups (RootsMagic ID ranges) & Gramps Tags + Reusable Notes

    public func allGroups() throws -> [GroupRecord] {
        let rows = try connection.query("SELECT TagID, TagValue, TagName, Description FROM TagTable WHERE TagType=0 ORDER BY TagName COLLATE RMNOCASE;")
        return try rows.map { r in
            let gid = r.int("TagValue")
            let cnt = try connection.scalarInt("SELECT COUNT(*) FROM GroupTable g JOIN PersonTable p ON p.PersonID BETWEEN g.StartID AND g.EndID WHERE g.GroupID=?;", [.int(Int64(gid))])
            return GroupRecord(id: gid, tagID: r.int("TagID"), name: r.string("TagName"), description: r.string("Description"), memberCount: cnt)
        }
    }

    @discardableResult
    public func createGroup(name: String, description: String = "", members: [Int] = []) throws -> Int {
        let gid = (try connection.scalarInt("SELECT COALESCE(MAX(TagValue),0) FROM TagTable WHERE TagType=0;")) + 1
        try connection.insert(into: "TagTable", values: [
            "TagType": .int(0),
            "TagValue": .int(Int64(gid)),
            "TagName": .text(name),
            "Description": .text(description)
        ])
        if !members.isEmpty {
            try setGroupMembers(groupID: gid, personIDs: members)
        }
        return gid
    }

    public func groupMembers(_ groupID: Int) throws -> [Int] {
        try connection.query(
            "SELECT p.PersonID FROM GroupTable g JOIN PersonTable p ON p.PersonID BETWEEN g.StartID AND g.EndID WHERE g.GroupID=? ORDER BY p.PersonID;",
            [.int(Int64(groupID))]
        ).map { $0.int("PersonID") }
    }

    public func setGroupMembers(groupID: Int, personIDs: [Int]) throws {
        let sorted = Array(Set(personIDs)).sorted()
        try connection.transaction {
            try connection.run("DELETE FROM GroupTable WHERE GroupID=?;", [.int(Int64(groupID))])
            var start: Int?
            var prev: Int?
            for id in sorted {
                if start == nil {
                    start = id; prev = id
                } else if id == prev! + 1 {
                    prev = id
                } else {
                    try connection.insert(into: "GroupTable", values: ["GroupID": .int(Int64(groupID)), "StartID": .int(Int64(start!)), "EndID": .int(Int64(prev!))])
                    start = id; prev = id
                }
            }
            if let s = start, let p = prev {
                try connection.insert(into: "GroupTable", values: ["GroupID": .int(Int64(groupID)), "StartID": .int(Int64(s)), "EndID": .int(Int64(p))])
            }
        }
    }

    public func groupsForPerson(_ personID: Int) throws -> [GroupRecord] {
        try allGroups().filter { g in
            (try connection.queryOne("SELECT 1 FROM GroupTable WHERE GroupID=? AND ? BETWEEN StartID AND EndID LIMIT 1;", [.int(Int64(g.id)), .int(Int64(personID))])) != nil
        }
    }

    public func removeFromAllGroups(_ personID: Int) throws {
        for g in try allGroups() {
            var members = try groupMembers(g.id)
            if let idx = members.firstIndex(of: personID) {
                members.remove(at: idx)
                try setGroupMembers(groupID: g.id, personIDs: members)
            }
        }
    }

    // Gramps-style Color Tags (TagTable TagType=1)
    public func allTags() throws -> [TagRecord] {
        let rows = try connection.query("""
            SELECT t.TagID, t.TagName, t.Description,
                   (SELECT COUNT(*) FROM DzindeTagLinkTable l WHERE l.TagID=t.TagID) AS UsageCount
            FROM TagTable t
            WHERE t.TagType=1
            ORDER BY t.TagName COLLATE RMNOCASE;
            """)
        return rows.map { r in
            let desc = r.string("Description")
            let (color, cleanDesc) = Self.unpackTagDescription(desc)
            return TagRecord(id: r.int("TagID"), name: r.string("TagName"), colorHex: color, description: cleanDesc, usageCount: r.int("UsageCount"))
        }
    }

    @discardableResult
    public func createTag(name: String, colorHex: String = "#266D4E", description: String = "") throws -> Int {
        if let existing = try connection.queryOne("SELECT TagID FROM TagTable WHERE TagType=1 AND TagName=?;", [.text(name)]) {
            return existing.int("TagID")
        }
        let packed = "\(colorHex)|\(description)"
        let tid = Int(try connection.insert(into: "TagTable", values: [
            "TagType": .int(1),
            "TagValue": .int(0),
            "TagName": .text(name),
            "Description": .text(packed)
        ]))
        logSyncChange(entityType: "tag", localID: tid, operation: "create", summary: "Created tag \(name)")
        return tid
    }

    public func updateTag(_ tagID: Int, name: String, colorHex: String, description: String) throws {
        try connection.transaction {
            try connection.update(table: "TagTable", primaryKey: "TagID", id: Int64(tagID), values: [
                "TagName": .text(name), "Description": .text("\(colorHex)|\(description)")
            ])
            try connection.run("UPDATE DzindeTagLinkTable SET ColorHex=? WHERE TagID=?;", [.text(colorHex), .int(Int64(tagID))])
        }
        logSyncChange(entityType: "tag", localID: tagID, operation: "update", summary: "Updated tag \(name)")
    }

    public func people(withTag tagID: Int) throws -> [PersonSummary] {
        try linkedPeople("SELECT OwnerID FROM DzindeTagLinkTable WHERE TagID=? AND OwnerType=0;", tagID)
    }

    public func people(linkedToNote noteID: Int) throws -> [PersonSummary] {
        try linkedPeople("SELECT OwnerID FROM DzindeNoteLinkTable WHERE NoteID=? AND OwnerType=0;", noteID)
    }

    public func unlinkReusableNote(noteID: Int, ownerType: OwnerType, ownerID: Int) throws {
        try connection.run("DELETE FROM DzindeNoteLinkTable WHERE NoteID=? AND OwnerType=? AND OwnerID=?;",
                           [.int(Int64(noteID)), .int(Int64(ownerType.rawValue)), .int(Int64(ownerID))])
    }

    private func linkedPeople(_ sql: String, _ id: Int) throws -> [PersonSummary] {
        let s = try settings()
        return try connection.query(sql, [.int(Int64(id))]).compactMap { try personSummary($0.int("OwnerID"), settings: s) }
    }

    public func deleteTag(_ tagID: Int) throws {
        try connection.transaction {
            try connection.run("DELETE FROM DzindeTagLinkTable WHERE TagID=?;", [.int(Int64(tagID))])
            try connection.run("DELETE FROM TagTable WHERE TagID=? AND TagType=1;", [.int(Int64(tagID))])
        }
        logSyncChange(entityType: "tag", localID: tagID, operation: "delete", summary: "Deleted tag #\(tagID)")
    }

    public func assignTag(_ tagID: Int, to ownerType: OwnerType, ownerID: Int) throws {
        if try connection.queryOne(
            "SELECT 1 FROM DzindeTagLinkTable WHERE TagID=? AND OwnerType=? AND OwnerID=?;",
            [.int(Int64(tagID)), .int(Int64(ownerType.rawValue)), .int(Int64(ownerID))]
        ) != nil { return }
        let desc = try connection.queryOne("SELECT Description FROM TagTable WHERE TagID=?;", [.int(Int64(tagID))])?.string("Description") ?? ""
        let (color, _) = Self.unpackTagDescription(desc)
        try connection.insert(into: "DzindeTagLinkTable", values: [
            "TagID": .int(Int64(tagID)),
            "OwnerType": .int(Int64(ownerType.rawValue)),
            "OwnerID": .int(Int64(ownerID)),
            "ColorHex": .text(color)
        ])
    }

    public func removeTag(_ tagID: Int, from ownerType: OwnerType, ownerID: Int) throws {
        try connection.run(
            "DELETE FROM DzindeTagLinkTable WHERE TagID=? AND OwnerType=? AND OwnerID=?;",
            [.int(Int64(tagID)), .int(Int64(ownerType.rawValue)), .int(Int64(ownerID))]
        )
    }

    public func tagsFor(ownerType: OwnerType, ownerID: Int) throws -> [TagRecord] {
        let rows = try connection.query("""
            SELECT t.TagID, t.TagName, t.Description
            FROM DzindeTagLinkTable l
            JOIN TagTable t ON t.TagID=l.TagID
            WHERE l.OwnerType=? AND l.OwnerID=?
            ORDER BY t.TagName COLLATE RMNOCASE;
            """, [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))])
        return rows.map { r in
            let (color, desc) = Self.unpackTagDescription(r.string("Description"))
            return TagRecord(id: r.int("TagID"), name: r.string("TagName"), colorHex: color, description: desc, usageCount: 1)
        }
    }

    private static func unpackTagDescription(_ raw: String) -> (String, String) {
        if raw.hasPrefix("#"), let bar = raw.firstIndex(of: "|") {
            return (String(raw[..<bar]), String(raw[raw.index(after: bar)...]))
        }
        return ("#266D4E", raw)
    }

    // Gramps-style Reusable Notes
    public func allReusableNotes() throws -> [ReusableNoteRecord] {
        let rows = try connection.query("""
            SELECT n.*, (SELECT COUNT(*) FROM DzindeNoteLinkTable l WHERE l.NoteID=n.NoteID) AS LinkCount
            FROM DzindeNoteTable n
            ORDER BY n.UTCModDate DESC, n.NoteID DESC;
            """)
        return rows.map(makeReusableNote)
    }

    public func reusableNotesFor(ownerType: OwnerType, ownerID: Int) throws -> [ReusableNoteRecord] {
        let rows = try connection.query("""
            SELECT n.*, (SELECT COUNT(*) FROM DzindeNoteLinkTable l2 WHERE l2.NoteID=n.NoteID) AS LinkCount
            FROM DzindeNoteLinkTable l
            JOIN DzindeNoteTable n ON n.NoteID = l.NoteID
            WHERE l.OwnerType=? AND l.OwnerID=?
            ORDER BY n.UTCModDate DESC;
            """, [.int(Int64(ownerType.rawValue)), .int(Int64(ownerID))])
        return rows.map(makeReusableNote)
    }

    private func makeReusableNote(_ r: SQLiteRow) -> ReusableNoteRecord {
        let delphi = r.double("UTCModDate")
        let unix = delphi > 0 ? (delphi - 25569.0) * 86400.0 : Date().timeIntervalSince1970
        return ReusableNoteRecord(
            id: r.int("NoteID"),
            uuid: r.string("NoteUUID"),
            title: r.string("Title"),
            category: r.string("Category", default: "General"),
            body: r.string("Body"),
            isPrivate: r.bool("IsPrivate"),
            linkCount: r.int("LinkCount"),
            modifiedDate: Date(timeIntervalSince1970: unix)
        )
    }

    @discardableResult
    public func saveReusableNote(id: Int? = nil, title: String, category: String = "General", body: String, isPrivate: Bool = false, linkToOwner: (OwnerType, Int)? = nil) throws -> Int {
        let nid: Int
        if let existing = id, existing > 0 {
            try connection.update(table: "DzindeNoteTable", primaryKey: "NoteID", id: Int64(existing), values: [
                "Title": .text(title),
                "Category": .text(category),
                "Body": .text(body),
                "IsPrivate": .int(isPrivate ? 1 : 0)
            ])
            nid = existing
        } else {
            let uuid = UUID().uuidString.lowercased()
            nid = Int(try connection.insert(into: "DzindeNoteTable", values: [
                "NoteUUID": .text(uuid),
                "Title": .text(title),
                "Category": .text(category),
                "Body": .text(body),
                "IsPrivate": .int(isPrivate ? 1 : 0)
            ]))
        }
        if let (ot, oid) = linkToOwner {
            try linkReusableNote(noteID: nid, ownerType: ot, ownerID: oid)
        }
        logSyncChange(entityType: "note", localID: nid, operation: id == nil ? "create" : "update", summary: "Note: \(title)")
        return nid
    }

    public func linkReusableNote(noteID: Int, ownerType: OwnerType, ownerID: Int) throws {
        if try connection.queryOne(
            "SELECT 1 FROM DzindeNoteLinkTable WHERE NoteID=? AND OwnerType=? AND OwnerID=?;",
            [.int(Int64(noteID)), .int(Int64(ownerType.rawValue)), .int(Int64(ownerID))]
        ) != nil { return }
        try connection.insert(into: "DzindeNoteLinkTable", values: [
            "NoteID": .int(Int64(noteID)),
            "OwnerType": .int(Int64(ownerType.rawValue)),
            "OwnerID": .int(Int64(ownerID))
        ])
    }

    public func deleteReusableNote(_ noteID: Int) throws {
        try connection.transaction {
            try connection.run("DELETE FROM DzindeNoteLinkTable WHERE NoteID=?;", [.int(Int64(noteID))])
            try connection.run("DELETE FROM DzindeNoteTable WHERE NoteID=?;", [.int(Int64(noteID))])
        }
        logSyncChange(entityType: "note", localID: noteID, operation: "delete", summary: "Deleted note #\(noteID)")
    }

    // MARK: - Views Data: Pedigree, Descendants, Couples, Timeline, Dashboard

    public func pedigree(rootID: Int, generations: Int = 5) throws -> PedigreeData {
        let s = try settings()
        let gens = max(2, min(generations, 7))
        let ancMap = try AnalysisTools.ancestors(in: self, rootID: rootID, generations: gens)
        var people: [Int: PersonSummary] = [:]
        for (ahn, pid) in ancMap {
            if let ps = try personSummary(pid, settings: s) {
                people[ahn] = ps
            }
        }
        let spFams = try spouseFamilies(for: rootID, settings: s)
        let spouses = spFams.compactMap(\.spouse)
        let children = spFams.flatMap { $0.children.map(\.person) }
        return PedigreeData(rootID: rootID, generations: gens, people: people, spouses: spouses, children: children)
    }

    public func descendants(rootID: Int, generations: Int = 4) throws -> DescendantNode? {
        let s = try settings()
        let maxGens = max(2, min(generations, 8))
        var visited = Set<Int>()

        func build(_ pid: Int, depth: Int) throws -> DescendantNode? {
            guard visited.insert(pid).inserted,
                  let ps = try personSummary(pid, settings: s) else { return nil }
            let spFams = try spouseFamilies(for: pid, settings: s)
            var famNodes: [DescendantFamily] = []
            for f in spFams {
                var childNodes: [DescendantNode] = []
                var hidden = 0
                if depth < maxGens {
                    for c in f.children {
                        if let cn = try build(c.person.id, depth: depth + 1) {
                            childNodes.append(cn)
                        }
                    }
                } else {
                    hidden = f.children.count
                }
                famNodes.append(DescendantFamily(
                    id: f.id,
                    spouse: f.spouse,
                    marriageDate: f.marriage?.date ?? "",
                    children: childNodes,
                    hiddenChildCount: hidden
                ))
            }
            return DescendantNode(person: ps, families: famNodes)
        }
        return try build(rootID, depth: 1)
    }

    public func couples() throws -> [CoupleRow] {
        let s = try settings()
        let rows = try connection.query("SELECT FamilyID, FatherID, MotherID FROM FamilyTable;")
        var out: [CoupleRow] = []
        for r in rows {
            let fid = r.int("FamilyID")
            let fa = r.int("FatherID")
            let mo = r.int("MotherID")
            let mar = try firstEvent(ownerType: 1, ownerID: fid, types: [300])
            let kids = try connection.scalarInt("SELECT COUNT(*) FROM ChildTable WHERE FamilyID=?;", [.int(Int64(fid))])
            out.append(CoupleRow(
                id: fid,
                fatherID: fa,
                motherID: mo,
                fatherName: fa > 0 ? try personName(fa, style: "surname_given") : "",
                motherName: mo > 0 ? try personName(mo, style: "surname_given") : "",
                marriageDate: mar.map { RMDate.format($0.string("Date"), style: s.dateFormat) } ?? "",
                marriagePlace: mar != nil ? try placeName(mar!.int("PlaceID")) : "",
                childCount: kids
            ))
        }
        return out.sorted { ($0.fatherName.lowercased(), $0.motherName.lowercased()) < ($1.fatherName.lowercased(), $1.motherName.lowercased()) }
    }

    /// Lifespans of `ids`, or of the earliest-born people in the whole tree when `ids` is nil.
    public func timelineSpans(of ids: Set<Int>? = nil, limit: Int = 200) throws -> [TimelineSpan] {
        let s = try settings()
        let currentYear = Calendar.current.component(.year, from: Date())
        let people = try allPeople()
            .filter { ids?.contains($0.id) ?? ($0.birthYear > 0) }
            .sorted { $0.birthYear < $1.birthYear }
        var spans: [TimelineSpan] = []
        for p in people {
            guard let full = try personSummary(p.id, settings: s) else { continue }
            let facts = try factsFor(ownerType: .person, ownerID: p.id, includeShared: false, settings: s)
            let milestones = facts.compactMap { f -> TimelineMilestone? in
                let y = RMDate.year(f.dateRaw)
                guard y > 0 else { return nil }
                return TimelineMilestone(id: f.id, year: y, label: f.typeName, place: f.place)
            }
            let by = full.birthYear > 0 ? full.birthYear : (milestones.map(\.year).min() ?? 0)
            guard by > 0 else { continue }
            let estimatedEnd: Bool
            let dy: Int
            if full.deathYear > 0 {
                dy = full.deathYear
                estimatedEnd = false
            } else if full.living {
                dy = min(currentYear, by + 95)
                estimatedEnd = true
            } else {
                dy = max(milestones.map(\.year).max() ?? by, min(currentYear, by + 72))
                estimatedEnd = true
            }
            spans.append(TimelineSpan(
                id: p.id,
                person: full,
                startYear: by,
                endYear: max(by + 1, dy),
                isEstimatedEnd: estimatedEnd,
                birthPlace: full.birth?.place ?? "",
                events: milestones
            ))
            if spans.count >= limit { break }
        }
        return spans.sorted { $0.startYear < $1.startYear }
    }

    public func statistics() throws -> TreeStatistics {
        let people = try connection.scalarInt("SELECT COUNT(*) FROM PersonTable;")
        let families = try connection.scalarInt("SELECT COUNT(*) FROM FamilyTable;")
        let events = try connection.scalarInt("SELECT COUNT(*) FROM EventTable;")
        let places = try connection.scalarInt("SELECT COUNT(*) FROM PlaceTable WHERE PlaceType=0;")
        let sources = try connection.scalarInt("SELECT COUNT(*) FROM SourceTable;")
        let citations = try connection.scalarInt("SELECT COUNT(*) FROM CitationTable;")
        let media = try connection.scalarInt("SELECT COUNT(*) FROM MultimediaTable;")
        let repos = try connection.scalarInt("SELECT COUNT(*) FROM AddressTable WHERE AddressType=1;")
        let tasks = try connection.scalarInt("SELECT COUNT(*) FROM TaskTable;")
        let openTasks = try connection.scalarInt("SELECT COUNT(*) FROM TaskTable WHERE Status IN (0, 1);")
        let notes = try connection.scalarInt("SELECT COUNT(*) FROM DzindeNoteTable;")
        let tags = try connection.scalarInt("SELECT COUNT(*) FROM TagTable WHERE TagType=1;")
        let surnames = try connection.scalarInt("SELECT COUNT(DISTINCT Surname COLLATE RMNOCASE) FROM NameTable WHERE IsPrimary=1 AND Surname<>'';")
        let living = try connection.scalarInt("SELECT COUNT(*) FROM PersonTable WHERE Living=1;")
        let sourcedEvents = try connection.scalarInt("SELECT COUNT(DISTINCT OwnerID) FROM CitationLinkTable WHERE OwnerType=2;")
        let geocodedPlaces = try connection.scalarInt("SELECT COUNT(*) FROM PlaceTable WHERE PlaceType=0 AND (Latitude<>0 OR Longitude<>0);")

        var earliest = 0
        var latest = 0
        for r in try connection.query("SELECT Date FROM EventTable WHERE Date<>'.' AND Date<>'';") {
            let y = RMDate.year(r.string("Date"))
            if y > 500 && y <= 2100 {
                if earliest == 0 || y < earliest { earliest = y }
                if y > latest { latest = y }
            }
        }
        let topSurnames = try connection.query("""
            SELECT Surname, COUNT(*) AS Cnt
            FROM NameTable
            WHERE IsPrimary=1 AND Surname<>''
            GROUP BY Surname COLLATE RMNOCASE
            ORDER BY Cnt DESC, Surname COLLATE RMNOCASE
            LIMIT 8;
            """).map { SurnameStat(surname: $0.string("Surname"), count: $0.int("Cnt")) }

        return TreeStatistics(
            people: people,
            families: families,
            events: events,
            places: places,
            sources: sources,
            citations: citations,
            media: media,
            repositories: repos,
            tasks: tasks,
            openTasks: openTasks,
            reusableNotes: notes,
            tags: tags,
            surnames: surnames,
            livingCount: living,
            earliestYear: earliest,
            latestYear: latest,
            sourcedFactRatio: events > 0 ? Double(sourcedEvents) / Double(events) : 0,
            geocodedPlaceRatio: places > 0 ? Double(geocodedPlaces) / Double(places) : 0,
            topSurnames: topSurnames
        )
    }

    public func onThisDay(month: Int, day: Int) throws -> [OnThisDayEvent] {
        let rows = try connection.query("""
            SELECT e.EventID, e.Date, e.OwnerType, e.OwnerID, e.PlaceID, ft.Name AS FactName
            FROM EventTable e
            LEFT JOIN FactTypeTable ft ON ft.FactTypeID = e.EventType
            WHERE e.Date LIKE 'D%';
            """)
        var out: [OnThisDayEvent] = []
        for r in rows {
            if let ymd = RMDate.ymd(r.string("Date")), ymd.month == month && ymd.day == day {
                let ot = r.int("OwnerType")
                let oid = r.int("OwnerID")
                let pid = ot == 0 ? oid : ((try? connection.queryOne("SELECT FatherID, MotherID FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(oid))])).map { $0.int("FatherID") > 0 ? $0.int("FatherID") : $0.int("MotherID") } ?? 0)
                out.append(OnThisDayEvent(
                    id: r.int("EventID"),
                    year: ymd.year,
                    factName: r.string("FactName", default: "Event"),
                    personID: pid,
                    who: try eventOwnerLabel(ownerType: ot, ownerID: oid),
                    place: try placeName(r.int("PlaceID"))
                ))
            }
        }
        return out.sorted { $0.year < $1.year }
    }

    public func homeDashboardData() throws -> HomeDashboardData {
        let s = try settings()
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let stats = try statistics()
        let now = Date()
        let cal = Calendar.current
        let otd = try onThisDay(month: cal.component(.month, from: now), day: cal.component(.day, from: now))
        let recentIDs = try connection.query("SELECT PersonID FROM PersonTable ORDER BY UTCModDate DESC, PersonID DESC LIMIT 8;").map { $0.int("PersonID") }
        let recent = try recentIDs.compactMap { try personSummary($0, settings: s) }
        let openTasks = try allTasks().filter { $0.status == .open || $0.status == .inProgress }
        let rootPerson = s.rootPersonId > 0 ? try personSummary(s.rootPersonId, settings: s) : recent.first
        let sync = try syncStatus()
        return HomeDashboardData(
            fileName: fileName,
            filePath: path,
            fileSize: size,
            stats: stats,
            onThisDay: otd,
            recentlyEdited: recent,
            openTasks: openTasks,
            rootPerson: rootPerson,
            syncStatus: sync
        )
    }

    // MARK: - Maintenance & Backups

    public func runMaintenance(_ action: String) throws -> [String] {
        switch action {
        case "integrity":
            return try connection.query("PRAGMA integrity_check;").map { $0.string("integrity_check") }
        case "compact":
            try connection.execute("VACUUM;")
            return ["Database compacted successfully."]
        case "reindex":
            try connection.execute("REINDEX;")
            return ["Indexes rebuilt successfully."]
        case "unusedPlaces":
            let count = try connection.scalarInt("""
                SELECT COUNT(*) FROM PlaceTable WHERE PlaceType=0
                AND PlaceID NOT IN (SELECT PlaceID FROM EventTable)
                AND PlaceID NOT IN (SELECT SiteID FROM EventTable)
                AND PlaceID NOT IN (SELECT PlaceID FROM FANTable)
                AND PlaceID NOT IN (SELECT ParentPlaceID FROM DzindePlaceHierarchy);
                """)
            try connection.execute("""
                DELETE FROM PlaceTable WHERE PlaceType=0
                AND PlaceID NOT IN (SELECT PlaceID FROM EventTable)
                AND PlaceID NOT IN (SELECT SiteID FROM EventTable)
                AND PlaceID NOT IN (SELECT PlaceID FROM FANTable)
                AND PlaceID NOT IN (SELECT ParentPlaceID FROM DzindePlaceHierarchy);
                """)
            return ["Removed \(count) unused place\(count == 1 ? "" : "s")."]
        case "unusedSources":
            let count = try connection.scalarInt("SELECT COUNT(*) FROM SourceTable WHERE SourceID NOT IN (SELECT SourceID FROM CitationTable);")
            try connection.execute("DELETE FROM SourceTable WHERE SourceID NOT IN (SELECT SourceID FROM CitationTable);")
            return ["Removed \(count) unused source\(count == 1 ? "" : "s")."]
        default:
            return ["Unknown maintenance action: \(action)"]
        }
    }

    public func backup(to destinationURL: URL) throws -> URL {
        let fm = FileManager.default
        guard !Self.isSameFile(path, destinationURL.path) else {
            throw DzindeError.invalidOperation("Choose a different name: a backup can't replace the tree that is open.")
        }
        let targetDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        // VACUUM INTO writes a consistent snapshot (WAL included); only then replace any older backup.
        let partial = targetDir.appendingPathComponent(".\(UUID().uuidString).partial")
        defer { try? fm.removeItem(at: partial) }
        try connection.run("VACUUM INTO ?;", [.text(partial.path)])
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: partial)
        } else {
            try fm.moveItem(at: partial, to: destinationURL)
        }
        return destinationURL
    }

    public static func isSameFile(_ a: String, _ b: String) -> Bool {
        func canon(_ p: String) -> URL { URL(fileURLWithPath: p).resolvingSymlinksInPath().standardizedFileURL }
        let ua = canon(a), ub = canon(b)
        if ua == ub { return true }
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let ia = try? ua.resourceValues(forKeys: key).fileResourceIdentifier,
              let ib = try? ub.resourceValues(forKeys: key).fileResourceIdentifier else { return false }
        return ia.isEqual(ib)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
