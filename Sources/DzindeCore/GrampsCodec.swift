import Foundation
import zlib

/// Gramps XML (.gramps, gzipped or plain) and Gramps packages (.gpkg, with media). Written against grampsxml.dtd 1.7.2.
public enum GrampsCodec {

    // MARK: - Gzip Helpers (via system libz)

    public static func gunzipIfNeeded(_ data: Data) -> Data {
        guard data.count >= 2 && data[data.startIndex] == 0x1F && data[data.index(after: data.startIndex)] == 0x8B else {
            return data
        }
        return inflated(data, windowBits: 16 + MAX_WBITS) ?? data
    }

    /// The most one file may unpack to. A few megabytes of zeros can otherwise fill all memory.
    static let maxUnpacked = 2 << 30

    /// zlib inflate. `windowBits` picks the wrapper: 16 + MAX_WBITS for gzip, -MAX_WBITS for raw deflate (zip).
    /// Nil when damaged, or when it unpacks to more than `limit` bytes.
    static func inflated(_ data: Data, windowBits: Int32, limit: Int = maxUnpacked) -> Data? {
        guard data.count <= Int(UInt32.max) else { return nil }
        var stream = z_stream()
        var status = inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        data.withUnsafeBytes { src in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: src.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)
            repeat {
                buffer.withUnsafeMutableBufferPointer { dst in
                    stream.next_out = dst.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0 {
                        output.append(dst.baseAddress!, count: produced)
                    }
                }
            } while status == Z_OK && output.count <= limit
        }
        return status == Z_STREAM_END && output.count <= limit ? output : nil
    }

    public static func gzip(_ data: Data) -> Data {
        var stream = z_stream()
        var status = deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 16 + MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return data }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        data.withUnsafeBytes { src in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: src.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)
            repeat {
                buffer.withUnsafeMutableBufferPointer { dst in
                    stream.next_out = dst.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = deflate(&stream, Z_FINISH)
                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0 {
                        output.append(dst.baseAddress!, count: produced)
                    }
                }
            } while status == Z_OK
        }
        return output
    }

    // MARK: - Minimal DOM Parser for Gramps XML

    private final class XMLElementNode {
        let name: String
        let attrs: [String: String]
        var text: String = ""
        var children: [XMLElementNode] = []

        init(name: String, attrs: [String: String]) {
            self.name = name
            self.attrs = attrs
        }

        func first(_ name: String) -> XMLElementNode? { children.first { $0.name == name } }
        func all(_ name: String) -> [XMLElementNode] { children.filter { $0.name == name } }
        func records(_ list: String, _ name: String) -> [XMLElementNode] { first(list)?.all(name) ?? [] }
        func value(_ name: String) -> String { first(name)?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        func links(_ name: String) -> [String] { all(name).compactMap(\.link) }
        var link: String? { attrs["hlink"] }
        var isPrivate: Bool { attrs["priv"] == "1" }
    }

    private final class TreeBuilderDelegate: NSObject, XMLParserDelegate {
        var root: XMLElementNode?
        var stack: [XMLElementNode] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let node = XMLElementNode(name: elementName, attrs: attributeDict)
            if let parent = stack.last {
                parent.children.append(node)
            } else {
                root = node
            }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if !stack.isEmpty { stack.removeLast() }
        }
    }

    private static func parseXML(_ data: Data) throws -> XMLElementNode {
        let parser = XMLParser(data: data)
        let delegate = TreeBuilderDelegate()
        parser.delegate = delegate
        guard parser.parse(), let root = delegate.root else {
            throw DzindeError.importFailed("Invalid Gramps XML document.")
        }
        return root
    }

    // MARK: - Names Gramps and RootsMagic spell differently

    private static let personFacts: [String: Int] = [
        "Birth": 1, "Death": 2, "Christening": 3, "Burial": 4, "Cremation": 5, "Adopted": 6, "Baptism": 7, "Bar Mitzvah": 8, "Bas Mitzvah": 9,
        "Blessing": 10, "Adult Christening": 11, "Confirmation": 12, "First Communion": 13, "Ordination": 14, "Naturalization": 15, "Emigration": 16,
        "Immigration": 17, "Census": 18, "Probate": 19, "Will": 20, "Graduation": 21, "Retirement": 22, "Education": 24, "Occupation": 26,
        "Property": 27, "Religion": 28, "Residence": 29, "Nobility Title": 37, "Degree": 1000, "Military Service": 1001, "Stillbirth": 1003, "Elected": 1006
    ]
    private static let familyFacts: [String: Int] = [
        "Marriage": 300, "Annulment": 301, "Divorce": 302, "Divorce Filing": 303, "Engagement": 304, "Marriage Banns": 305, "Marriage Contract": 306,
        "Marriage License": 307, "Marriage Settlement": 308, "Residence": 310, "Census": 311
    ]
    /// Gramps keeps these as attributes of the person.
    private static let personAttributes: [String: Int] = ["Description": 23, "National Origin": 25, "Social Security Number": 30, "Caste": 36]

    private static let confidence = ["OPD": 4, "DSI": 3, "AUI": 1]
    private static let relationships: [ChildRelationship: String] = [.adopted: "Adopted", .step: "Stepchild", .foster: "Foster", .birth: "Birth", .unknown: "Unknown"]

    // MARK: - Dates

    private static func date(in node: XMLElementNode?) -> String {
        guard let d = node?.children.first(where: { ["dateval", "daterange", "datespan", "datestr"].contains($0.name) }) else { return "" }
        if d.name == "datestr" { return d.attrs["val"] ?? "" }
        let quality = ["estimated": "est ", "calculated": "calc "][d.attrs["quality"] ?? ""] ?? ""
        func part(_ key: String) -> String {
            let raw = (d.attrs[key] ?? "").replacingOccurrences(of: "?", with: "0")
            return raw.hasPrefix("-") ? "\(raw.dropFirst()) BC" : raw
        }
        // Another calendar's day would be read as a Gregorian one, so keep it as words.
        let calendar = d.attrs["cformat"].map { " (\($0))" } ?? ""
        switch d.name {
        case "daterange": return "bet \(quality)\(part("start"))\(calendar) and \(quality)\(part("stop"))\(calendar)"
        case "datespan": return "from \(quality)\(part("start"))\(calendar) to \(quality)\(part("stop"))\(calendar)"
        default:
            let type = d.attrs["type"] ?? ""
            let word = ["before": "bef ", "after": "aft ", "about": "abt ", "from": "from ", "to": "to "][type] ?? ""
            return word + (type == "about" ? "" : quality) + part("val") + calendar
        }
    }

    private static func dateElement(_ raw: String) -> String? {
        let g = RMDate.decode(raw)
        guard let kind = g.kind else { return nil }
        if kind == "T" { return "<datestr val=\"\(xml(g.text))\"/>" }
        func iso(_ p: RMDate.Part) -> String {
            var out = (p.bc ? "-" : "") + (p.year > 0 ? String(format: "%04d", p.year) : "????")
            if p.month > 0 || p.day > 0 { out += p.month > 0 ? String(format: "-%02d", p.month) : "-??" }
            if p.day > 0 { out += String(format: "-%02d", p.day) }
            return out
        }
        let a = iso(g.p1)
        if "1234".contains(g.p1.qual) { // a quarter
            return "<daterange start=\"\(iso(.init(year: g.p1.year, month: g.p1.month)))\" stop=\"\(iso(.init(year: g.p1.year, month: g.p1.month + 2)))\"/>"
        }
        let quality = g.p1.qual == "L" ? " quality=\"calculated\"" : "E?PYKOR".contains(g.p1.qual) ? " quality=\"estimated\"" : ""
        switch g.mod {
        case "R", "O": return "<daterange start=\"\(a)\" stop=\"\(iso(g.p2))\"\(quality)/>"
        case "S": return "<datespan start=\"\(a)\" stop=\"\(iso(g.p2))\"\(quality)/>"
        case "F", "T": return "<datestr val=\"\(xml(RMDate.format(g)))\"/>" // open spans are not in the published format
        case "B", "U": return "<dateval val=\"\(a)\" type=\"before\"\(quality)/>"
        case "A", "I": return "<dateval val=\"\(a)\" type=\"after\"\(quality)/>"
        default: return "<dateval val=\"\(a)\"\("AC".contains(g.p1.qual) ? " type=\"about\"" : quality)/>"
        }
    }

    // MARK: - Import (.gramps / .gpkg)

    @discardableResult
    public static func importFile(at url: URL, into db: GenealogyDatabase) throws -> ImportReport {
        let raw = gunzipIfNeeded(try Data(contentsOf: url))
        let folder = url.deletingLastPathComponent()
        let entries = TarArchive.entries(raw).filter { !($0.name as NSString).lastPathComponent.hasPrefix("._") }
        guard let tree = entries.first(where: { $0.name == "data.gramps" }) ?? entries.first(where: { $0.name.hasSuffix(".gramps") }) else {
            return try importXMLData(raw, into: db, mediaFolder: folder)
        }
        // Photos in a package go in a folder beside the tree. Nothing already there is replaced.
        let destination = mediaFolder(of: db)
        let fm = FileManager.default
        let isNewFolder = !fm.fileExists(atPath: destination.path)
        var unpacked: [String: String] = [:]
        var written: [URL] = []
        do {
            for entry in entries where entry.name != tree.name {
                let parts = entry.name.split(separator: "/").map(String.init).filter { $0 != "." && $0 != ".." }
                guard let name = parts.last else { continue }
                let parent = parts.dropLast().reduce(destination) { $0.appendingPathComponent($1) }
                var target = parent.appendingPathComponent(name), n = 2
                while fm.fileExists(atPath: target.path) {
                    target = parent.appendingPathComponent("\((name as NSString).deletingPathExtension) \(n).\((name as NSString).pathExtension)")
                    n += 1
                }
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                try entry.data.write(to: target, options: .withoutOverwriting)
                written.append(target)
                unpacked[parts.joined(separator: "/")] = target.path
            }
            return try importXMLData(gunzipIfNeeded(tree.data), into: db, mediaFolder: folder, unpacked: unpacked)
        } catch {
            for file in isNewFolder ? [destination] : written { try? fm.removeItem(at: file) }
            throw error
        }
    }

    private struct ImportedCitation {
        let sourceID: Int
        let page: String
        let date: String
        let fields: [String: String]
        let quality: String
        let note: String
        let isPrivate: Bool
        var recordID: Int?
    }

    /// `unpacked` maps paths inside a package to where their files were saved.
    @discardableResult
    public static func importXMLData(_ data: Data, into db: GenealogyDatabase, mediaFolder: URL? = nil, unpacked: [String: String] = [:]) throws -> ImportReport {
        let root = try parseXML(data)
        guard root.name == "database" else { throw DzindeError.importFailed("This isn't a Gramps file.") }
        var report = ImportReport()

        var tags: [String: Int] = [:]
        var notes: [String: (id: Int, text: String, isPrivate: Bool)] = [:]
        var places: [String: (id: Int, name: String)] = [:]
        var media: [String: Int] = [:]
        var mediaText: [String: String] = [:], privateMedia = Set<String>()
        var privatePlaces: [String: String] = [:], privateRepositories: [String: String] = [:]
        var repositories: [String: Int] = [:]
        var sources: [String: Int] = [:]
        var citations: [String: ImportedCitation] = [:]
        var people: [String: Int] = [:]
        var factOfEvent: [String: (id: Int, type: Int)] = [:]
        var skippedOrdinances = 0

        /// For plain note fields, which can't be marked private. Private notes stay out; `attach` links the note itself.
        func text(of notesIn: XMLElementNode) -> String {
            notesIn.links("noteref").compactMap { notes[$0] }.filter { !$0.isPrivate }.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        func lines(_ parts: [String]) -> String { parts.filter { !$0.isEmpty }.joined(separator: "\n") }
        func attributes(_ node: XMLElementNode) -> [String] {
            node.all("attribute").filter { $0.attrs["type"] != "Proof" && !$0.isPrivate }.map { "\($0.attrs["type"] ?? ""): \($0.attrs["value"] ?? "")" }
        }
        /// For what Gramps marks private and Dzinde has nowhere to mark: it becomes a private note on the record.
        var keptPrivate: [Int] = []
        func keepPrivate(_ parts: [String], on owner: (OwnerType, Int)? = nil) throws {
            let body = lines(parts)
            guard !body.isEmpty else { return }
            keptPrivate.append(try db.saveReusableNote(title: String(body.prefix { $0 != "\n" }.prefix(64)), category: "General", body: body, isPrivate: true, linkToOwner: owner))
        }
        func privateAttributes(_ node: XMLElementNode, _ tag: String = "attribute") -> [String] {
            node.all(tag).filter { $0.isPrivate && $0.attrs["type"] != "Proof" }.map { "\($0.attrs["type"] ?? ""): \($0.attrs["value"] ?? "")" }
        }
        func cite(_ handle: String, _ owner: OwnerType, _ id: Int) throws {
            guard let c = citations[handle] else { return }
            if let existing = c.recordID { return try db.linkCitation(existing, ownerType: owner, ownerID: id, quality: c.quality, isPrivate: c.isPrivate) }
            var fields = c.fields
            if !c.page.isEmpty { fields["Page"] = c.page }
            if !c.date.isEmpty { fields["Date"] = c.date }
            citations[handle]?.recordID = try db.addCitation(sourceID: c.sourceID, ownerType: owner, ownerID: id, citationName: c.page, fields: fields,
                                                             quality: c.quality, comments: c.note, isPrivate: c.isPrivate)
            report.citations += 1
        }
        /// Notes, media, tags, web links and (for records that can have them) citations.
        func attach(_ node: XMLElementNode, to owner: OwnerType, _ id: Int, cites: Bool = true) throws {
            for h in node.links("noteref") { if let n = notes[h] { try db.linkReusableNote(noteID: n.id, ownerType: owner, ownerID: id) } }
            var hasPhoto = false
            for r in node.all("objref") {
                guard let h = r.link else { continue }
                if r.isPrivate || privateMedia.contains(h) { try keepPrivate([mediaText[h] ?? ""], on: (owner, id)) }
                else if let m = media[h] {
                    try db.linkMedia(mediaID: m, ownerType: owner, ownerID: id, isPrimary: !hasPhoto)
                    hasPhoto = true
                }
            }
            for h in node.links("tagref") { if let t = tags[h] { try db.assignTag(t, to: owner, ownerID: id) } }
            for u in node.all("url") {
                let href = u.attrs["href"] ?? ""
                if u.isPrivate { try keepPrivate([u.attrs["description"] ?? "", href], on: (owner, id)) }
                else if !href.isEmpty { try db.addWebTag(ownerType: owner, ownerID: id, name: u.attrs["description"] ?? href, url: href) }
            }
            if cites { for h in node.links("citationref") + node.all("attribute").flatMap({ $0.links("citationref") }) { try cite(h, owner, id) } }
        }
        func name(_ n: XMLElementNode) -> (given: String, surname: String, nickname: String) {
            let surname = n.all("surname").map { s in
                [s.attrs["prefix"] ?? "", s.text.trimmingCharacters(in: .whitespacesAndNewlines), s.attrs["connector"] ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            }.filter { !$0.isEmpty }.joined(separator: " ")
            let call = n.value("call")
            return (n.value("first"), surname, n.value("nick").nilIfEmpty ?? (call == n.value("first") ? "" : call))
        }

        try db.connection.transaction {
            for t in root.records("tags", "tag") {
                guard let h = t.attrs["handle"], let label = t.attrs["name"], !label.isEmpty else { continue }
                tags[h] = try db.createTag(name: label, colorHex: normalizeGrampsColor(t.attrs["color"] ?? ""), description: "Imported from Gramps")
                report.tags += 1
            }

            for n in root.records("notes", "note") {
                guard let h = n.attrs["handle"] else { continue }
                let body = n.value("text")
                let title = body.split(separator: "\n").first.map { String($0.prefix(64)) } ?? "Gramps Note"
                notes[h] = (try db.saveReusableNote(title: title, category: n.attrs["type"] ?? "General", body: body, isPrivate: n.isPrivate), body, n.isPrivate)
                report.notes += 1
            }

            let basePath = root.first("header")?.value("mediapath") ?? ""
            let folder = basePath.hasPrefix("/") && FileManager.default.fileExists(atPath: basePath) ? URL(fileURLWithPath: basePath) : mediaFolder
            let linkedMedia = Set([("people", "person"), ("families", "family"), ("events", "event"), ("places", "placeobj"), ("sources", "source")]
                .flatMap { root.records($0.0, $0.1) }.flatMap { $0.links("objref") })
            for o in root.records("objects", "object") {
                guard let h = o.attrs["handle"], let file = o.first("file"), let src = file.attrs["src"], !src.isEmpty else { continue }
                let key = src.split(separator: "/").filter { $0 != "." && $0 != ".." }.joined(separator: "/")
                let path = unpacked[key] ?? locateMedia(src, near: folder)
                mediaText[h] = lines(["Media: \(file.attrs["description"]?.nilIfEmpty ?? (src as NSString).lastPathComponent)", path])
                if o.isPrivate { // photos can't be marked private, so attach() keeps where it is in a private note instead
                    privateMedia.insert(h)
                    mediaText[h] = lines([mediaText[h] ?? "", text(of: o)] + attributes(o) + privateAttributes(o))
                    if !linkedMedia.contains(h) { try keepPrivate([mediaText[h] ?? ""]) }
                    continue
                }
                media[h] = try db.addMedia(filePath: path, caption: file.attrs["description"] ?? "",
                                           mediaType: .guess(file: src, mimeType: file.attrs["mime"] ?? ""), date: date(in: o),
                                           description: lines([text(of: o)] + attributes(o)))
                try keepPrivate(privateAttributes(o), on: (.media, media[h] ?? 0))
                report.media += 1
            }

            let placeNodes = root.records("places", "placeobj")
            let placeByHandle = Dictionary(placeNodes.map { ($0.attrs["handle"] ?? "", $0) }, uniquingKeysWith: { a, _ in a })
            /// Leaves out the names of private places unless `all`.
            func fullName(_ handle: String, depth: Int = 0, all: Bool = false) -> String {
                guard depth < 12, let p = placeByHandle[handle] else { return "" }
                if p.isPrivate && !all { return p.links("placeref").first.map { fullName($0, depth: depth + 1) } ?? "" }
                let own = p.first("pname")?.attrs["value"]?.nilIfEmpty
                guard let parent = p.links("placeref").first.map({ fullName($0, depth: depth + 1, all: all) }), !parent.isEmpty else {
                    // A full title can spell out a private place above this one.
                    let title = p.value("ptitle").nilIfEmpty
                    return (p.links("placeref").isEmpty ? title ?? own : own) ?? "Unnamed place"
                }
                let short = own ?? p.value("ptitle").nilIfEmpty ?? "Unnamed place"
                return short == parent || short.hasSuffix(", " + parent) ? short : "\(short), \(parent)"
            }
            for p in placeNodes {
                guard let h = p.attrs["handle"] else { continue }
                let coord = p.first("coord")
                let full = fullName(h)
                if p.isPrivate { // events keep the nearest place that isn't private, with the real one in a private note
                    let real = fullName(h, all: true)
                    privatePlaces[h] = real
                    if !full.isEmpty { places[h] = (try db.getOrCreatePlace(full), full) }
                    try keepPrivate(["Place: \(real)", coord.map { "\($0.attrs["lat"] ?? ""), \($0.attrs["long"] ?? "")" } ?? "", text(of: p)] + p.links("objref").compactMap { mediaText[$0] } + p.all("url").map { $0.attrs["href"] ?? "" })
                    continue
                }
                let id = try db.getOrCreatePlace(full, latitude: coord?.attrs["lat"].flatMap(Double.init), longitude: coord?.attrs["long"].flatMap(Double.init),
                                                 category: p.attrs["type"] ?? "")
                places[h] = (id, full)
                let note = text(of: p)
                if !note.isEmpty { try db.connection.update(table: "PlaceTable", primaryKey: "PlaceID", id: Int64(id), values: ["Note": .text(note)]) }
                try attach(p, to: .place, id, cites: false)
                report.places += 1
            }
            for p in placeNodes {
                guard !p.isPrivate, let h = p.attrs["handle"], let place = places[h] else { continue }
                let parent = p.links("placeref").compactMap { places[$0]?.id }.first { $0 != place.id } ?? 0
                try db.upsertPlaceHierarchy(placeID: place.id, parentPlaceID: parent, category: p.attrs["type"] ?? "",
                                            historicalNames: p.all("pname").dropFirst().compactMap { $0.attrs["value"] })
            }

            for r in root.records("repositories", "repository") {
                guard let h = r.attrs["handle"] else { continue }
                if r.isPrivate {
                    privateRepositories[h] = lines(["Repository: \(r.value("rname"))"] + r.all("address").flatMap { a in ["street", "city", "state", "postal", "country", "phone"].map(a.value) }
                        + r.all("url").map { $0.attrs["href"] ?? "" } + [text(of: r)])
                    continue
                }
                let a = r.all("address").first { !$0.isPrivate }
                repositories[h] = try db.saveAddress(
                    name: r.value("rname").nilIfEmpty ?? "Repository", street1: a?.value("street") ?? "", city: a?.value("city") ?? "", state: a?.value("state") ?? "",
                    zip: a?.value("postal") ?? "", country: a?.value("country") ?? "", phone: a?.value("phone") ?? "", url: r.all("url").first { !$0.isPrivate }?.attrs["href"] ?? "", note: text(of: r))
                try keepPrivate(r.all("address").filter(\.isPrivate).flatMap { a in ["street", "city", "state", "postal", "country", "phone"].map(a.value) }
                    + r.all("url").filter(\.isPrivate).map { $0.attrs["href"] ?? "" }, on: (.repository, repositories[h] ?? 0))
            }

            let templates = try db.allSourceTemplates()
            for s in root.records("sources", "source") {
                guard let h = s.attrs["handle"] else { continue }
                let title = s.value("stitle").nilIfEmpty ?? "Untitled Source"
                var fields: [String: String] = [:]
                for a in s.all("srcattribute") where !a.isPrivate { fields[a.attrs["type"] ?? ""] = a.attrs["value"] ?? "" }
                let template = fields.removeValue(forKey: "Template").flatMap { t in templates.first { $0.name == t }?.id } ?? 0
                if template == 0 {
                    let author = s.value("sauthor"), publisher = s.value("spubinfo")
                    let footnote = [author, title, publisher].filter { !$0.isEmpty }.joined(separator: ", ")
                    fields = ["Author": author, "Publisher": publisher, "Footnote": footnote, "ShortFootnote": s.value("sabbrev").nilIfEmpty ?? title, "Bibliography": footnote]
                        .filter { !$0.value.isEmpty }.merging(fields) { _, theirs in theirs }
                }
                let id = try db.saveSource(name: title, templateID: template, fields: fields, comments: text(of: s), isPrivate: s.isPrivate)
                sources[h] = id
                try attach(s, to: .source, id)
                try keepPrivate(privateAttributes(s, "srcattribute"), on: (.source, id))
                for r in s.all("reporef") {
                    guard let h = r.link else { continue }
                    if let hidden = privateRepositories[h] { try keepPrivate([hidden, r.attrs["callno"] ?? ""], on: (.source, id)) }
                    else if let a = repositories[h] { try db.linkRepository(addressID: a, sourceID: id, callNumber: r.attrs["callno"] ?? "") }
                }
                report.sources += 1
            }
            for c in root.records("citations", "citation") {
                guard let h = c.attrs["handle"], let source = c.links("sourceref").first.flatMap({ sources[$0] }) else { continue }
                var fields: [String: String] = [:]
                for a in c.all("srcattribute") where !a.isPrivate { fields[a.attrs["type"] ?? ""] = a.attrs["value"] ?? "" }
                try keepPrivate(privateAttributes(c, "srcattribute"))
                citations[h] = ImportedCitation(sourceID: source, page: c.value("page"), date: RMDate.format(RMDate.encode(date(in: c))), fields: fields,
                                                quality: ["4": "OPD", "3": "DSI", "1": "AUI", "0": "AUI"][c.value("confidence")] ?? "~~~",
                                                note: text(of: c), isPrivate: c.isPrivate)
            }

            let events = Dictionary(root.records("events", "event").map { ($0.attrs["handle"] ?? "", $0) }, uniquingKeysWith: { a, _ in a })
            func addFact(_ ref: XMLElementNode, to owner: OwnerType, _ ownerID: Int) throws {
                guard let h = ref.link, let e = events[h] else { return }
                let typeName = e.value("type").nilIfEmpty ?? "Miscellaneous"
                let type = try (owner == .family ? familyFacts : personFacts)[typeName] ?? db.factTypeID(named: typeName, ownerType: owner)
                let proof = e.all("attribute").first { $0.attrs["type"] == "Proof" }?.attrs["value"]
                let id = try db.addFact(
                    ownerType: owner, ownerID: ownerID, factTypeID: type, date: date(in: e), place: e.links("place").first.flatMap { places[$0]?.name } ?? "",
                    description: e.value("description"),
                    note: lines([text(of: e), text(of: ref), e.value("cause").nilIfEmpty.map { "Cause: \($0)" } ?? ""] + attributes(e) + attributes(ref)),
                    isPrivate: e.isPrivate || ref.isPrivate, proof: ProofLevel.allCases.first { $0.label == proof } ?? .none)
                try attach(e, to: .event, id)
                try attach(ref, to: .event, id)
                try keepPrivate((e.links("place").first.flatMap { privatePlaces[$0] }.map { ["Place: \($0)"] } ?? []) + privateAttributes(e) + privateAttributes(ref), on: (.event, id))
                if factOfEvent[h] == nil { factOfEvent[h] = (id, type) }
                report.events += 1
            }

            var shared: [(event: String, person: Int, role: String, note: String)] = []
            for p in root.records("people", "person") {
                guard let h = p.attrs["handle"] else { continue }
                let sex: Sex = ["M": .male, "F": .female][p.value("gender").uppercased()] ?? .unknown
                let names = p.all("name")
                let main = names.first { $0.attrs["alt"] != "1" } ?? names.first
                let own = main.map(name) ?? (given: "", surname: "", nickname: "")
                let id = try db.addPerson(given: own.given, surname: own.surname, sex: sex, prefix: main?.value("title") ?? "", suffix: main?.value("suffix") ?? "",
                                          nickname: own.nickname, note: text(of: p))
                people[h] = id
                report.people += 1
                if p.isPrivate { try db.connection.update(table: "PersonTable", primaryKey: "PersonID", id: Int64(id), values: ["IsPrivate": .int(1)]) }
                try attach(p, to: .person, id)
                for n in names {
                    let parts = name(n)
                    let nameID: Int
                    if n === main {
                        nameID = try db.primaryNameRow(for: id)?.int("NameID") ?? 0
                        if n.isPrivate { try db.connection.update(table: "NameTable", primaryKey: "NameID", id: Int64(nameID), values: ["IsPrivate": .int(1)]) }
                        let note = text(of: n)
                        if !note.isEmpty { try db.connection.update(table: "NameTable", primaryKey: "NameID", id: Int64(nameID), values: ["Note": .text(note)]) }
                    } else {
                        let kind: NameKind = n.attrs["type"] == "Married Name" ? .married : NameKind.allCases.first { $0.label == n.attrs["type"] } ?? .aka
                        nameID = try db.saveName(ownerID: id, given: parts.given, surname: parts.surname, prefix: n.value("title"), suffix: n.value("suffix"), nickname: parts.nickname,
                                                 nameType: kind, dateText: date(in: n), isPrivate: n.isPrivate, note: text(of: n))
                    }
                    try attach(n, to: .name, nameID)
                }
                for r in p.all("eventref") {
                    let role = r.attrs["role"] ?? "Primary"
                    if role == "Primary" || role == "Family" { try addFact(r, to: .person, id) }
                    else if r.isPrivate {
                        let e = r.link.flatMap { events[$0] }
                        try keepPrivate(["\(role): \(e?.value("type") ?? "event") \(date(in: e))", e?.value("description") ?? "", text(of: r)] + attributes(r) + privateAttributes(r), on: (.person, id))
                    } else if let e = r.link {
                        try keepPrivate(privateAttributes(r), on: (.person, id))
                        shared.append((e, id, role, lines([text(of: r)] + attributes(r))))
                    }
                }
                for a in p.all("attribute") {
                    let type = a.attrs["type"]?.nilIfEmpty ?? "Miscellaneous"
                    try db.addFact(ownerType: .person, ownerID: id, factTypeID: personAttributes[type] ?? db.factTypeID(named: type, ownerType: .person),
                                   description: a.attrs["value"] ?? "", note: text(of: a), isPrivate: a.isPrivate)
                }
                for a in p.all("address") {
                    let place = ["locality", "city", "county", "state", "country"].map(a.value).filter { !$0.isEmpty }.joined(separator: ", ")
                    let fact = try db.addFact(ownerType: .person, ownerID: id, factTypeID: 29, date: date(in: a), place: place, placeDetails: a.value("street"),
                                              note: lines([text(of: a), a.value("postal"), a.value("phone")]), isPrivate: a.isPrivate)
                    try attach(a, to: .event, fact)
                }
                skippedOrdinances += p.all("lds_ord").count
            }
            for p in root.records("people", "person") {
                guard let id = p.attrs["handle"].flatMap({ people[$0] }) else { continue }
                for r in p.all("personref") {
                    guard let handle = r.link, let other = people[handle] else { continue }
                    if r.isPrivate {
                        let n = try db.personSummary(other)?.name ?? ""
                        try keepPrivate(["\(r.attrs["rel"]?.nilIfEmpty ?? "Association"): \(n)", text(of: r)], on: (.person, id))
                    } else { try db.addAssociation(personID: id, otherID: other, role: r.attrs["rel"] ?? "", note: text(of: r)) }
                }
            }

            for f in root.records("families", "family") {
                let id = try db.addFamily(fatherID: f.links("father").first.flatMap { people[$0] } ?? 0, motherID: f.links("mother").first.flatMap { people[$0] } ?? 0)
                report.families += 1
                let relation = f.first("rel")?.attrs["type"] ?? "Unknown"
                let note = lines([text(of: f), ["Married", "Unknown"].contains(relation) ? "" : "Relationship: \(relation)"])
                try db.connection.update(table: "FamilyTable", primaryKey: "FamilyID", id: Int64(id), values: ["Note": .text(note), "IsPrivate": .int(f.isPrivate ? 1 : 0)])
                try attach(f, to: .family, id)
                for c in f.all("childref") {
                    guard let child = c.link.flatMap({ people[$0] }) else { continue }
                    func relation(_ key: String) -> ChildRelationship { relationships.first { $0.value == c.attrs[key] }?.key ?? .birth }
                    try db.linkChild(familyID: id, childID: child, relFather: relation("frel"), relMother: relation("mrel"), isPrivate: c.isPrivate)
                }
                for r in f.all("eventref") { try addFact(r, to: .family, id) }
                for a in f.all("attribute") {
                    try db.addFact(ownerType: .family, ownerID: id, factTypeID: db.factTypeID(named: a.attrs["type"] ?? "", ownerType: .family),
                                   description: a.attrs["value"] ?? "", note: text(of: a), isPrivate: a.isPrivate)
                }
                skippedOrdinances += f.all("lds_ord").count
            }

            for w in shared {
                guard let fact = factOfEvent[w.event] else { continue }
                try db.addWitness(eventID: fact.id, personID: w.person, roleID: db.roleID(named: w.role, eventType: fact.type), note: w.note)
            }

            for b in root.records("bookmarks", "bookmark") where b.attrs["target"] == "person" {
                if let id = b.link.flatMap({ people[$0] }) { try db.connection.update(table: "PersonTable", primaryKey: "PersonID", id: Int64(id), values: ["Bookmark": .int(1)]) }
            }
            var settings = try db.settings()
            if settings.rootPersonId == 0, let home = root.first("people")?.attrs["home"].flatMap({ people[$0] }) {
                settings.rootPersonId = home
                try db.saveSettings(settings)
            }

            func warn(_ count: Int, _ one: String, _ many: String) { if count > 0 { report.warnings.append(count == 1 ? "1 \(one)" : "\(count) \(many)") } }
            warn(events.keys.filter { factOfEvent[$0] == nil }.count, "event isn't attached to anyone, so it was left out.", "events aren't attached to anyone, so they were left out.")
            warn(citations.values.filter { $0.recordID == nil }.count, "citation of a photo, place or other detail was left out.", "citations of photos, places or other details were left out.")
            let linked = Set(try db.connection.query("SELECT DISTINCT NoteID FROM DzindeNoteLinkTable;").map { $0.int("NoteID") })
            warn((notes.values.filter(\.isPrivate).map(\.id) + keptPrivate).filter { !linked.contains($0) }.count, "private note was kept in Notes & Tags without a link to its record.",
                 "private notes were kept in Notes & Tags without links to their records.")
            let hidden = privateMedia.count + privatePlaces.count + privateRepositories.count
            warn(hidden, "private photo, place or repository was kept as a private note.", "private photos, places or repositories were kept as private notes.")
            warn(skippedOrdinances, "temple ordinance was left out.", "temple ordinances were left out.")
        }
        _ = try AnalysisTools.setLivingFlags(in: db, only: Set(people.values))
        return report
    }

    private static func normalizeGrampsColor(_ raw: String) -> String {
        // Gramps sometimes uses 12-hex #RRRRGGGGBBBB; reduce to #RRGGBB
        if raw.hasPrefix("#") && raw.count == 13 {
            let chars = Array(raw)
            return "#\(chars[1])\(chars[2])\(chars[5])\(chars[6])\(chars[9])\(chars[10])"
        }
        return raw.hasPrefix("#") && raw.count == 7 ? raw : "#266D4E"
    }

    // MARK: - Export

    /// Escaped, without the control characters XML forbids.
    private static func xml(_ s: String) -> String {
        TemplateEngine.escapeHTML(String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 || "\t\n\r".unicodeScalars.contains($0) })))
    }

    /// The whole tree, with private records marked as private. `mediaPath` says where each file will be.
    public static func exportXML(from db: GenealogyDatabase, mediaPath: (MediaRecord) -> String = { $0.fullPath }) throws -> String {
        let tree = try TreeSnapshot(db)
        let settings = try db.settings()
        let change = Int(Date().timeIntervalSince1970)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")

        var extraNotes: [String] = []   // notes that belong to one record in RootsMagic
        var usedPlaces = Set<Int>()     // place details, which Gramps keeps as places inside places

        func open(_ tag: String, _ handle: String, _ id: String, isPrivate: Bool = false, _ more: String = "") -> String {
            "    <\(tag) handle=\"\(handle)\" change=\"\(change)\" id=\"\(id)\"\(isPrivate ? " priv=\"1\"" : "")\(more)>"
        }
        func element(_ tag: String, _ value: String) -> [String] { value.isEmpty ? [] : ["      <\(tag)>\(xml(value))</\(tag)>"] }
        func noteRefs(_ text: String, _ owner: TreeSnapshot.Owner, _ handle: String) -> [String] {
            let own = tree.ownNote(text, owner)
            var refs = (tree.noteLinks[owner] ?? []).map { "_N\($0)" }
            if !own.isEmpty {
                extraNotes.append("    <note handle=\"_N\(handle)\" change=\"\(change)\" id=\"N\(handle)\" type=\"General\">\n      <text>\(xml(own))</text>\n    </note>")
                refs.insert("_N\(handle)", at: 0)
            }
            return refs.map { "      <noteref hlink=\"\($0)\"/>" }
        }
        func mediaRefs(_ owner: TreeSnapshot.Owner) -> [String] { (tree.mediaLinks[owner] ?? []).map { "      <objref hlink=\"_O\($0.int("MediaID"))\"/>" } }
        func tagRefs(_ owner: TreeSnapshot.Owner) -> [String] { (tree.tagLinks[owner] ?? []).map { "      <tagref hlink=\"_T\($0)\"/>" } }
        func webLinks(_ owner: TreeSnapshot.Owner) -> [String] {
            (tree.webTags[owner] ?? []).map { "      <url href=\"\(xml($0.string("URL")))\" type=\"Web Home\" description=\"\(xml($0.string("Name")))\"/>" }
        }

        var citationBlocks: [String] = []
        var writtenCitations = Set<Int>()
        func citationRefs(_ owner: TreeSnapshot.Owner) -> [String] {
            (tree.citations[owner] ?? []).map { c in
                let id = c.int("CitationID")
                if writtenCitations.insert(id).inserted {
                    let fields = GenealogyDatabase.xmlToFields(c.string("Fields"))
                    var b = [open("citation", "_C\(id)", "C\(id)", isPrivate: c.bool("IsPrivate"))]
                    if let d = dateElement(RMDate.encode(fields["Date"] ?? "")) { b.append("      " + d) }
                    b += element("page", c.string("CitationName").nilIfEmpty ?? fields["Page"] ?? "")
                    b.append("      <confidence>\(confidence[c.string("Quality")] ?? 2)</confidence>")
                    let owner = TreeSnapshot.Owner(.citation, id)
                    b += noteRefs([c.string("Comments"), c.string("ActualText")].filter { !$0.isEmpty }.joined(separator: "\n\n"), owner, "C\(id)")
                    b += mediaRefs(owner)
                    b += fields.filter { !["Page", "Date"].contains($0.key) && !$0.value.isEmpty }.sorted { $0.key < $1.key }
                        .map { "      <srcattribute type=\"\(xml($0.key))\" value=\"\(xml($0.value))\"/>" }
                    b.append("      <sourceref hlink=\"_S\(c.int("SourceID"))\"/>")
                    citationBlocks.append((b + ["    </citation>"]).joined(separator: "\n"))
                }
                return "      <citationref hlink=\"_C\(id)\"/>"
            }
        }

        let grampsPersonFacts = Dictionary(uniqueKeysWithValues: personFacts.map { ($1, $0) })
        let grampsFamilyFacts = Dictionary(uniqueKeysWithValues: familyFacts.map { ($1, $0) })
        var eventBlocks: [String] = []
        var sharedWith: [Int: [String]] = [:]
        func eventRefs(_ owner: TreeSnapshot.Owner, role: String) -> [String] {
            (tree.facts[owner] ?? []).map { f in
                let id = f.int("EventID"), type = f.int("EventType")
                var b = [open("event", "_E\(id)", "E\(id)", isPrivate: f.bool("IsPrivate"))]
                b.append("      <type>\(xml((role == "Family" ? grampsFamilyFacts : grampsPersonFacts)[type] ?? tree.factTypes[type]?.name ?? "Miscellaneous"))</type>")
                if let d = dateElement(f.string("Date")) { b.append("      " + d) }
                let place = f.int("SiteID") > 0 && tree.placeNames[f.int("SiteID")] != nil ? f.int("SiteID") : f.int("PlaceID")
                if tree.placeNames[place] != nil {
                    b.append("      <place hlink=\"_PL\(place)\"/>")
                    usedPlaces.insert(place)
                }
                b += element("description", f.string("Details"))
                if let proof = ProofLevel(rawValue: f.int("Proof")), proof != .none { b.append("      <attribute type=\"Proof\" value=\"\(proof.label)\"/>") }
                var unnamed: [String] = []
                for w in tree.witnesses[id] ?? [] {
                    let title = w.string("RoleName", default: "Witness")
                    if w.int("PersonID") > 0 { sharedWith[w.int("PersonID"), default: []].append("      <eventref hlink=\"_E\(id)\" role=\"\(xml(title))\"/>") }
                    else { unnamed.append("\(title): \([w.string("Given"), w.string("Surname")].filter { !$0.isEmpty }.joined(separator: " "))") }
                }
                let own = TreeSnapshot.Owner(.event, id)
                b += noteRefs(([f.string("Note")] + unnamed).filter { !$0.isEmpty }.joined(separator: "\n"), own, "E\(id)") + citationRefs(own) + mediaRefs(own) + tagRefs(own)
                eventBlocks.append((b + ["    </event>"]).joined(separator: "\n"))
                return "      <eventref hlink=\"_E\(id)\" role=\"\(role)\"/>"
            }
        }

        // Every fact first, so that witnesses are known before people are written.
        var factRefs: [Int: [String]] = [:], familyRefs: [Int: [String]] = [:]
        for p in tree.people { factRefs[p.int("PersonID")] = eventRefs(.init(.person, p.int("PersonID")), role: "Primary") }
        for f in tree.families { familyRefs[f.int("FamilyID")] = eventRefs(.init(.family, f.int("FamilyID")), role: "Family") }
        let known = Set(tree.people.map { $0.int("PersonID") })

        let personBlocks = tree.people.map { p -> String in
            let id = p.int("PersonID"), owner = TreeSnapshot.Owner(.person, id)
            var b = [open("person", "_P\(id)", "I\(id)", isPrivate: p.bool("IsPrivate"))]
            b.append("      <gender>\([0: "M", 1: "F"][p.int("Sex")] ?? "U")</gender>")
            for n in tree.names[id] ?? [] {
                let kind = NameKind(rawValue: n.int("NameType")) ?? .standard
                let type = [.standard: "Birth Name", .married: "Married Name"][kind] ?? kind.label
                b.append("      <name\(n.bool("IsPrimary") ? "" : " alt=\"1\"") type=\"\(xml(type))\"\(n.bool("IsPrivate") ? " priv=\"1\"" : "")>")
                for (tag, column) in [("first", "Given"), ("surname", "Surname"), ("suffix", "Suffix"), ("title", "Prefix"), ("nick", "Nickname")] { b += element(tag, n.string(column)) }
                if let d = dateElement(n.string("Date")) { b.append("      " + d) }
                let own = TreeSnapshot.Owner(.name, n.int("NameID"))
                b += noteRefs(n.string("Note"), own, "A\(n.int("NameID"))") + citationRefs(own)
                b.append("      </name>")
            }
            b += (factRefs[id] ?? []) + (sharedWith[id] ?? []) + mediaRefs(owner) + webLinks(owner)
            b += (tree.parentsOf[id] ?? []).map { "      <childof hlink=\"_F\($0.int("FamilyID"))\"/>" }
            b += (tree.familiesOf[id] ?? []).map { "      <parentin hlink=\"_F\($0)\"/>" }
            b += (tree.associations[id] ?? []).filter { known.contains($0.int("ID2")) }.map {
                "      <personref hlink=\"_P\($0.int("ID2"))\" rel=\"\(xml($0.string("Role2").nilIfEmpty ?? $0.string("TypeName", default: "Association")))\"/>"
            }
            b += noteRefs(p.string("Note"), owner, "P\(id)") + citationRefs(owner) + tagRefs(owner)
            return (b + ["    </person>"]).joined(separator: "\n")
        }

        let familyBlocks = tree.families.map { f -> String in
            let id = f.int("FamilyID"), owner = TreeSnapshot.Owner(.family, id)
            var b = [open("family", "_F\(id)", "F\(id)", isPrivate: f.bool("IsPrivate"))]
            b.append("      <rel type=\"\((tree.facts[owner] ?? []).contains { $0.int("EventType") == 300 } ? "Married" : "Unknown")\"/>")
            if known.contains(f.int("FatherID")) { b.append("      <father hlink=\"_P\(f.int("FatherID"))\"/>") }
            if known.contains(f.int("MotherID")) { b.append("      <mother hlink=\"_P\(f.int("MotherID"))\"/>") }
            b += (familyRefs[id] ?? []) + mediaRefs(owner)
            for c in tree.childrenOf[id] ?? [] where known.contains(c.int("ChildID")) {
                func label(_ column: String) -> String { ChildRelationship(rawValue: c.int(column)).map { relationships[$0] ?? $0.label } ?? "Unknown" }
                b.append("      <childref hlink=\"_P\(c.int("ChildID"))\"\(c.bool("IsPrivate") ? " priv=\"1\"" : "") mrel=\"\(label("RelMother"))\" frel=\"\(label("RelFather"))\"/>")
            }
            b += noteRefs(f.string("Note"), owner, "F\(id)") + citationRefs(owner) + tagRefs(owner)
            return (b + ["    </family>"]).joined(separator: "\n")
        }

        let sourceBlocks = try db.allSources().map { s -> String in
            let owner = TreeSnapshot.Owner(.source, s.id)
            let author = s.fields["Author"] ?? "", publisher = s.fields["Publisher"] ?? ""
            var b = [open("source", "_S\(s.id)", "S\(s.id)", isPrivate: s.isPrivate)]
            b += element("stitle", s.name) + element("sauthor", author) + element("spubinfo", publisher)
            b += noteRefs([s.comments, s.actualText].filter { !$0.isEmpty }.joined(separator: "\n\n"), owner, "S\(s.id)") + mediaRefs(owner)
            // Only what Gramps has no place for, and what can't be worked out again.
            let standard = [author, s.name, publisher].filter { !$0.isEmpty }.joined(separator: ", ")
            var extra = s.fields.filter { !["Author", "Publisher"].contains($0.key) && !$0.value.isEmpty }
            if s.templateID == 0 { extra = extra.filter { $0.value != standard && $0.value != s.name } } else { extra["Template"] = s.templateName }
            if !s.refNumber.isEmpty { extra["Reference number"] = s.refNumber }
            b += extra.sorted { $0.key < $1.key }.map { "      <srcattribute type=\"\(xml($0.key))\" value=\"\(xml($0.value))\"/>" }
            b += (tree.repositoriesOf[s.id] ?? []).map { "      <reporef hlink=\"_R\($0.int("AddressID"))\" callno=\"\(xml($0.string("Details")))\" medium=\"Unknown\"/>" }
            return (b + tagRefs(owner) + ["    </source>"]).joined(separator: "\n")
        }

        let places = try db.allPlaces()
        let placeIDs = Set(places.map(\.id))
        var placeBlocks = places.map { p -> String in
            let owner = TreeSnapshot.Owner(.place, p.id)
            let parent = placeIDs.contains(p.parentPlaceID) && p.parentPlaceID != p.id ? tree.placeNames[p.parentPlaceID] : nil
            let short = parent.flatMap { p.name.hasSuffix(", " + $0) ? String(p.name.dropLast($0.count + 2)) : nil } ?? p.name
            var b = [open("placeobj", "_PL\(p.id)", "P\(p.id)", " type=\"\(xml(p.category.nilIfEmpty ?? "Unknown"))\"")]
            b += element("ptitle", p.name)
            b += ([short] + p.historicalNames).map { "      <pname value=\"\(xml($0))\"/>" }
            if p.hasCoordinates { b.append("      <coord long=\"\(p.longitude)\" lat=\"\(p.latitude)\"/>") }
            if parent != nil { b.append("      <placeref hlink=\"_PL\(p.parentPlaceID)\"/>") }
            b += mediaRefs(owner) + webLinks(owner) + noteRefs(tree.placeNotes[p.id] ?? "", owner, "L\(p.id)") + tagRefs(owner)
            return (b + ["    </placeobj>"]).joined(separator: "\n")
        }
        let details = usedPlaces.subtracting(placeIDs).sorted()
        if !details.isEmpty {
            for r in try db.connection.query("SELECT PlaceID, MasterID, Name FROM PlaceTable WHERE PlaceID IN (\(details.map(String.init).joined(separator: ",")));") {
                var b = [open("placeobj", "_PL\(r.int("PlaceID"))", "P\(r.int("PlaceID"))", " type=\"Building\"")]
                b.append("      <pname value=\"\(xml(r.string("Name")))\"/>")
                if placeIDs.contains(r.int("MasterID")) { b.append("      <placeref hlink=\"_PL\(r.int("MasterID"))\"/>") }
                placeBlocks.append((b + ["    </placeobj>"]).joined(separator: "\n"))
            }
        }

        let mediaBlocks = tree.media.values.sorted { $0.id < $1.id }.map { m -> String in
            var b = [open("object", "_O\(m.id)", "O\(m.id)")]
            b.append("      <file src=\"\(xml(mediaPath(m)))\" mime=\"\(MediaKind.mimeType(of: m.mediaFile))\" description=\"\(xml(m.caption))\"/>")
            b += noteRefs(m.description, .init(.media, m.id), "O\(m.id)")
            if let d = dateElement(RMDate.encode(m.dateText)) { b.append("      " + d) }
            return (b + tagRefs(.init(.media, m.id)) + ["    </object>"]).joined(separator: "\n")
        }

        let repositoryBlocks = try db.allAddresses(type: 1).map { r -> String in
            var b = [open("repository", "_R\(r.id)", "R\(r.id)")]
            b += element("rname", r.name.nilIfEmpty ?? "Repository") + ["      <type>Unknown</type>"]
            let address = element("street", r.street1) + element("city", r.city) + element("state", r.state) + element("country", r.country) + element("postal", r.zip) + element("phone", r.phone)
            if !address.isEmpty { b += ["      <address>"] + address + ["      </address>"] }
            if !r.url.isEmpty { b.append("      <url href=\"\(xml(r.url))\" type=\"Web Home\"/>") }
            return (b + noteRefs(r.note, .init(.repository, r.id), "R\(r.id)") + ["    </repository>"]).joined(separator: "\n")
        }

        let noteBlocks = tree.notes.values.sorted { $0.id < $1.id }.map { n in
            open("note", "_N\(n.id)", "N\(n.id)", isPrivate: n.isPrivate, " type=\"\(xml(n.category.nilIfEmpty ?? "General"))\"") + "\n      <text>\(xml(n.body))</text>\n    </note>"
        } + extraNotes

        var out = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
                   "<!DOCTYPE database PUBLIC \"-//Gramps//DTD Gramps XML 1.7.2//EN\" \"http://gramps-project.org/xml/1.7.2/grampsxml.dtd\">",
                   "<database xmlns=\"http://gramps-project.org/xml/1.7.2/\">",
                   "  <header>", "    <created date=\"\(df.string(from: Date()))\" version=\"Dzinde 2.0\"/>"]
        out += settings.preparer.name.isEmpty ? [] : ["    <researcher>", "      <resname>\(xml(settings.preparer.name))</resname>", "    </researcher>"]
        out.append("  </header>")
        func section(_ tag: String, _ blocks: [String], _ more: String = "") { if !blocks.isEmpty { out += ["  <\(tag)\(more)>"] + blocks + ["  </\(tag)>"] } }
        section("tags", try db.allTags().enumerated().map { "    <tag handle=\"_T\($1.id)\" change=\"\(change)\" name=\"\(xml($1.name))\" color=\"\(xml($1.colorHex))\" priority=\"\($0)\"/>" })
        section("events", eventBlocks)
        section("people", personBlocks, known.contains(settings.rootPersonId) ? " home=\"_P\(settings.rootPersonId)\"" : "")
        section("families", familyBlocks)
        section("citations", citationBlocks)
        section("sources", sourceBlocks)
        section("places", placeBlocks)
        section("objects", mediaBlocks)
        section("repositories", repositoryBlocks)
        section("notes", noteBlocks)
        section("bookmarks", tree.people.filter { $0.bool("Bookmark") }.map { "    <bookmark target=\"person\" hlink=\"_P\($0.int("PersonID"))\"/>" })
        out.append("</database>")
        return out.joined(separator: "\n") + "\n"
    }

    private static func mediaFolder(of db: GenealogyDatabase) -> URL {
        URL(fileURLWithPath: URL(fileURLWithPath: db.path).deletingPathExtension().path + " Media")
    }

    /// The real file behind a media record, with links and ".." followed. Nil when it's missing or isn't an ordinary file.
    private static func realFile(_ m: MediaRecord) -> URL? {
        let url = URL(fileURLWithPath: m.fullPath).standardizedFileURL.resolvingSymlinksInPath()
        let type = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        return type == .typeRegular ? url : nil
    }

    private static func isOutside(_ file: URL, _ db: GenealogyDatabase) -> Bool {
        let folder = mediaFolder(of: db).standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return !file.pathComponents.starts(with: folder)
    }

    /// Files a package would copy from outside the tree's own media folder. A tree or import made by someone else can name
    /// any file on this computer, so show these before sharing them.
    public static func outsideFiles(in db: GenealogyDatabase) throws -> [String] {
        try db.allMedia().compactMap(realFile).filter { isOutside($0, db) }.map(\.path)
    }

    /// Writes .gramps, or a .gpkg holding the photos too. Files from outside the tree's media folder are left out
    /// unless `includingOutside` is set, which needs the user's agreement to what `outsideFiles` lists.
    @discardableResult
    public static func exportFile(from db: GenealogyDatabase, to url: URL, compressed: Bool = true, includingOutside: Bool = false) throws -> (missing: [String], leftOut: [String]) {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard url.pathExtension.lowercased() == "gpkg" else {
            let data = Data(try exportXML(from: db).utf8)
            try (compressed ? gzip(data) : data).write(to: url, options: .atomic)
            return ([], [])
        }
        func packedName(_ m: MediaRecord) -> String {
            let name = "media/\(m.id)-\(m.mediaFile)"
            return name.utf8.count <= 100 ? name : "media/\(m.id).\((m.mediaFile as NSString).pathExtension.prefix(10))"
        }
        var entries: [(name: String, data: Data)] = []
        var missing: [String] = [], leftOut: [String] = []
        for m in try db.allMedia() where !m.mediaFile.isEmpty {
            guard let file = realFile(m) else { missing.append(m.mediaFile); continue }
            guard includingOutside || !isOutside(file, db) else { leftOut.append(m.mediaFile); continue }
            if let data = FileManager.default.contents(atPath: file.path) { entries.append((packedName(m), data)) } else { missing.append(m.mediaFile) }
        }
        entries.append(("data.gramps", Data(try exportXML(from: db, mediaPath: packedName).utf8)))
        try gzip(TarArchive.pack(entries)).write(to: url, options: .atomic)
        return (missing, leftOut)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
