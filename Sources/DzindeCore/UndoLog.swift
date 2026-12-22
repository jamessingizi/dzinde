import Foundation

/// Undo for every edit, recorded by SQLite itself. Temporary triggers (they live in this connection only, never in the
/// file) write the statement that reverses each insert, update and delete. Reverting a range runs those newest first, and
/// the triggers record the reversal of that, which is the redo. Settings (ConfigTable) are preferences, not edits, and
/// are left out. ponytail: the log grows for the whole session; cap it if huge imports into an open tree become common.
extension GenealogyDatabase {

    public func enableUndo() throws {
        try connection.execute("""
            PRAGMA recursive_triggers = ON; -- so rows that INSERT OR REPLACE removes are recorded too
            CREATE TEMP TABLE IF NOT EXISTS dz_undo (seq INTEGER PRIMARY KEY AUTOINCREMENT, sql TEXT NOT NULL);
            """)
        let tables = try connection.query("SELECT name FROM main.sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name <> 'ConfigTable';")
        // Names come from the file, which anyone could have made, and are written into SQL that sqlite3_exec runs, so
        // only plain names get triggers. Every RootsMagic and Dzinde name is plain, and Dzinde writes no other tables.
        func plain(_ name: String) -> Bool { name.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil }
        for table in tables.map({ $0.string("name") }) where plain(table) {
            let info = try connection.query("PRAGMA main.table_info(\"\(table)\");")
            // A column called rowid would stand in for the real one below, and could hold text instead of a number.
            // table_xinfo, because table_info leaves out generated columns, which can be called rowid too.
            guard try connection.query("PRAGMA main.table_xinfo(\"\(table)\");").allSatisfy({ plain($0.string("name")) && $0.string("name").lowercased() != "rowid" }) else { continue }
            let keys = info.filter { $0.int("pk") > 0 }
            // An INTEGER PRIMARY KEY is the rowid itself, which is restored anyway; listing it twice is ambiguous.
            let rowidAlias = keys.count == 1 && keys[0].string("type").uppercased() == "INTEGER" ? keys[0].string("name") : nil
            let columns = info.map { $0.string("name") }.filter { $0 != rowidAlias }.map { "\"\($0)\"" }
            let t = "\"\(table)\""
            let update = "'UPDATE \(t) SET rowid='||old.rowid||'" + columns.map { ",\($0)='||quote(old.\($0))||'" }.joined() + " WHERE rowid='||new.rowid"
            let insert = "'INSERT INTO \(t) (rowid" + columns.map { ",\($0)" }.joined() + ") VALUES ('||old.rowid||'"
                + columns.map { ",'||quote(old.\($0))||'" }.joined() + ")'"
            try connection.execute("""
                CREATE TEMP TRIGGER IF NOT EXISTS "dz_undo_\(table)_i" AFTER INSERT ON main.\(t)
                BEGIN INSERT INTO dz_undo (sql) VALUES ('DELETE FROM \(t) WHERE rowid='||new.rowid); END;
                CREATE TEMP TRIGGER IF NOT EXISTS "dz_undo_\(table)_u" AFTER UPDATE ON main.\(t)
                BEGIN INSERT INTO dz_undo (sql) VALUES (\(update)); END;
                CREATE TEMP TRIGGER IF NOT EXISTS "dz_undo_\(table)_d" BEFORE DELETE ON main.\(t)
                BEGIN INSERT INTO dz_undo (sql) VALUES (\(insert)); END;
                """)
        }
    }

    /// Where the log ends now. Edits made after this point are the ones after it.
    public func undoPosition() throws -> Int {
        try connection.scalarInt("SELECT COALESCE(MAX(seq), 0) FROM temp.dz_undo;")
    }

    /// Reverses the edits recorded after `from` up to `through`, newest first, as one transaction.
    /// Returns where their reversal was recorded, which is what to revert to redo them.
    public func revertEdits(after from: Int, through: Int) throws -> (after: Int, through: Int) {
        let range: [SQLiteValue] = [.int(Int64(from)), .int(Int64(through))]
        let statements = try connection.query("SELECT sql FROM temp.dz_undo WHERE seq > ? AND seq <= ? ORDER BY seq DESC;", range)
        let start = try undoPosition()
        try connection.transaction {
            for row in statements { try connection.run(row.string("sql")) } // run() takes one statement; execute() would take several
            try connection.run("DELETE FROM temp.dz_undo WHERE seq > ? AND seq <= ?;", range)
        }
        return (start, try undoPosition())
    }

    /// The newest change-log entry, so the next step's name looks only at what comes after it.
    public func latestChange() throws -> Int {
        try connection.scalarInt("SELECT COALESCE(MAX(Seq), 0) FROM DzindeSyncLog;")
    }

    public func clearUndo() throws {
        try connection.execute("DELETE FROM temp.dz_undo;")
    }

    /// A menu name for the edits logged after change-log entry `since`, such as "Delete Person", and where the log ends.
    /// A deletion names the step over an addition, an addition over a change, and a person over the facts that came with them.
    public func undoName(sinceChange since: Int) throws -> (name: String, end: Int) {
        let rows = try connection.query("SELECT EntityType, Operation FROM DzindeSyncLog WHERE Seq > ? ORDER BY Seq;", [.int(Int64(since))])
        let end = max(since, try latestChange())
        let operations = ["delete", "create", "update"], entities = ["person", "family", "source", "citation", "media", "note", "task", "tag", "place", "event"]
        func rank(_ row: SQLiteRow) -> (Int, Int) {
            (operations.firstIndex(of: row.string("Operation")) ?? 3, entities.firstIndex(of: row.string("EntityType")) ?? entities.count)
        }
        guard let pick = rows.min(by: { rank($0) < rank($1) }) else { return ("", end) }
        let verb = ["delete": "Delete", "create": "Add"][pick.string("Operation")] ?? "Change"
        let noun = ["event": "Fact", "media": "Media"][pick.string("EntityType")] ?? pick.string("EntityType").capitalized
        return ("\(verb) \(noun)", end)
    }
}
