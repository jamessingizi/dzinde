import Foundation

public enum AnalysisTools {

    // MARK: - Ancestors, Descendants & Tree Counting

    public static func ancestors(in db: GenealogyDatabase, rootID: Int, generations: Int = 8) throws -> [Int: Int] {
        var result: [Int: Int] = [1: rootID]
        var queue: [(Int, Int)] = [(1, rootID)]
        let maxNum = 1 << min(generations, 12)
        var head = 0
        while head < queue.count {
            let (ahn, pid) = queue[head]
            head += 1
            if ahn >= maxNum / 2 { continue }
            let (fa, mo, _) = try db.primaryParentIDs(for: pid)
            if fa > 0 && result[2 * ahn] == nil {
                result[2 * ahn] = fa
                queue.append((2 * ahn, fa))
            }
            if mo > 0 && result[2 * ahn + 1] == nil {
                result[2 * ahn + 1] = mo
                queue.append((2 * ahn + 1, mo))
            }
        }
        return result
    }

    public static func allAncestorsWithDepth(in db: GenealogyDatabase, personID: Int) throws -> [Int: Int] {
        var seen: [Int: Int] = [personID: 0]
        var queue: [Int] = [personID]
        var head = 0
        while head < queue.count {
            let p = queue[head]
            head += 1
            let depth = seen[p] ?? 0
            for link in try db.parentLinks(for: p) {
                for parent in [link.father?.id, link.mother?.id].compactMap({ $0 }) {
                    if seen[parent] == nil {
                        seen[parent] = depth + 1
                        queue.append(parent)
                    }
                }
            }
        }
        return seen
    }

    public static func allDescendants(in db: GenealogyDatabase, personID: Int, maxGenerations: Int = 50) throws -> [(personID: Int, generation: Int)] {
        var out: [(Int, Int)] = []
        var seen = Set<Int>([personID])
        func walk(_ pid: Int, gen: Int) throws {
            if gen >= maxGenerations { return }
            let fams = try db.connection.query("SELECT FamilyID FROM FamilyTable WHERE FatherID=? OR MotherID=?;", [.int(Int64(pid)), .int(Int64(pid))])
            for f in fams {
                for cid in try db.childIDs(for: f.int("FamilyID")) where seen.insert(cid).inserted {
                    out.append((cid, gen + 1))
                    try walk(cid, gen: gen + 1)
                }
            }
        }
        try walk(personID, gen: 0)
        return out
    }

    public static func countTrees(in db: GenealogyDatabase) throws -> [(size: Int, start: PersonSummary)] {
        let people = try db.allPeople()
        var adj: [Int: Set<Int>] = [:]
        for p in people { adj[p.id] = [] }
        for f in try db.connection.query("SELECT FamilyID, FatherID, MotherID FROM FamilyTable;") {
            let fa = f.int("FatherID")
            let mo = f.int("MotherID")
            let kids = try db.childIDs(for: f.int("FamilyID"))
            let members = ([fa, mo] + kids).filter { $0 > 0 }
            for a in members {
                for b in members where a != b {
                    adj[a, default: []].insert(b)
                }
            }
        }
        var visited = Set<Int>()
        var components: [(size: Int, start: PersonSummary)] = []
        let byID = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
        for p in people where !visited.contains(p.id) {
            var stack = [p.id]
            visited.insert(p.id)
            var count = 0
            while let cur = stack.popLast() {
                count += 1
                for nb in adj[cur] ?? [] where visited.insert(nb).inserted {
                    stack.append(nb)
                }
            }
            if let summary = byID[p.id] {
                components.append((count, summary))
            }
        }
        return components.sorted { $0.size > $1.size }
    }

    // MARK: - Relationship & Kinship Calculator

    private static let ordinals = [
        "", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
        "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth"
    ]

    private static func ordinal(_ n: Int) -> String {
        n < ordinals.count ? ordinals[n] : "\(n)th"
    }

    private static func nth(_ k: Int) -> String {
        let suffix: String
        if (10...20).contains(k % 100) { suffix = "th" }
        else {
            switch k % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return "\(k)\(suffix)"
    }

    private static func greats(_ n: Int, _ word: String) -> String {
        switch n {
        case 0: return word
        case 1: return "grand" + word
        case 2: return "great-grand" + word
        default: return "\(nth(n - 1)) great-grand" + word
        }
    }

    public static func relationshipName(g1: Int, g2: Int, sex: Sex, half: Bool = false) -> String {
        func pick(_ m: String, _ f: String, _ u: String) -> String {
            sex == .male ? m : (sex == .female ? f : u)
        }
        if g1 == 0 && g2 == 0 { return "self" }
        if g2 == 0 { return greats(g1 - 1, pick("father", "mother", "parent")) }
        if g1 == 0 { return greats(g2 - 1, pick("son", "daughter", "child")) }
        let h = half ? "half " : ""
        if g1 == 1 && g2 == 1 { return h + pick("brother", "sister", "sibling") }
        if g1 == 1 { return h + greats(g2 - 2, pick("nephew", "niece", "niece/nephew")) }
        if g2 == 1 { return h + greats(g1 - 2, pick("uncle", "aunt", "aunt/uncle")) }
        let degree = min(g1, g2) - 1
        let removed = abs(g1 - g2)
        let remStr: String
        switch removed {
        case 0: remStr = ""
        case 1: remStr = " once removed"
        case 2: remStr = " twice removed"
        default: remStr = " \(removed) times removed"
        }
        return "\(h)\(ordinal(degree)) cousin\(remStr)"
    }

    public static func relationships(in db: GenealogyDatabase, from aID: Int, to bID: Int) throws -> [RelationshipResult] {
        guard aID > 0 && bID > 0 else { return [] }
        let s = try db.settings()
        guard let bSummary = try db.personSummary(bID, settings: s) else { return [] }
        if aID == bID {
            return [RelationshipResult(id: "self", name: "self", generationsFromA: 0, generationsFromB: 0, isHalf: false, commonAncestors: [])]
        }
        let ancA = try allAncestorsWithDepth(in: db, personID: aID)
        let ancB = try allAncestorsWithDepth(in: db, personID: bID)
        let common = Set(ancA.keys).intersection(Set(ancB.keys))
        guard !common.isEmpty else {
            // Check direct spouse
            let sp = try db.connection.queryOne(
                "SELECT 1 FROM FamilyTable WHERE (FatherID=? AND MotherID=?) OR (FatherID=? AND MotherID=?);",
                [.int(Int64(aID)), .int(Int64(bID)), .int(Int64(bID)), .int(Int64(aID))]
            )
            if sp != nil {
                let label = bSummary.sex == .male ? "husband" : (bSummary.sex == .female ? "wife" : "spouse")
                return [RelationshipResult(id: "spouse", name: label, generationsFromA: 0, generationsFromB: 0, isHalf: false, commonAncestors: [])]
            }
            return []
        }

        // Keep lowest common ancestors (none of their descendants are also common)
        var lowest: [(id: Int, g1: Int, g2: Int)] = []
        for c in common {
            let g1 = ancA[c]!
            let g2 = ancB[c]!
            lowest.append((c, g1, g2))
        }
        lowest.sort { ($0.g1 + $0.g2) < ($1.g1 + $1.g2) }
        guard let best = lowest.first else { return [] }
        let minSum = best.g1 + best.g2
        let closestAncestors = lowest.filter { $0.g1 == best.g1 && $0.g2 == best.g2 && ($0.g1 + $0.g2) == minSum }
        let isHalf = (best.g1 >= 1 && best.g2 >= 1) && closestAncestors.count == 1
        let name = relationshipName(g1: best.g1, g2: best.g2, sex: bSummary.sex, half: isHalf)
        let caSummaries = try closestAncestors.compactMap { try db.personSummary($0.id, settings: s) }
        return [RelationshipResult(
            id: "\(best.g1)-\(best.g2)-\(isHalf)",
            name: name,
            generationsFromA: best.g1,
            generationsFromB: best.g2,
            isHalf: isHalf,
            commonAncestors: caSummaries
        )]
    }

    public static func relationshipSummary(in db: GenealogyDatabase, from aID: Int, to bID: Int) throws -> String {
        try relationships(in: db, from: aID, to: bID).first?.name ?? ""
    }

    @discardableResult
    public static func setRelationships(in db: GenealogyDatabase, rootID: Int) throws -> Int {
        var s = try db.settings()
        s.rootPersonId = rootID
        try db.saveSettings(s)
        let people = try db.allPeople()
        var setCount = 0
        try db.connection.transaction {
            try db.connection.run("UPDATE PersonTable SET Relate1=0, Relate2=0;")
            for p in people {
                if let rel = try relationships(in: db, from: rootID, to: p.id).first {
                    try db.connection.run(
                        "UPDATE PersonTable SET Relate1=?, Relate2=? WHERE PersonID=?;",
                        [.int(Int64(rel.generationsFromA)), .int(Int64(rel.generationsFromB)), .int(Int64(p.id))]
                    )
                    setCount += 1
                }
            }
        }
        return setCount
    }

    @discardableResult
    /// Works out who may be living. Someone with no dates counts as living when a parent or spouse was born recently enough.
    /// `only` limits it to newly imported people, so an import never changes what someone set by hand.
    public static func setLivingFlags(in db: GenealogyDatabase, maxYears: Int? = nil, only: Set<Int>? = nil) throws -> Int {
        let s = try db.settings()
        let threshold = maxYears ?? s.livingYears
        let currentYear = Calendar.current.component(.year, from: Date())
        let people = try db.allPeople()
        let birthYear = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0.birthYear) })
        var kin: [Int: [Int]] = [:] // parents and spouses
        for f in try db.connection.query("SELECT FamilyID, FatherID, MotherID FROM FamilyTable;") {
            let couple = [f.int("FatherID"), f.int("MotherID")]
            for c in try db.childIDs(for: f.int("FamilyID")) { kin[c, default: []] += couple }
            kin[couple[0], default: []].append(couple[1])
            kin[couple[1], default: []].append(couple[0])
        }
        func isRecent(_ year: Int) -> Bool { year > 0 && currentYear - year <= threshold }
        var changed = 0
        try db.connection.transaction {
            for p in people where only?.contains(p.id) ?? true {
                let death = try db.firstEvent(ownerType: 0, ownerID: p.id, types: [2, 4, 5])
                let shouldLive = death == nil && (p.birthYear > 0 ? isRecent(p.birthYear) : (kin[p.id] ?? []).contains { isRecent(birthYear[$0] ?? 0) })
                if shouldLive != p.living {
                    try db.connection.run("UPDATE PersonTable SET Living=? WHERE PersonID=?;", [.int(shouldLive ? 1 : 0), .int(Int64(p.id))])
                    changed += 1
                }
            }
        }
        return changed
    }

    // MARK: - Problem List Audit

    public static func findProblems(in db: GenealogyDatabase, maxLifespan: Int = 110, minParentAge: Int = 13, maxMotherAge: Int = 55) throws -> [ProblemItem] {
        let s = try db.settings()
        let dismissed = Set(
            (try db.connection.query("SELECT ID1, ID2 FROM ExclusionTable WHERE ExclusionType=2;"))
                .map { "\($0.int("ID1"))-\($0.int("ID2"))" }
        )
        let people = try db.allPeople()
        var problems: [ProblemItem] = []

        func report(_ ruleID: Int, severity: String, person: PersonSummary, message: String) {
            let key = "\(person.id)-\(ruleID)"
            guard !dismissed.contains(key) else { return }
            problems.append(ProblemItem(id: key, ruleID: ruleID, severity: severity, person: person, message: message))
        }

        for p in people {
            guard let full = try db.personSummary(p.id, settings: s) else { continue }
            let by = full.birthYear
            let dy = full.deathYear
            if by > 0 && dy > 0 && dy < by {
                report(1, severity: "error", person: full, message: "Death year (\(dy)) is before birth year (\(by)).")
            }
            if by > 0 && dy > 0 && (dy - by) > maxLifespan {
                report(2, severity: "warning", person: full, message: "Lived \(dy - by) years (\(by)–\(dy)), longer than \(maxLifespan).")
            }
            if full.living && dy > 0 {
                report(3, severity: "warning", person: full, message: "Marked as Living despite a death date (\(dy)).")
            }
            if full.sex == .unknown {
                report(4, severity: "warning", person: full, message: "Sex isn't recorded.")
            }
            if full.surname.isEmpty && full.given.isEmpty {
                report(5, severity: "error", person: full, message: "Missing both given name and surname.")
            }
            func tooYoung(_ role: String, _ parent: PersonSummary) -> String {
                by <= parent.birthYear ? "Born (\(by)) before \(role) \(parent.name) (\(parent.birthYear))."
                    : "\(role.capitalized) \(parent.name) was only \(by - parent.birthYear) at this birth."
            }
            // Check parent ages at birth
            if by > 0 {
                for pf in try db.parentLinks(for: p.id, settings: s) {
                    if let fa = pf.father {
                        if fa.birthYear > 0 && (by - fa.birthYear) < minParentAge {
                            report(6, severity: "error", person: full, message: tooYoung("father", fa))
                        }
                        if fa.deathYear > 0 && by > fa.deathYear + 1 {
                            report(7, severity: "error", person: full, message: "Born (\(by)) more than a year after father's death (\(fa.deathYear)).")
                        }
                    }
                    if let mo = pf.mother {
                        if mo.birthYear > 0 && (by - mo.birthYear) < minParentAge {
                            report(8, severity: "error", person: full, message: tooYoung("mother", mo))
                        }
                        if mo.birthYear > 0 && (by - mo.birthYear) > maxMotherAge {
                            report(9, severity: "warning", person: full, message: "Mother \(mo.name) was \(by - mo.birthYear) at this birth.")
                        }
                        if mo.deathYear > 0 && by > mo.deathYear {
                            report(10, severity: "error", person: full, message: "Born (\(by)) after mother's death (\(mo.deathYear)).")
                        }
                    }
                }
            }
        }
        return problems
    }

    public static func dismissProblem(in db: GenealogyDatabase, personID: Int, ruleID: Int) throws {
        try db.connection.run(
            "INSERT OR IGNORE INTO ExclusionTable (ExclusionType, ID1, ID2, UTCModDate) VALUES (2,?,?,?);",
            [.int(Int64(personID)), .int(Int64(ruleID)), .double(RMSchema.utcNow())]
        )
    }

    // MARK: - Duplicate Detection & Merge

    public static func findDuplicates(in db: GenealogyDatabase, minScore: Int = 55) throws -> [DuplicateCandidate] {
        let s = try db.settings()
        let excluded = Set(
            (try db.connection.query("SELECT ID1, ID2 FROM ExclusionTable WHERE ExclusionType=1;"))
                .flatMap { ["\($0.int("ID1"))-\($0.int("ID2"))", "\($0.int("ID2"))-\($0.int("ID1"))"] }
        )
        let people = try db.allPeople()
        var bySoundex: [String: [PersonSummary]] = [:]
        for p in people {
            let sx = GenealogyDatabase.soundex(p.surname)
            if !sx.isEmpty { bySoundex[sx, default: []].append(p) }
        }
        var results: [DuplicateCandidate] = []
        var seenPairs = Set<String>()

        for group in bySoundex.values where group.count > 1 {
            for i in 0..<group.count {
                for j in (i + 1)..<group.count {
                    let a = group[i], b = group[j]
                    let key = "\(min(a.id, b.id))-\(max(a.id, b.id))"
                    if excluded.contains(key) || !seenPairs.insert(key).inserted { continue }

                    var score = 0
                    var reasons: [String] = []
                    if a.surname.lowercased() == b.surname.lowercased() && !a.surname.isEmpty {
                        score += 30; reasons.append("Same surname")
                    } else {
                        score += 15; reasons.append("Similar surname (Soundex)")
                    }
                    let ga = a.given.lowercased().split(separator: " ").first.map(String.init) ?? ""
                    let gb = b.given.lowercased().split(separator: " ").first.map(String.init) ?? ""
                    if !ga.isEmpty && ga == gb {
                        score += 35; reasons.append("Same given name")
                    } else if !ga.isEmpty && !gb.isEmpty && (ga.hasPrefix(gb) || gb.hasPrefix(ga)) {
                        score += 20; reasons.append("Matching given prefix")
                    }
                    if a.sex == b.sex && a.sex != .unknown {
                        score += 10
                    } else if a.sex != .unknown && b.sex != .unknown {
                        score -= 25
                    }
                    if a.birthYear > 0 && b.birthYear > 0 {
                        let diff = abs(a.birthYear - b.birthYear)
                        if diff == 0 { score += 25; reasons.append("Exact birth year (\(a.birthYear))") }
                        else if diff <= 2 { score += 15; reasons.append("Birth year within \(diff)y") }
                        else if diff > 10 { score -= 25 }
                    }
                    if score >= minScore,
                       let fa = try db.personSummary(a.id, settings: s),
                       let fb = try db.personSummary(b.id, settings: s) {
                        results.append(DuplicateCandidate(score: min(100, score), reasons: reasons, personA: fa, personB: fb))
                    }
                }
            }
        }
        return results.sorted { $0.score > $1.score }
    }

    public static func mergePeople(in db: GenealogyDatabase, keepID: Int, dropID: Int) throws {
        guard keepID != dropID else { return }
        let keep = SQLiteValue.int(Int64(keepID)), drop = SQLiteValue.int(Int64(dropID))
        if try db.connection.queryOne("""
            SELECT 1 FROM FamilyTable f LEFT JOIN ChildTable c ON c.FamilyID=f.FamilyID
            WHERE (? IN (f.FatherID, f.MotherID) AND ? IN (f.FatherID, f.MotherID, c.ChildID))
               OR (? IN (f.FatherID, f.MotherID) AND ? = c.ChildID);
            """, [keep, drop, drop, keep]) != nil {
            throw DzindeError.invalidOperation("These two are recorded as a couple, or as parent and child, so they can't be the same person. Correct the family link first.")
        }
        try db.connection.transaction {
            if try db.connection.queryOne("SELECT 1 FROM MediaLinkTable WHERE OwnerType=0 AND OwnerID=? AND IsPrimary=1;", [keep]) != nil {
                try db.connection.run("UPDATE MediaLinkTable SET IsPrimary=0 WHERE OwnerType=0 AND OwnerID=?;", [drop])
            }
            for group in try db.groupsForPerson(dropID) {
                try db.setGroupMembers(groupID: group.id, personIDs: Array(Set(db.groupMembers(group.id)).subtracting([dropID]).union([keepID])).sorted())
            }
            try db.connection.run("UPDATE NameTable SET OwnerID=?, IsPrimary=0 WHERE OwnerID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE EventTable SET OwnerID=? WHERE OwnerType=0 AND OwnerID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE FamilyTable SET FatherID=? WHERE FatherID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE FamilyTable SET MotherID=? WHERE MotherID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE ChildTable SET ChildID=? WHERE ChildID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE WitnessTable SET PersonID=? WHERE PersonID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE FANTable SET ID1=? WHERE ID1=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE FANTable SET ID2=? WHERE ID2=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE DNATable SET ID1=? WHERE ID1=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE DNATable SET ID2=? WHERE ID2=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            try db.connection.run("UPDATE HealthTable SET OwnerID=? WHERE OwnerID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            for table in ["CitationLinkTable", "MediaLinkTable", "TaskLinkTable", "URLTable", "AddressLinkTable", "DzindeNoteLinkTable", "DzindeTagLinkTable"] {
                try db.connection.run("UPDATE \(table) SET OwnerID=? WHERE OwnerType=0 AND OwnerID=?;", [.int(Int64(keepID)), .int(Int64(dropID))])
            }
            // Append note if non-empty
            let keepNote = try db.connection.queryOne("SELECT Note FROM PersonTable WHERE PersonID=?;", [.int(Int64(keepID))])?.string("Note") ?? ""
            let dropNote = try db.connection.queryOne("SELECT Note FROM PersonTable WHERE PersonID=?;", [.int(Int64(dropID))])?.string("Note") ?? ""
            if !dropNote.isEmpty && dropNote != keepNote {
                let merged = [keepNote, dropNote].filter { !$0.isEmpty }.joined(separator: "\n\n---\n\n")
                try db.connection.run("UPDATE PersonTable SET Note=? WHERE PersonID=?;", [.text(merged), .int(Int64(keepID))])
            }
            try db.connection.run("DELETE FROM PersonTable WHERE PersonID=?;", [.int(Int64(dropID))])
            try joinRepeatedFamilies(in: db, of: keepID)
            // Both may have been linked to the same family, photo or tag.
            try db.connection.run("DELETE FROM ChildTable WHERE ChildID=? AND RecID NOT IN (SELECT MIN(RecID) FROM ChildTable GROUP BY ChildID, FamilyID);", [keep])
            for (table, column) in [("DzindeTagLinkTable", "TagID"), ("DzindeNoteLinkTable", "NoteID"), ("TaskLinkTable", "TaskID")] {
                try db.connection.run("DELETE FROM \(table) WHERE OwnerType=0 AND OwnerID=? AND LinkID NOT IN (SELECT MIN(LinkID) FROM \(table) GROUP BY \(column), OwnerType, OwnerID);", [keep])
            }
            try db.fixPersonFamilyPointers()
            try db.refreshNameYears(for: keepID)
        }
        db.logSyncChange(entityType: "person", localID: dropID, operation: "delete", summary: "Merged into person #\(keepID)")
        db.logSyncChange(entityType: "person", localID: keepID, operation: "update", summary: "Merged person #\(dropID) into #\(keepID)")
    }

    /// Two records of one marriage become one family, with the facts and children of both.
    private static func joinRepeatedFamilies(in db: GenealogyDatabase, of personID: Int) throws {
        let me = SQLiteValue.int(Int64(personID))
        var first: [Int: Int] = [:] // spouse -> family kept
        for f in try db.connection.query("SELECT FamilyID, FatherID, MotherID FROM FamilyTable WHERE FatherID=? OR MotherID=? ORDER BY FamilyID;", [me, me]) {
            let spouse = f.int("FatherID") == personID ? f.int("MotherID") : f.int("FatherID"), id = f.int("FamilyID")
            guard spouse > 0 else { continue }
            guard let kept = first[spouse] else { first[spouse] = id; continue }
            let args: [SQLiteValue] = [.int(Int64(kept)), .int(Int64(id))]
            try db.connection.run("UPDATE EventTable SET OwnerID=? WHERE OwnerType=1 AND OwnerID=?;", args)
            for table in ["CitationLinkTable", "MediaLinkTable", "TaskLinkTable", "URLTable", "AddressLinkTable", "DzindeNoteLinkTable", "DzindeTagLinkTable"] {
                try db.connection.run("UPDATE \(table) SET OwnerID=? WHERE OwnerType=1 AND OwnerID=?;", args)
            }
            try db.connection.run("UPDATE ChildTable SET FamilyID=? WHERE FamilyID=?;", args)
            try db.connection.run("DELETE FROM ChildTable WHERE FamilyID=? AND RecID NOT IN (SELECT MIN(RecID) FROM ChildTable GROUP BY ChildID, FamilyID);", [.int(Int64(kept))])
            try db.connection.run("DELETE FROM FamilyTable WHERE FamilyID=?;", [.int(Int64(id))])
            db.logSyncChange(entityType: "family", localID: id, operation: "delete", summary: "Merged into family #\(kept)")
        }
    }

    public static func markNotDuplicate(in db: GenealogyDatabase, a: Int, b: Int) throws {
        try db.connection.run(
            "INSERT OR IGNORE INTO ExclusionTable (ExclusionType, ID1, ID2, UTCModDate) VALUES (1,?,?,?);",
            [.int(Int64(min(a, b))), .int(Int64(max(a, b))), .double(RMSchema.utcNow())]
        )
    }

    // MARK: - DataClean (Names & Places)

    public static func dataCleanSuggestions(in db: GenealogyDatabase) throws -> [CleanSuggestion] {
        var out: [CleanSuggestion] = []
        // Name checks
        let nameRows = try db.connection.query("SELECT NameID, Given, Surname FROM NameTable;")
        for r in nameRows {
            let nid = r.int("NameID")
            let g = r.string("Given")
            let s = r.string("Surname")
            let cleanG = normalizeSpaces(g)
            var cleanS = normalizeSpaces(s)
            var issues: [String] = []
            if g != cleanG || s != cleanS { issues.append("Extra whitespace") }
            if cleanS.count > 2 && cleanS == cleanS.uppercased() && cleanS.rangeOfCharacter(from: .letters) != nil {
                cleanS = cleanS.capitalized
                issues.append("ALL-CAPS surname")
            }
            if !issues.isEmpty {
                out.append(CleanSuggestion(
                    id: "name-\(nid)",
                    kind: "name",
                    recordID: nid,
                    before: "\(g) \(s)".trimmingCharacters(in: .whitespaces),
                    after: "\(cleanG) \(cleanS)".trimmingCharacters(in: .whitespaces),
                    issue: issues.joined(separator: ", ")
                ))
            }
        }
        // Place checks
        for pl in try db.allPlaces() {
            let cleaned = pl.name
                .split(separator: ",")
                .map { normalizeSpaces(String($0)) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            if cleaned != pl.name {
                out.append(CleanSuggestion(
                    id: "place-\(pl.id)",
                    kind: "place",
                    recordID: pl.id,
                    before: pl.name,
                    after: cleaned,
                    issue: "Comma or spacing formatting"
                ))
            }
        }
        return out
    }

    public static func applyDataClean(in db: GenealogyDatabase, suggestions: [CleanSuggestion]) throws -> Int {
        var fixed = 0
        try db.connection.transaction {
            for item in suggestions {
                if item.kind == "name" {
                    guard let r = try db.connection.queryOne("SELECT Given, Surname FROM NameTable WHERE NameID=?;", [.int(Int64(item.recordID))]) else { continue }
                    let g = normalizeSpaces(r.string("Given"))
                    var s = normalizeSpaces(r.string("Surname"))
                    if s.count > 2 && s == s.uppercased() { s = s.capitalized }
                    try db.connection.update(table: "NameTable", primaryKey: "NameID", id: Int64(item.recordID), values: [
                        "Given": .text(g),
                        "Surname": .text(s)
                    ])
                    fixed += 1
                } else if item.kind == "place" {
                    try db.connection.update(table: "PlaceTable", primaryKey: "PlaceID", id: Int64(item.recordID), values: [
                        "Name": .text(item.after),
                        "Reverse": .text(GenealogyDatabase.reversePlace(item.after))
                    ])
                    fixed += 1
                }
            }
        }
        return fixed
    }

    private static func normalizeSpaces(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Find Everywhere & AI Research Prompt

    public static func findEverywhere(in db: GenealogyDatabase, query rawQuery: String) throws -> [SearchHit] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let like = "%\(q)%"
        var hits: [SearchHit] = []

        for r in try db.connection.query("SELECT OwnerID, Given, Surname, Nickname FROM NameTable WHERE Given LIKE ? OR Surname LIKE ? OR Nickname LIKE ? LIMIT 100;", [.text(like), .text(like), .text(like)]) {
            let pid = r.int("OwnerID")
            let full = [r.string("Given"), r.string("Surname")].filter { !$0.isEmpty }.joined(separator: " ")
            hits.append(SearchHit(id: "name-\(pid)-\(full)", kind: "person", ownerID: pid, whereFound: "Name", title: full, snippet: r.string("Nickname").isEmpty ? full : "\(full) (\"\(r.string("Nickname"))\")"))
        }
        for r in try db.connection.query("SELECT PersonID, Note FROM PersonTable WHERE Note LIKE ? LIMIT 80;", [.text(like)]) {
            let pid = r.int("PersonID")
            let name = try db.personName(pid)
            hits.append(SearchHit(id: "pnote-\(pid)", kind: "person", ownerID: pid, whereFound: "Person Note", title: name, snippet: snippet(r.string("Note"), matching: q)))
        }
        for r in try db.connection.query("SELECT EventID, OwnerType, OwnerID, Details, Note FROM EventTable WHERE Details LIKE ? OR Note LIKE ? LIMIT 80;", [.text(like), .text(like)]) {
            let ot = r.int("OwnerType"), oid = r.int("OwnerID")
            let owner = try db.eventOwnerLabel(ownerType: ot, ownerID: oid)
            let text = r.string("Details").localizedCaseInsensitiveContains(q) ? r.string("Details") : r.string("Note")
            hits.append(SearchHit(id: "ev-\(r.int("EventID"))", kind: ot == 0 ? "person" : "family", ownerID: oid, whereFound: "Fact", title: owner, snippet: snippet(text, matching: q)))
        }
        for r in try db.connection.query("SELECT PlaceID, Name, Note FROM PlaceTable WHERE Name LIKE ? OR Note LIKE ? LIMIT 80;", [.text(like), .text(like)]) {
            hits.append(SearchHit(id: "pl-\(r.int("PlaceID"))", kind: "place", ownerID: r.int("PlaceID"), whereFound: "Place", title: r.string("Name"), snippet: r.string("Note").isEmpty ? r.string("Name") : snippet(r.string("Note"), matching: q)))
        }
        for r in try db.connection.query("SELECT SourceID, Name, Comments FROM SourceTable WHERE Name LIKE ? OR Comments LIKE ? LIMIT 80;", [.text(like), .text(like)]) {
            hits.append(SearchHit(id: "src-\(r.int("SourceID"))", kind: "source", ownerID: r.int("SourceID"), whereFound: "Source", title: r.string("Name"), snippet: snippet(r.string("Comments").isEmpty ? r.string("Name") : r.string("Comments"), matching: q)))
        }
        for r in try db.connection.query("SELECT NoteID, Title, Body FROM DzindeNoteTable WHERE Title LIKE ? OR Body LIKE ? LIMIT 80;", [.text(like), .text(like)]) {
            hits.append(SearchHit(id: "rnote-\(r.int("NoteID"))", kind: "note", ownerID: r.int("NoteID"), whereFound: "Reusable Note", title: r.string("Title"), snippet: snippet(r.string("Body"), matching: q)))
        }
        return hits
    }

    private static func snippet(_ text: String, matching q: String) -> String {
        let clean = text.replacingOccurrences(of: "\n", with: " ")
        guard let range = clean.range(of: q, options: .caseInsensitive) else {
            return String(clean.prefix(120))
        }
        let start = clean.index(range.lowerBound, offsetBy: -35, limitedBy: clean.startIndex) ?? clean.startIndex
        let end = clean.index(range.upperBound, offsetBy: 65, limitedBy: clean.endIndex) ?? clean.endIndex
        return (start > clean.startIndex ? "…" : "") + String(clean[start..<end]) + (end < clean.endIndex ? "…" : "")
    }

    public static func buildResearchPrompt(in db: GenealogyDatabase, personID: Int, goal: String = "Suggest next genealogical research steps and potential record collections.") throws -> String {
        let d = try db.personDetail(personID)
        var lines: [String] = [
            "Genealogical Research Summary for \(d.summary.name)",
            "Goal: \(goal)",
            ""
        ]
        lines.append("Sex: \(d.summary.sex.label) | Status: \(d.summary.living ? "Living" : "Deceased")")
        if !d.facts.isEmpty {
            lines.append("\nKnown Facts:")
            for f in d.facts {
                lines.append("- \(f.typeName): \([f.dateText, f.place, f.description].filter { !$0.isEmpty }.joined(separator: ", "))")
            }
        }
        if !d.parents.isEmpty {
            lines.append("\nParents:")
            for p in d.parents {
                lines.append("- Father: \(p.father?.name ?? "Unknown"), Mother: \(p.mother?.name ?? "Unknown")")
            }
        }
        if !d.spouses.isEmpty {
            lines.append("\nSpouses & Children:")
            for sp in d.spouses {
                lines.append("- Spouse: \(sp.spouse?.name ?? "Unknown")\(sp.marriage != nil ? " (m. \(sp.marriage!.date))" : "")")
                for c in sp.children {
                    lines.append("  • Child: \(c.person.name) (\(c.person.lifespanText))")
                }
            }
        }
        if !d.note.isEmpty {
            lines.append("\nNotes:\n\(d.note)")
        }
        return lines.joined(separator: "\n")
    }
}
