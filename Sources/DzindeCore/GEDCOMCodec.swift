import Foundation

public enum GEDCOMVersion: String, CaseIterable, Sendable {
    case v5_5_1 = "5.5.1"
    case v7 = "7.0"
}

public struct GEDCOMExportOptions: Sendable {
    public var privatizeLiving: Bool = true
    public var excludePrivate: Bool = true
    public var includeNotes: Bool = true
    public var includeSources: Bool = true
    public var includeMedia: Bool = true
    public var version: GEDCOMVersion = .v5_5_1

    public init(privatizeLiving: Bool = true, excludePrivate: Bool = true, includeNotes: Bool = true, includeSources: Bool = true, includeMedia: Bool = true, version: GEDCOMVersion = .v5_5_1) {
        self.version = version
        self.privatizeLiving = privatizeLiving
        self.excludePrivate = excludePrivate
        self.includeNotes = includeNotes
        self.includeSources = includeSources
        self.includeMedia = includeMedia
    }
}

public enum GEDCOMCodec {
    private final class Node {
        let level: Int
        let xref: String?
        let tag: String
        var value: String
        var children: [Node] = []

        init(level: Int, xref: String?, tag: String, value: String) {
            self.level = level
            self.xref = xref
            self.tag = tag
            self.value = value
        }

        func first(_ tag: String) -> Node? { children.first { $0.tag == tag } }
        func all(_ tag: String) -> [Node] { children.filter { $0.tag == tag } }
        func val(_ tag: String, default def: String = "") -> String { first(tag)?.text() ?? def }

        func text() -> String {
            var out = value
            for c in children {
                if c.tag == "CONT" { out += "\n" + c.value }
                else if c.tag == "CONC" { out += c.value }
            }
            return out
        }
    }

    private static let anselMap: [UInt8: Character] = [
        0xA1: "Ł", 0xA2: "Ø", 0xA3: "Đ", 0xA4: "Þ", 0xA5: "Æ", 0xA6: "Œ", 0xA7: "ʹ", 0xA8: "·", 0xA9: "♭",
        0xAA: "®", 0xAB: "±", 0xAC: "Ơ", 0xAD: "Ư", 0xAE: "ʼ", 0xB0: "ʻ", 0xB1: "ł", 0xB2: "ø", 0xB3: "đ",
        0xB4: "þ", 0xB5: "æ", 0xB6: "œ", 0xB7: "ʺ", 0xB8: "ı", 0xB9: "£", 0xBA: "ð", 0xBC: "ơ", 0xBD: "ư",
        0xC0: "°", 0xC1: "ℓ", 0xC2: "℗", 0xC3: "©", 0xC4: "♯", 0xC5: "¿", 0xC6: "¡", 0xCF: "ß"
    ]

    private static let anselCombining: [UInt8: String] = [
        0xE0: "\u{0309}", 0xE1: "\u{0300}", 0xE2: "\u{0301}", 0xE3: "\u{0302}", 0xE4: "\u{0303}", 0xE5: "\u{0304}",
        0xE6: "\u{0306}", 0xE7: "\u{0307}", 0xE8: "\u{0308}", 0xE9: "\u{030C}", 0xEA: "\u{030A}", 0xF0: "\u{0327}",
        0xF1: "\u{0328}", 0xF2: "\u{0323}", 0xF6: "\u{0332}"
    ]

    private static func decodeANSEL(_ data: Data) -> String {
        var out = ""
        var pending = ""
        for b in data {
            if let comb = anselCombining[b] {
                pending += comb
                continue
            }
            if let mapped = anselMap[b] {
                out.append(mapped)
            } else if b < 0x80 {
                out.append(Character(UnicodeScalar(b)))
            } else {
                out.append("")
            }
            if !pending.isEmpty {
                out += pending
                pending = ""
            }
        }
        return out.precomposedStringWithCanonicalMapping
    }

    public static func decodeBytes(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16) ?? String(decoding: data, as: UTF8.self)
        }
        let head = String(decoding: data.prefix(3000), as: UTF8.self).uppercased()
        if head.contains("1 CHAR ANSEL") {
            return decodeANSEL(data)
        }
        if head.contains("1 CHAR ANSI") || head.contains("1 CHAR WINDOWS-1252") || head.contains("1 CHAR CP1252") {
            return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    private static func parseNodes(_ text: String) -> [Node] {
        var roots: [Node] = []
        var stack: [Node] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        let rx = try! NSRegularExpression(pattern: #"^\s*(\d+)\s+(?:(@[^@]+@)\s+)?(\S+)(?: (.*))?$"#)

        for raw in lines {
            if raw.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let ns = raw as NSString
            guard let m = rx.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else {
                stack.last?.value += raw
                continue
            }
            let lvl = Int(ns.substring(with: m.range(at: 1))) ?? 0
            let xref = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : nil
            let rawTag = ns.substring(with: m.range(at: 3)).uppercased()
            let tag = rawTag == "SNOTE" ? "NOTE" : rawTag // GEDCOM 7
            var val = m.range(at: 4).location != NSNotFound ? ns.substring(with: m.range(at: 4)) : ""
            if val.contains("@@") { val = val.replacingOccurrences(of: "@@", with: "@") }
            let node = Node(level: lvl, xref: xref, tag: tag, value: val)
            while let last = stack.last, last.level >= lvl {
                stack.removeLast()
            }
            if let parent = stack.last {
                parent.children.append(node)
            } else {
                roots.append(node)
            }
            stack.append(node)
        }
        return roots
    }

    private static func cleanGedcomDate(_ node: Node?) -> String {
        var s = (node?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // GEDCOM 7 keeps the original wording beside the date. Use it when it says as much as the date does.
        let phrase = node?.val("PHRASE") ?? ""
        if s.isEmpty || RMDate.parse(phrase).kind == "D" { s = phrase.isEmpty ? s : phrase }
        s = s.replacingOccurrences(of: #"@#D[A-Z ]+@\s*"#, with: "", options: .regularExpression)
        if s.hasPrefix("(") && s.hasSuffix(")") {
            s = String(s.dropFirst().dropLast())
        }
        s = s.replacingOccurrences(of: #"\bCAL\b"#, with: "calc", options: [.regularExpression, .caseInsensitive])
        return s
    }

    private static func parseCoordinate(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("N") || s.hasPrefix("E") {
            return Double(s.dropFirst())
        }
        if s.hasPrefix("S") || s.hasPrefix("W") {
            return Double(s.dropFirst()).map { -$0 }
        }
        return Double(s)
    }

    private static func splitGedcomName(_ raw: String) -> (given: String, surname: String, suffix: String) {
        if let s1 = raw.firstIndex(of: "/"), let s2 = raw[raw.index(after: s1)...].firstIndex(of: "/") {
            let given = raw[..<s1].trimmingCharacters(in: .whitespaces)
            let surname = raw[raw.index(after: s1)..<s2].trimmingCharacters(in: .whitespaces)
            let suffix = raw[raw.index(after: s2)...].trimmingCharacters(in: .whitespaces)
            return (given, surname, suffix)
        }
        let parts = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !parts.isEmpty else { return ("", "", "") }
        if parts.count == 1 { return (parts[0], "", "") }
        return (parts.dropLast().joined(separator: " "), parts.last ?? "", "")
    }

    @discardableResult
    public static func importFile(at url: URL, into db: GenealogyDatabase, setLivingAfter: Bool = true) throws -> ImportReport {
        let data = try Data(contentsOf: url)
        return try importText(decodeBytes(data), into: db, setLivingAfter: setLivingAfter, mediaFolder: url.deletingLastPathComponent())
    }

    @discardableResult
    public static func importText(_ text: String, into db: GenealogyDatabase, setLivingAfter: Bool = true, mediaFolder: URL? = nil) throws -> ImportReport {
        let roots = parseNodes(text)
        guard roots.contains(where: { $0.tag == "HEAD" || $0.tag == "INDI" }) else { throw DzindeError.importFailed("This isn't a GEDCOM file.") }
        var report = ImportReport()

        var noteByXref: [String: (id: Int, text: String)] = [:]
        var repoByXref: [String: Int] = [:]
        var sourceByXref: [String: Int] = [:]
        var mediaByXref: [String: Int] = [:]
        var webByXref: [String: (url: String, title: String)] = [:]
        var personByXref: [String: Int] = [:]
        var skippedTags: [String: Int] = [:]
        var pedigreeKind: [String: ChildRelationship] = [:] // "personID|@F1@" -> adopted, foster…
        var witnesses: [(event: Int, type: Int, node: Node)] = []
        var associations: [(person: Int, node: Node)] = []

        let factTypes = try db.factTypes()
        var factByTag: [String: Int] = [:]
        for ft in factTypes where !ft.gedcomTag.isEmpty && ft.gedcomTag != "EVEN" {
            let key = "\(ft.ownerType)|\(ft.gedcomTag.uppercased())"
            if factByTag[key] == nil { factByTag[key] = ft.id }
        }
        factByTag["0|INIL"] = 39 // LDS initiatory in GEDCOM 7

        func isPrivate(_ n: Node) -> Bool { ["privacy", "private", "confidential"].contains { n.val("RESN").lowercased().contains($0) } }
        func relationship(_ n: Node?) -> ChildRelationship? {
            let words = [n?.val("PHRASE") ?? "", n?.value ?? ""].map { $0.lowercased() }
            return words.lazy.compactMap { w in ChildRelationship.allCases.first { $0.label.lowercased() == w } }.first
        }

        func resolveNoteText(_ nodes: [Node]) -> (plain: String, linkedNoteIDs: [Int]) {
            var parts: [String] = []
            var linkedIDs: [Int] = []
            for n in nodes {
                let raw = n.text().trimmingCharacters(in: .whitespacesAndNewlines)
                if raw.hasPrefix("@") && raw.hasSuffix("@"), let found = noteByXref[raw] {
                    parts.append(found.text)
                    linkedIDs.append(found.id)
                } else if !raw.isEmpty {
                    parts.append(raw)
                }
            }
            return (parts.joined(separator: "\n\n"), linkedIDs)
        }
        func notes(_ n: Node, for owner: OwnerType, _ id: Int) throws {
            for nid in resolveNoteText(n.all("NOTE")).linkedNoteIDs { try db.linkReusableNote(noteID: nid, ownerType: owner, ownerID: id) }
        }
        func templateFields(_ n: Node) -> [String: String] {
            Dictionary((n.first("_TMPLT")?.all("FIELD") ?? []).map { ($0.val("NAME"), $0.val("VALUE")) }, uniquingKeysWith: { a, _ in a })
        }

        func attachCitations(_ nodes: [Node], ownerType: OwnerType, ownerID: Int) throws {
            for s in nodes {
                let xref = s.value.trimmingCharacters(in: .whitespaces)
                let sid: Int
                if let known = sourceByXref[xref] { sid = known }
                else if !xref.isEmpty && !xref.hasPrefix("@") { // the source is written out in place
                    let title = s.text().trimmingCharacters(in: .whitespacesAndNewlines)
                    sid = try sourceByXref[title] ?? db.saveSource(name: title, fields: ["Footnote": title, "ShortFootnote": title, "Bibliography": title])
                    if sourceByXref[title] == nil { report.sources += 1 }
                    sourceByXref[title] = sid
                } else { continue }
                let page = s.val("PAGE")
                var fields = templateFields(s)
                if !page.isEmpty { fields["Page"] = page }
                let date = RMDate.format(RMDate.encode(cleanGedcomDate(s.first("DATA")?.first("DATE"))))
                if !date.isEmpty { fields["Date"] = date }
                let cid = try db.addCitation(
                    sourceID: sid, ownerType: ownerType, ownerID: ownerID, citationName: page, fields: fields,
                    quality: ["3": "OPD", "2": "DSI", "1": "AUI"][s.val("QUAY")] ?? "~~~",
                    comments: resolveNoteText(s.all("NOTE")).plain, actualText: (s.first("DATA") ?? s).val("TEXT"))
                report.citations += 1
                try attachMedia(s.all("OBJE"), ownerType: .citation, ownerID: cid)
            }
        }

        func mediaTitle(_ n: Node) -> String { n.val("TITL").nilIfEmpty ?? n.first("FILE")?.val("TITL") ?? "" }
        func isWebAddress(_ s: String) -> Bool { s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") }
        func addMedia(_ n: Node) throws -> Int {
            let file = n.val("FILE")
            report.media += 1
            return try db.addMedia(filePath: locateMedia(file, near: mediaFolder), caption: mediaTitle(n), mediaType: .guess(file: file),
                                   description: resolveNoteText(n.all("NOTE")).plain)
        }
        func attachMedia(_ nodes: [Node], ownerType: OwnerType, ownerID: Int) throws {
            for (idx, ob) in nodes.enumerated() {
                let xref = ob.value.trimmingCharacters(in: .whitespaces)
                let web = webByXref[xref] ?? (isWebAddress(ob.val("FILE")) ? (ob.val("FILE"), mediaTitle(ob)) : nil)
                if let web {
                    try db.addWebTag(ownerType: ownerType, ownerID: ownerID, name: web.title.nilIfEmpty ?? web.url, url: web.url)
                } else if let mid = try mediaByXref[xref] ?? (ob.first("FILE") != nil ? addMedia(ob) : nil) {
                    try db.linkMedia(mediaID: mid, ownerType: ownerType, ownerID: ownerID, isPrimary: idx == 0)
                }
            }
        }

        func importEvent(_ child: Node, _ owner: OwnerType, _ ownerID: Int) throws {
            var desc = child.value == "Y" ? "" : child.text()
            let kind = child.val("TYPE")
            let type: Int
            if child.tag == "EVEN" || child.tag == "FACT" {
                type = try db.factTypeID(named: kind.nilIfEmpty ?? "Miscellaneous", ownerType: owner)
            } else if let known = factByTag["\(owner.rawValue)|\(child.tag)"] {
                type = known
                if desc.isEmpty { desc = kind }
            } else {
                skippedTags[child.tag, default: 0] += 1
                return
            }
            if child.tag == "DEAT", let cause = child.first("CAUS")?.text(), !cause.isEmpty {
                desc = desc.isEmpty ? cause : "\(desc) (\(cause))"
            }
            let placNode = child.first("PLAC"), addr = child.first("ADDR")
            var place = placNode?.text() ?? ""
            var details = addr?.text().replacingOccurrences(of: "\n", with: ", ") ?? ""
            if place.isEmpty, let addr {
                place = ["CITY", "STAE", "CTRY"].map { addr.val($0) }.filter { !$0.isEmpty }.joined(separator: ", ")
                if place.isEmpty { place = details; details = "" }
            }
            if let map = placNode?.first("MAP"), let lat = parseCoordinate(map.val("LATI")), let lon = parseCoordinate(map.val("LONG")), !place.isEmpty {
                try db.getOrCreatePlace(place, latitude: lat, longitude: lon)
            }
            let more = [("Age", child.val("AGE")), ("Husband's age", child.first("HUSB")?.val("AGE") ?? ""), ("Wife's age", child.first("WIFE")?.val("AGE") ?? ""),
                        ("Agency", child.val("AGNC")), ("Cause", child.tag == "DEAT" ? "" : child.val("CAUS"))].filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1)" }
            let eid = try db.addFact(ownerType: owner, ownerID: ownerID, factTypeID: type, date: cleanGedcomDate(child.first("DATE")), place: place, placeDetails: details,
                                     description: desc, note: ([resolveNoteText(child.all("NOTE")).plain] + more).filter { !$0.isEmpty }.joined(separator: "\n"),
                                     isPrivate: isPrivate(child))
            report.events += 1
            try notes(child, for: .event, eid)
            try attachCitations(child.all("SOUR"), ownerType: .event, ownerID: eid)
            try attachMedia(child.all("OBJE"), ownerType: .event, ownerID: eid)
            for w in child.all("_SHAR") + child.all("ASSO") { witnesses.append((eid, type, w)) }
        }

        try db.connection.transaction {
            // 1. Shared notes
            for n in roots where n.tag == "NOTE" {
                guard let xref = n.xref else { continue }
                let body = n.text().trimmingCharacters(in: .whitespacesAndNewlines)
                let title = body.split(separator: "\n").first.map { String($0.prefix(64)) } ?? "Note \(xref)"
                noteByXref[xref] = (try db.saveReusableNote(title: title, category: "GEDCOM Note", body: body), body)
                report.notes += 1
            }

            // 2. Repositories
            for n in roots where n.tag == "REPO" {
                guard let xref = n.xref else { continue }
                let addr = n.first("ADDR")
                repoByXref[xref] = try db.saveAddress(
                    addressType: 1, name: n.val("NAME", default: xref), street1: addr?.val("ADR1").nilIfEmpty ?? addr?.text() ?? "",
                    city: addr?.val("CITY") ?? "", state: addr?.val("STAE") ?? "", zip: addr?.val("POST") ?? "", country: addr?.val("CTRY") ?? "",
                    phone: n.val("PHON"), email: n.val("EMAIL"), url: n.val("WWW"), note: resolveNoteText(n.all("NOTE")).plain)
            }

            // 3. Media
            for n in roots where n.tag == "OBJE" {
                guard let xref = n.xref else { continue }
                if isWebAddress(n.val("FILE")) { webByXref[xref] = (n.val("FILE"), mediaTitle(n)) } else { mediaByXref[xref] = try addMedia(n) }
            }

            // 4. Sources
            let templates = try db.allSourceTemplates()
            for n in roots where n.tag == "SOUR" {
                guard let xref = n.xref else { continue }
                let title = n.val("TITL").nilIfEmpty ?? n.val("ABBR").nilIfEmpty ?? xref
                let author = n.val("AUTH"), publisher = n.val("PUBL")
                let templateName = n.first("_TMPLT")?.val("TNAME") ?? ""
                let template = templates.first { !templateName.isEmpty && $0.name == templateName }?.id ?? 0
                var fields = templateFields(n)
                if template == 0 {
                    let standard = [author, title, publisher].filter { !$0.isEmpty }.joined(separator: ", ")
                    fields = ["Author": author, "Publisher": publisher, "Footnote": n.val("_FOOT").nilIfEmpty ?? standard,
                              "ShortFootnote": n.val("_SHORT").nilIfEmpty ?? n.val("ABBR").nilIfEmpty ?? title,
                              "Bibliography": n.val("_BIBL").nilIfEmpty ?? standard].filter { !$0.value.isEmpty }
                }
                let sid = try db.saveSource(name: title, templateID: template, fields: fields, refNumber: n.val("REFN"), actualText: n.val("TEXT"),
                                            comments: resolveNoteText(n.all("NOTE")).plain)
                sourceByXref[xref] = sid
                try notes(n, for: .source, sid)
                try attachMedia(n.all("OBJE"), ownerType: .source, ownerID: sid)
                for r in n.all("REPO") {
                    if let rid = repoByXref[r.value.trimmingCharacters(in: .whitespaces)] { try db.linkRepository(addressID: rid, sourceID: sid, callNumber: r.val("CALN")) }
                }
                report.sources += 1
            }

            // 5. People
            let personStructure: Set<String> = ["NAME", "SEX", "FAMC", "FAMS", "NOTE", "SOUR", "OBJE", "CHAN", "CREA", "_UID", "UID", "RIN", "RFN", "RESN", "SUBM", "ASSO"]
            for n in roots where n.tag == "INDI" {
                guard let xref = n.xref else { continue }
                let sex: Sex = ["M": .male, "F": .female][n.val("SEX").uppercased()] ?? .unknown
                let names = n.all("NAME")
                let uid = n.val("_UID").nilIfEmpty ?? n.val("UID").nilIfEmpty
                func parts(_ name: Node?) -> (given: String, surname: String, suffix: String) {
                    let split = splitGedcomName(name?.value ?? "")
                    return (name?.val("GIVN").nilIfEmpty ?? split.given, name?.val("SURN").nilIfEmpty ?? split.surname, name?.val("NSFX").nilIfEmpty ?? split.suffix)
                }
                let main = parts(names.first)
                let pid = try db.addPerson(given: main.given, surname: main.surname, sex: sex, prefix: names.first?.val("NPFX") ?? "", suffix: main.suffix,
                                           nickname: names.first?.val("NICK") ?? "", note: resolveNoteText(n.all("NOTE")).plain, uniqueID: uid)
                personByXref[xref] = pid
                report.people += 1
                if isPrivate(n) { try db.connection.update(table: "PersonTable", primaryKey: "PersonID", id: Int64(pid), values: ["IsPrivate": .int(1)]) }
                try notes(n, for: .person, pid)

                for (i, name) in names.enumerated() {
                    let note = resolveNoteText(name.all("NOTE")).plain
                    let nameID: Int
                    if i == 0 {
                        nameID = try db.primaryNameRow(for: pid)?.int("NameID") ?? 0
                        if !note.isEmpty { try db.connection.update(table: "NameTable", primaryKey: "NameID", id: Int64(nameID), values: ["Note": .text(note)]) }
                    } else {
                        let own = parts(name)
                        let kind = (name.first("TYPE")?.val("PHRASE").nilIfEmpty ?? name.val("TYPE")).lowercased()
                        let words: [(String, NameKind)] = [("aka", .aka), ("maiden", .maiden), ("married", .married), ("birth", .birth), ("immigrant", .immigrant)]
                        let type = NameKind.allCases.first { $0.label.lowercased() == kind } ?? words.first { kind.contains($0.0) }?.1 ?? .aka
                        nameID = try db.saveName(ownerID: pid, given: own.given, surname: own.surname, prefix: name.val("NPFX"), suffix: own.suffix,
                                                 nickname: name.val("NICK"), nameType: type, isPrimary: false, note: note)
                    }
                    try attachCitations(name.all("SOUR"), ownerType: .name, ownerID: nameID)
                }

                for famc in n.all("FAMC") {
                    if let kind = relationship(famc.first("PEDI")), kind != .birth { pedigreeKind["\(pid)|\(famc.value.trimmingCharacters(in: .whitespaces))"] = kind }
                }
                try attachCitations(n.all("SOUR"), ownerType: .person, ownerID: pid)
                try attachMedia(n.all("OBJE"), ownerType: .person, ownerID: pid)
                for a in n.all("ASSO") { associations.append((pid, a)) }
                for child in n.children where !personStructure.contains(child.tag) { try importEvent(child, .person, pid) }
            }

            // 6. Families
            let familyStructure: Set<String> = ["HUSB", "WIFE", "CHIL", "NOTE", "SOUR", "OBJE", "CHAN", "CREA", "_UID", "UID", "RIN", "RESN", "SUBM"]
            for n in roots where n.tag == "FAM" {
                let fid = try db.addFamily(fatherID: personByXref[n.val("HUSB")] ?? 0, motherID: personByXref[n.val("WIFE")] ?? 0)
                report.families += 1
                for ch in n.all("CHIL") {
                    if let cid = personByXref[ch.value.trimmingCharacters(in: .whitespaces)] {
                        let kind = pedigreeKind["\(cid)|\(n.xref ?? "")"] ?? .birth
                        try db.linkChild(familyID: fid, childID: cid, relFather: relationship(ch.first("_FREL")) ?? kind, relMother: relationship(ch.first("_MREL")) ?? kind)
                    }
                }
                try db.connection.update(table: "FamilyTable", primaryKey: "FamilyID", id: Int64(fid),
                                         values: ["Note": .text(resolveNoteText(n.all("NOTE")).plain), "IsPrivate": .int(isPrivate(n) ? 1 : 0)])
                try notes(n, for: .family, fid)
                try attachCitations(n.all("SOUR"), ownerType: .family, ownerID: fid)
                try attachMedia(n.all("OBJE"), ownerType: .family, ownerID: fid)
                for child in n.children where !familyStructure.contains(child.tag) { try importEvent(child, .family, fid) }
            }

            // 7. Links between people, now that everyone exists
            func role(_ n: Node) -> String {
                let r = n.first("ROLE")
                let word = r?.val("PHRASE").nilIfEmpty ?? r?.value.nilIfEmpty ?? n.val("RELA")
                return ["WITN": "Witness", "GODP": "Godparent", "OFFICIATOR": "Officiant", "CLERGY": "Clergy", "FRIEND": "Friend", "NGHBR": "Neighbour"][word] ?? word
            }
            for w in witnesses {
                let person = personByXref[w.node.value.trimmingCharacters(in: .whitespaces)] ?? 0
                let name = splitGedcomName(w.node.val("PHRASE").nilIfEmpty ?? w.node.val("NAME"))
                guard person > 0 || !(name.given + name.surname).isEmpty else { continue }
                try db.addWitness(eventID: w.event, personID: person, roleID: db.roleID(named: role(w.node), eventType: w.type),
                                  given: person > 0 ? "" : name.given, surname: person > 0 ? "" : name.surname, note: resolveNoteText(w.node.all("NOTE")).plain)
            }
            for a in associations {
                if let other = personByXref[a.node.value.trimmingCharacters(in: .whitespaces)] {
                    try db.addAssociation(personID: a.person, otherID: other, role: role(a.node), note: resolveNoteText(a.node.all("NOTE")).plain)
                }
            }
        }

        for (tag, count) in skippedTags.sorted(by: { $0.key < $1.key }) {
            report.warnings.append("\(count) \(tag) entr\(count == 1 ? "y was" : "ies were") not recognised and not imported.")
        }

        if setLivingAfter {
            _ = try AnalysisTools.setLivingFlags(in: db, only: Set(personByXref.values))
        }
        return report
    }

    private static let attributeTags: Set<String> = ["CAST", "DSCR", "EDUC", "NATI", "OCCU", "PROP", "RELI", "RESI", "SSN", "TITL"]
    /// Events GEDCOM 7 defines. Anything else is written as EVEN with a TYPE.
    private static let version7Events: Set<String> = [
        "BIRT", "CHR", "DEAT", "BURI", "CREM", "ADOP", "BAPM", "BARM", "BASM", "BLES", "CHRA", "CONF", "FCOM", "NATU", "EMIG", "IMMI", "CENS", "PROB", "WILL",
        "GRAD", "RETI", "ORDN", "ANUL", "DIV", "DIVF", "ENGA", "MARB", "MARC", "MARL", "MARR", "MARS"
    ]

    public static func export(from db: GenealogyDatabase, personIDs: [Int]? = nil, options: GEDCOMExportOptions = GEDCOMExportOptions()) throws -> String {
        let tree = try TreeSnapshot(db)
        let is7 = options.version == .v7
        let preparer = try db.settings().preparer.name
        let df = DateFormatter()
        df.dateFormat = "d MMM yyyy"
        df.locale = Locale(identifier: "en_US_POSIX")

        var lines: [String] = []
        /// One value, however many lines it holds. User text can never start a record of its own.
        func line(_ level: Int, _ tag: String, _ text: String = "") {
            let parts = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
            for (i, part) in parts.enumerated() {
                var lead = i == 0 ? "\(level) \(tag)" : "\(level + 1) CONT"
                var rest = Substring(is7 ? (part.hasPrefix("@") ? "@" + part : part) : part.replacingOccurrences(of: "@", with: "@@"))
                while !is7, rest.utf8.count > 230 { // 5.5.1 allows 255 characters a line, and no break beside a space
                    var end = rest.index(rest.startIndex, offsetBy: 230, limitedBy: rest.endIndex) ?? rest.endIndex
                    while rest[..<end].utf8.count > 230 { end = rest.index(before: end) }
                    let widest = end
                    while end > rest.startIndex, end < rest.endIndex, " @".contains(rest[end]) || " @".contains(rest[rest.index(before: end)]) { end = rest.index(before: end) }
                    if end == rest.startIndex { end = widest }
                    lines.append("\(lead) \(rest[..<end])")
                    rest = rest[end...]
                    lead = "\(level + 1) CONC"
                }
                lines.append(rest.isEmpty ? lead : "\(lead) \(rest)")
            }
        }
        func field(_ level: Int, _ tag: String, _ text: String) { if !text.isEmpty { line(level, tag, text) } }
        func pointer(_ level: Int, _ tag: String, _ xref: String) { lines.append("\(level) \(tag) @\(xref)@") }
        func date(_ level: Int, _ raw: String) {
            var value = RMDate.gedcom(raw)
            guard !value.isEmpty else { return }
            guard is7 else { return line(level, "DATE", value) }
            let original = value
            if value.hasPrefix("(") { value = "" }
            value = value.replacingOccurrences(of: "B.C.", with: "BCE")
            while let r = value.range(of: #"\d+/\d\d"#, options: .regularExpression) { // 1750/51 is written as 1751
                value.replaceSubrange(r, with: String((Int(value[r].prefix { $0 != "/" }) ?? 0) + 1))
            }
            line(level, "DATE", value)
            if value.isEmpty { line(level + 1, "PHRASE", String(original.dropFirst().dropLast())) }
            else if original.contains("/") { line(level + 1, "PHRASE", original) }
        }

        // Never point at a record this file leaves out.
        let keepPrivate = !options.excludePrivate
        let selected = personIDs.map(Set.init)
        let exportedPeople = Set(tree.people.filter { (keepPrivate || !$0.bool("IsPrivate")) && selected?.contains($0.int("PersonID")) != false }.map { $0.int("PersonID") })
        let livingPeople = options.privatizeLiving ? Set(tree.people.filter { $0.bool("Living") }.map { $0.int("PersonID") }) : []
        let sources = options.includeSources ? try db.allSources().filter { keepPrivate || !$0.isPrivate } : []
        let exportedSources = Set(sources.map(\.id))
        let coordinates = Dictionary(uniqueKeysWithValues: try db.allPlaces().filter(\.hasCoordinates).map { ($0.id, ($0.latitude, $0.longitude)) })
        let families = tree.families.filter { keepPrivate || !$0.bool("IsPrivate") }
        let exportedFamilies = Set(families.map { $0.int("FamilyID") })
        var usedNotes = Set<Int>(), usedMedia = Set<Int>()

        func emitNotes(_ level: Int, _ text: String, _ owner: TreeSnapshot.Owner) {
            guard options.includeNotes else { return }
            field(level, "NOTE", tree.ownNote(text, owner))
            for id in tree.noteLinks[owner] ?? [] where keepPrivate || tree.notes[id]?.isPrivate == false {
                usedNotes.insert(id)
                pointer(level, is7 ? "SNOTE" : "NOTE", "N\(id)")
            }
        }
        func emitMedia(_ level: Int, _ owner: TreeSnapshot.Owner) {
            guard options.includeMedia else { return }
            for m in (tree.mediaLinks[owner] ?? []).compactMap({ tree.media[$0.int("MediaID")] }) where !m.fullPath.isEmpty {
                if is7 {
                    usedMedia.insert(m.id)
                    pointer(level, "OBJE", "O\(m.id)")
                } else {
                    line(level, "OBJE")
                    line(level + 1, "FILE", m.fullPath)
                    field(level + 2, "FORM", (m.mediaFile as NSString).pathExtension.lowercased())
                    field(level + 1, "TITL", m.caption)
                }
            }
        }
        func emitTemplate(_ level: Int, _ name: String?, _ fields: [String: String]) {
            line(level, "_TMPLT")
            if let name { line(level + 1, "TNAME", name) }
            for (k, v) in fields.sorted(by: { $0.key < $1.key }) where !v.isEmpty {
                line(level + 1, "FIELD")
                line(level + 2, "NAME", k)
                line(level + 2, "VALUE", v)
            }
        }
        func emitCitations(_ level: Int, _ owner: TreeSnapshot.Owner) {
            for c in tree.citations[owner] ?? [] where exportedSources.contains(c.int("SourceID")) && (keepPrivate || !c.bool("IsPrivate")) {
                pointer(level, "SOUR", "S\(c.int("SourceID"))")
                var fields = GenealogyDatabase.xmlToFields(c.string("Fields"))
                let page = fields.removeValue(forKey: "Page") ?? ""
                field(level + 1, "PAGE", page.nilIfEmpty ?? c.string("CitationName"))
                let when = RMDate.encode(fields.removeValue(forKey: "Date") ?? ""), text = c.string("ActualText")
                if when != "." || !text.isEmpty {
                    line(level + 1, "DATA")
                    date(level + 2, when)
                    field(level + 2, "TEXT", text)
                }
                if let quay = ["OPD": 3, "DSI": 2, "AUI": 1][c.string("Quality")] { line(level + 1, "QUAY", "\(quay)") }
                if fields.contains(where: { !$0.value.isEmpty }) { emitTemplate(level + 1, nil, fields) }
                let own = TreeSnapshot.Owner(.citation, c.int("CitationID"))
                emitNotes(level + 1, c.string("Comments"), own)
                emitMedia(level + 1, own)
            }
        }
        func emitRole(_ level: Int, _ role: String) {
            guard is7 else { return line(level, "ROLE", role) }
            if let known = ["witness": "WITN", "godparent": "GODP", "officiant": "OFFICIATOR", "clergy": "CLERGY"][role.lowercased()] { return line(level, "ROLE", known) }
            line(level, "ROLE", "OTHER")
            line(level + 1, "PHRASE", role)
        }

        func emitEvent(_ f: SQLiteRow, _ owner: OwnerType) {
            if f.bool("IsPrivate") && !keepPrivate { return }
            let id = f.int("EventID"), type = tree.factTypes[f.int("EventType")]
            var tag = type?.gedcomTag.nilIfEmpty ?? "EVEN"
            let isAttribute = Self.attributeTags.contains(tag) && (owner == .person || tag == "RESI")
            if tag.hasPrefix("_") || (is7 && !isAttribute && !Self.version7Events.contains(tag)) { tag = "EVEN" }
            let description = f.string("Details"), when = f.string("Date"), place = tree.placeNames[f.int("PlaceID")] ?? ""
            if tag == "EVEN" {
                line(1, tag, description)
                line(2, "TYPE", type?.name.nilIfEmpty ?? "Miscellaneous")
            } else if is7 && !isAttribute { // GEDCOM 7 events carry no text of their own
                line(1, tag, description.isEmpty && RMDate.gedcom(when).isEmpty && place.isEmpty ? "Y" : "")
                field(2, "TYPE", description)
            } else {
                line(1, tag, description.isEmpty && RMDate.gedcom(when).isEmpty && place.isEmpty && !isAttribute ? "Y" : description)
            }
            date(2, when)
            if !place.isEmpty {
                line(2, "PLAC", place)
                if let (lat, lon) = coordinates[f.int("PlaceID")] {
                    line(3, "MAP")
                    line(4, "LATI", (lat >= 0 ? "N" : "S") + String(format: "%.6f", abs(lat)))
                    line(4, "LONG", (lon >= 0 ? "E" : "W") + String(format: "%.6f", abs(lon)))
                }
            }
            field(2, "ADDR", tree.placeNames[f.int("SiteID")] ?? "")
            if f.bool("IsPrivate") { line(2, "RESN", is7 ? "PRIVACY" : "privacy") }
            for w in tree.witnesses[id] ?? [] {
                let person = w.int("PersonID"), name = [w.string("Given"), w.string("Surname").nilIfEmpty.map { "/\($0)/" } ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
                if person > 0 ? exportedPeople.contains(person) : !name.isEmpty {
                    if person > 0 { pointer(2, is7 ? "ASSO" : "_SHAR", "I\(person)") }
                    else if is7 { pointer(2, "ASSO", "VOID"); line(3, "PHRASE", name) }
                    else { line(2, "_SHAR"); line(3, "NAME", name) }
                    emitRole(3, w.string("RoleName", default: "Witness"))
                }
            }
            let own = TreeSnapshot.Owner(.event, id)
            emitNotes(2, f.string("Note"), own)
            emitCitations(2, own)
            emitMedia(2, own)
        }

        line(0, "HEAD")
        if is7 {
            line(1, "GEDC")
            line(2, "VERS", "7.0")
        }
        line(1, "SOUR", "DZINDE")
        line(2, "VERS", "2.0")
        line(2, "NAME", "Dzinde")
        line(1, "DATE", df.string(from: Date()).uppercased())
        pointer(1, "SUBM", "SUBM1")
        if !is7 {
            line(1, "GEDC")
            line(2, "VERS", "5.5.1")
            line(2, "FORM", "LINEAGE-LINKED")
            line(1, "CHAR", "UTF-8")
        }
        lines.append("0 @SUBM1@ SUBM")
        line(1, "NAME", preparer.nilIfEmpty ?? "Dzinde Researcher")

        for p in tree.people where exportedPeople.contains(p.int("PersonID")) {
            let pid = p.int("PersonID"), owner = TreeSnapshot.Owner(.person, pid)
            let names = (tree.names[pid] ?? []).filter { keepPrivate || !$0.bool("IsPrivate") }
            lines.append("0 @I\(pid)@ INDI")
            let sex = [0: "M", 1: "F"][p.int("Sex")] ?? "U"
            if livingPeople.contains(pid) {
                line(1, "NAME", "Living /\(names.first?.string("Surname") ?? "")/")
                line(1, "SEX", sex)
            } else {
                for n in names {
                    let suffix = n.string("Suffix")
                    line(1, "NAME", "\(n.string("Given")) /\(n.string("Surname"))/\(suffix.isEmpty ? "" : " \(suffix)")".trimmingCharacters(in: .whitespaces))
                    for (tag, column) in [("NPFX", "Prefix"), ("GIVN", "Given"), ("NICK", "Nickname"), ("SURN", "Surname"), ("NSFX", "Suffix")] { field(2, tag, n.string(column)) }
                    if !n.bool("IsPrimary"), let kind = NameKind(rawValue: n.int("NameType")) {
                        if !is7 { line(2, "TYPE", kind.label) }
                        else if let known = [NameKind.aka: "AKA", .birth: "BIRTH", .immigrant: "IMMIGRANT", .maiden: "MAIDEN", .married: "MARRIED"][kind] { line(2, "TYPE", known) }
                        else { line(2, "TYPE", "OTHER"); line(3, "PHRASE", kind.label) }
                    }
                    let own = TreeSnapshot.Owner(.name, n.int("NameID"))
                    emitNotes(2, n.string("Note"), own)
                    emitCitations(2, own)
                }
                line(1, "SEX", sex)
                field(1, is7 ? "UID" : "_UID", p.string("UniqueID"))
                if p.bool("IsPrivate") { line(1, "RESN", is7 ? "PRIVACY" : "privacy") }
                for f in tree.facts[owner] ?? [] { emitEvent(f, .person) }
                for a in tree.associations[pid] ?? [] where exportedPeople.contains(a.int("ID2")) {
                    pointer(1, "ASSO", "I\(a.int("ID2"))")
                    let role = a.string("Role2").nilIfEmpty ?? a.string("TypeName", default: "Association")
                    if is7 { emitRole(2, role) } else { line(2, "RELA", role) }
                    if options.includeNotes { field(2, "NOTE", a.string("Note")) }
                }
                emitNotes(1, p.string("Note"), owner)
                emitCitations(1, owner)
                emitMedia(1, owner)
            }
            for c in tree.parentsOf[pid] ?? [] where exportedFamilies.contains(c.int("FamilyID")) && (keepPrivate || !c.bool("IsPrivate")) {
                pointer(1, "FAMC", "F\(c.int("FamilyID"))")
                guard let kind = ChildRelationship(rawValue: c.int("RelFather")), kind != .birth else { continue }
                if !is7 { line(2, "PEDI", kind.label.lowercased()) }
                else if kind == .adopted || kind == .foster { line(2, "PEDI", kind.label.uppercased()) }
                else { line(2, "PEDI", "OTHER"); line(3, "PHRASE", kind.label) }
            }
            for f in tree.familiesOf[pid] ?? [] where exportedFamilies.contains(f) { pointer(1, "FAMS", "F\(f)") }
        }

        for f in families {
            let fid = f.int("FamilyID"), couple = [f.int("FatherID"), f.int("MotherID")], owner = TreeSnapshot.Owner(.family, fid)
            let kids = (tree.childrenOf[fid] ?? []).filter { exportedPeople.contains($0.int("ChildID")) && (keepPrivate || !$0.bool("IsPrivate")) }
            if exportedPeople.isDisjoint(with: couple) && kids.isEmpty { continue }
            lines.append("0 @F\(fid)@ FAM")
            if exportedPeople.contains(couple[0]) { pointer(1, "HUSB", "I\(couple[0])") }
            if exportedPeople.contains(couple[1]) { pointer(1, "WIFE", "I\(couple[1])") }
            for k in kids {
                pointer(1, "CHIL", "I\(k.int("ChildID"))")
                if k.int("RelFather") != k.int("RelMother") { // RootsMagic's way of telling the two apart
                    line(2, "_FREL", ChildRelationship(rawValue: k.int("RelFather"))?.label ?? "Unknown")
                    line(2, "_MREL", ChildRelationship(rawValue: k.int("RelMother"))?.label ?? "Unknown")
                }
            }
            if livingPeople.isDisjoint(with: couple) {
                if f.bool("IsPrivate") { line(1, "RESN", is7 ? "PRIVACY" : "privacy") }
                for e in tree.facts[owner] ?? [] { emitEvent(e, .family) }
                emitNotes(1, f.string("Note"), owner)
                emitCitations(1, owner)
                emitMedia(1, owner)
            }
        }

        var usedRepositories = Set<Int>()
        for src in sources {
            lines.append("0 @S\(src.id)@ SOUR")
            line(1, "TITL", src.name)
            let author = src.fields["Author"] ?? "", publisher = src.fields["Publisher"] ?? ""
            if src.templateID > 0 {
                emitTemplate(1, src.templateName, src.fields)
            } else {
                field(1, "AUTH", author)
                field(1, "PUBL", publisher)
                let standard = [author, src.name, publisher].filter { !$0.isEmpty }.joined(separator: ", ")
                for (tag, key, usual) in [("_FOOT", "Footnote", standard), ("_SHORT", "ShortFootnote", src.name), ("_BIBL", "Bibliography", standard)] {
                    if let own = src.fields[key], own != usual { field(1, tag, own) }
                }
            }
            field(1, "REFN", src.refNumber)
            field(1, "TEXT", src.actualText)
            for r in tree.repositoriesOf[src.id] ?? [] {
                usedRepositories.insert(r.int("AddressID"))
                pointer(1, "REPO", "R\(r.int("AddressID"))")
                field(2, "CALN", r.string("Details"))
            }
            let owner = TreeSnapshot.Owner(.source, src.id)
            emitNotes(1, src.comments, owner)
            emitMedia(1, owner)
        }

        for r in try db.allAddresses(type: 1) where usedRepositories.contains(r.id) {
            lines.append("0 @R\(r.id)@ REPO")
            line(1, "NAME", r.name.nilIfEmpty ?? "Repository")
            if !(r.street1 + r.city + r.state + r.zip + r.country).isEmpty {
                line(1, "ADDR", r.street1)
                for (tag, value) in [("CITY", r.city), ("STAE", r.state), ("POST", r.zip), ("CTRY", r.country)] { field(2, tag, value) }
            }
            for (tag, value) in [("PHON", r.phone), ("EMAIL", r.email), ("WWW", r.url)] { field(1, tag, value) }
            if options.includeNotes { field(1, "NOTE", r.note) }
        }
        for m in usedMedia.sorted().compactMap({ tree.media[$0] }) {
            lines.append("0 @O\(m.id)@ OBJE")
            line(1, "FILE", URL(fileURLWithPath: m.fullPath).absoluteString)
            line(2, "FORM", MediaKind.mimeType(of: m.mediaFile))
            field(2, "TITL", m.caption)
            if options.includeNotes { field(1, "NOTE", m.description) }
        }
        for n in usedNotes.sorted().compactMap({ tree.notes[$0] }) {
            line(0, "@N\(n.id)@ \(is7 ? "SNOTE" : "NOTE")", n.body)
        }

        line(0, "TRLR")
        return lines.joined(separator: "\n") + "\n"
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
