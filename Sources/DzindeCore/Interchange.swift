import Foundation
import zlib

// What the GEDCOM and Gramps codecs share.

/// Whole-table reads for exports: one query per table instead of dozens per person.
struct TreeSnapshot {
    struct Owner: Hashable {
        let type: Int
        let id: Int
        init(type: Int, id: Int) { self.type = type; self.id = id }
        init(_ type: OwnerType, _ id: Int) { self.init(type: type.rawValue, id: id) }
    }

    let people: [SQLiteRow]
    let families: [SQLiteRow]
    let names: [Int: [SQLiteRow]]
    let facts: [Owner: [SQLiteRow]]
    let witnesses: [Int: [SQLiteRow]]        // by event
    let citations: [Owner: [SQLiteRow]]
    let mediaLinks: [Owner: [SQLiteRow]]
    let noteLinks: [Owner: [Int]]
    let tagLinks: [Owner: [Int]]
    let webTags: [Owner: [SQLiteRow]]
    let associations: [Int: [SQLiteRow]]     // by first person
    let childrenOf: [Int: [SQLiteRow]]       // by family
    let parentsOf: [Int: [SQLiteRow]]        // by child
    let familiesOf: [Int: [Int]]             // by spouse
    let repositoriesOf: [Int: [SQLiteRow]]   // by source
    let placeNames: [Int: String]
    let placeNotes: [Int: String]
    let media: [Int: MediaRecord]
    let notes: [Int: ReusableNoteRecord]
    let factTypes: [Int: FactTypeRecord]

    init(_ db: GenealogyDatabase) throws {
        let c = db.connection
        func owned(_ sql: String) throws -> [Owner: [SQLiteRow]] {
            Dictionary(grouping: try c.query(sql)) { Owner(type: $0.int("OwnerType"), id: $0.int("OwnerID")) }
        }
        func grouped(_ sql: String, by column: String) throws -> [Int: [SQLiteRow]] {
            Dictionary(grouping: try c.query(sql)) { $0.int(column) }
        }
        people = try c.query("SELECT * FROM PersonTable ORDER BY PersonID;")
        families = try c.query("SELECT * FROM FamilyTable ORDER BY FamilyID;")
        names = try grouped("SELECT * FROM NameTable ORDER BY IsPrimary DESC, NameID;", by: "OwnerID")
        facts = try owned("SELECT * FROM EventTable ORDER BY SortDate, EventID;")
        witnesses = try grouped("SELECT w.*, r.RoleName FROM WitnessTable w LEFT JOIN RoleTable r ON r.RoleID=w.Role ORDER BY w.WitnessOrder;", by: "EventID")
        citations = try owned("""
            SELECT l.OwnerType, l.OwnerID, l.Quality, l.IsPrivate, c.CitationID, c.SourceID, c.CitationName, c.Fields, c.Comments, c.ActualText
            FROM CitationLinkTable l JOIN CitationTable c ON c.CitationID=l.CitationID JOIN SourceTable s ON s.SourceID=c.SourceID
            ORDER BY l.SortOrder, l.LinkID;
            """)
        mediaLinks = try owned("""
            SELECT l.OwnerType, l.OwnerID, l.IsPrimary, l.MediaID FROM MediaLinkTable l JOIN MultimediaTable m ON m.MediaID=l.MediaID
            ORDER BY l.IsPrimary DESC, l.SortOrder;
            """)
        noteLinks = try owned("SELECT l.OwnerType, l.OwnerID, l.NoteID FROM DzindeNoteLinkTable l JOIN DzindeNoteTable n ON n.NoteID=l.NoteID ORDER BY l.LinkID;")
            .mapValues { $0.map { $0.int("NoteID") } }
        tagLinks = try owned("SELECT l.OwnerType, l.OwnerID, l.TagID FROM DzindeTagLinkTable l JOIN TagTable t ON t.TagID=l.TagID ORDER BY l.LinkID;")
            .mapValues { $0.map { $0.int("TagID") } }
        webTags = try owned("SELECT * FROM URLTable ORDER BY LinkID;")
        associations = try grouped("SELECT f.*, t.Name AS TypeName, t.Role2 FROM FANTable f LEFT JOIN FANTypeTable t ON t.FANTypeID=f.FanTypeID ORDER BY f.FanID;", by: "ID1")
        let children = try c.query("SELECT * FROM ChildTable ORDER BY ChildOrder, RecID;")
        childrenOf = Dictionary(grouping: children) { $0.int("FamilyID") }
        parentsOf = Dictionary(grouping: children) { $0.int("ChildID") }
        var spouses: [Int: [Int]] = [:]
        for f in families { for p in [f.int("FatherID"), f.int("MotherID")] where p > 0 { spouses[p, default: []].append(f.int("FamilyID")) } }
        familiesOf = spouses
        repositoriesOf = try grouped("SELECT l.OwnerID, l.AddressID, l.Details FROM AddressLinkTable l JOIN AddressTable a ON a.AddressID=l.AddressID WHERE l.OwnerType=3;", by: "OwnerID")
        let places = try c.query("SELECT PlaceID, Name, Note FROM PlaceTable;")
        placeNames = Dictionary(uniqueKeysWithValues: places.map { ($0.int("PlaceID"), $0.string("Name")) })
        placeNotes = Dictionary(uniqueKeysWithValues: places.map { ($0.int("PlaceID"), $0.string("Note")) })
        media = Dictionary(uniqueKeysWithValues: try db.allMedia().map { ($0.id, $0) })
        notes = Dictionary(uniqueKeysWithValues: try db.allReusableNotes().map { ($0.id, $0) })
        factTypes = Dictionary(uniqueKeysWithValues: try db.factTypes().map { ($0.id, $0) })
    }

    /// A record's own note without the shared notes copied into it on import, so they aren't written twice.
    func ownNote(_ text: String, _ owner: Owner) -> String {
        var out = text
        for id in noteLinks[owner] ?? [] {
            if let body = notes[id]?.body, !body.isEmpty, let r = out.range(of: body) { out.removeSubrange(r) }
        }
        return out == text ? text : out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension GenealogyDatabase {
    /// The fact type with this name, made as a custom type when RootsMagic has no such fact.
    func factTypeID(named rawName: String, ownerType: OwnerType) throws -> Int {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty || ownerType != .person else { return 999 }
        let wanted = name.isEmpty ? "Miscellaneous" : name
        if let r = try connection.queryOne("SELECT FactTypeID FROM FactTypeTable WHERE OwnerType=? AND Name=?;", [.int(Int64(ownerType.rawValue)), .text(wanted)]) {
            return r.int("FactTypeID")
        }
        let id = max(1000, try connection.scalarInt("SELECT COALESCE(MAX(FactTypeID),0)+1 FROM FactTypeTable;"))
        try connection.insert(into: "FactTypeTable", values: [
            "FactTypeID": .int(Int64(id)), "OwnerType": .int(Int64(ownerType.rawValue)), "Name": .text(wanted), "Abbrev": .text(String(wanted.prefix(12))),
            "GedcomTag": .text("EVEN"), "UseValue": .int(1), "UseDate": .int(1), "UsePlace": .int(1), "Flags": .int(0),
            "Sentence": .text(wanted.filter { !"<>[]|#".contains($0) } + "<: [Desc]>< [Date]>< [PlaceDetails]>< [Place]>.")
        ])
        return id
    }

    /// 0 is the plain "Witness" role.
    func roleID(named rawName: String, eventType: Int) throws -> Int {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.lowercased() == "witness" { return 0 }
        if let r = try connection.queryOne("SELECT RoleID FROM RoleTable WHERE RoleName=? AND EventType IN (?,0) ORDER BY EventType DESC;", [.text(name), .int(Int64(eventType))]) {
            return r.int("RoleID")
        }
        return Int(try connection.insert(into: "RoleTable", values: ["RoleName": .text(name), "EventType": .int(Int64(eventType)), "RoleType": .int(1), "Sentence": .text("")]))
    }

    /// Records that `otherID` was `role` (godfather, neighbour…) to `personID`.
    func addAssociation(personID: Int, otherID: Int, role: String, note: String = "") throws {
        let name = role.isEmpty ? "Association" : role
        let type = try connection.queryOne("SELECT FANTypeID FROM FANTypeTable WHERE Name=?;", [.text(name)])?.int64("FANTypeID")
            ?? connection.insert(into: "FANTypeTable", values: ["Name": .text(name), "Role1": .text(""), "Role2": .text(name), "Sentence1": .text(""), "Sentence2": .text("")])
        try connection.insert(into: "FANTable", values: [
            "ID1": .int(Int64(personID)), "ID2": .int(Int64(otherID)), "FanTypeID": .int(type), "PlaceID": .int(0), "SiteID": .int(0),
            "Date": .text("."), "SortDate": .int(RMDate.emptySort), "Description": .text(""), "Note": .text(note)
        ])
    }

    func linkRepository(addressID: Int, sourceID: Int, callNumber: String) throws {
        try connection.insert(into: "AddressLinkTable", values: [
            "OwnerType": .int(Int64(OwnerType.source.rawValue)), "AddressID": .int(Int64(addressID)), "OwnerID": .int(Int64(sourceID)),
            "AddressNum": .int(0), "Details": .text(callNumber)
        ])
    }
}

extension MediaKind {
    private static let mimeTypes = [
        "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "gif": "image/gif", "tif": "image/tiff", "tiff": "image/tiff",
        "heic": "image/heic", "bmp": "image/bmp", "webp": "image/webp", "svg": "image/svg+xml", "mp3": "audio/mpeg", "m4a": "audio/mp4",
        "wav": "audio/wav", "aif": "audio/aiff", "aiff": "audio/aiff", "mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime",
        "avi": "video/x-msvideo", "pdf": "application/pdf", "txt": "text/plain", "rtf": "application/rtf", "html": "text/html", "htm": "text/html",
        "doc": "application/msword", "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    ]

    static func mimeType(of file: String) -> String {
        mimeTypes[(file as NSString).pathExtension.lowercased()] ?? "application/octet-stream"
    }

    static func guess(file: String, mimeType: String = "") -> MediaKind {
        let mime = mimeType.isEmpty ? self.mimeType(of: file) : mimeType.lowercased()
        return mime.hasPrefix("image/") ? .image : mime.hasPrefix("audio/") ? .sound : mime.hasPrefix("video/") ? .video : .file
    }
}

/// Turns a path from another program into one on this Mac, preferring whichever candidate exists.
/// Full paths are kept, since people's own photos are recorded that way. `GrampsCodec.exportFile` stops them being shared unseen.
func locateMedia(_ raw: String, near folder: URL?) -> String {
    var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if path.lowercased().hasPrefix("file:"), let url = URL(string: path) { path = url.path }
    path = path.replacingOccurrences(of: "\\", with: "/")
    var candidates = path.hasPrefix("/") ? [path] : []
    if let folder {
        let name = (path as NSString).lastPathComponent
        for p in [path, path.removingPercentEncoding ?? path, name] where !p.hasPrefix("/") && !p.split(separator: "/").contains("..") { candidates.append(folder.appendingPathComponent(p).path) }
    }
    return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? candidates.first ?? (path as NSString).lastPathComponent
}

/// The tar inside a .gpkg. ponytail: whole archive in memory; stream it if people package gigabytes of video.
enum TarArchive {
    static func entries(_ archive: Data) -> [(name: String, data: Data)] {
        let bytes = Data(archive) // rebased so offsets start at 0
        var out: [(name: String, data: Data)] = []
        var offset = 0
        var longName: String?
        func field(_ at: Int, _ length: Int) -> String {
            String(decoding: bytes[(offset + at)..<(offset + at + length)].prefix { $0 != 0 }, as: UTF8.self)
        }
        while offset + 512 <= bytes.count {
            guard let size = Int(field(124, 12).trimmingCharacters(in: .whitespaces), radix: 8), size >= 0, offset + 512 + size <= bytes.count else { break }
            let content = bytes[(offset + 512)..<(offset + 512 + size)]
            switch bytes[offset + 156] {
            case UInt8(ascii: "L"):
                longName = String(decoding: content.prefix { $0 != 0 }, as: UTF8.self)
            case UInt8(ascii: "x"):
                longName = paxPath(content) ?? longName
            case UInt8(ascii: "g"):
                break
            case 0, UInt8(ascii: "0"), UInt8(ascii: "7"):
                let prefix = field(257, 6) == "ustar" ? field(345, 155) : ""
                var name = longName ?? (prefix.isEmpty ? field(0, 100) : prefix + "/" + field(0, 100))
                while name.hasPrefix("./") { name.removeFirst(2) }
                out.append((name, Data(content)))
                longName = nil
            default: // folders and links
                longName = nil
            }
            offset += 512 + (size + 511) / 512 * 512
        }
        return out
    }

    /// "27 path=Grandma's album.jpg\n"
    private static func paxPath(_ content: Data) -> String? {
        var rest = content
        while let space = rest.firstIndex(of: UInt8(ascii: " ")), let length = Int(String(decoding: rest[rest.startIndex..<space], as: UTF8.self)),
              length > space - rest.startIndex + 1, length <= rest.count {
            let record = String(decoding: rest[(space + 1)..<(rest.startIndex + length - 1)], as: UTF8.self)
            if record.hasPrefix("path=") { return String(record.dropFirst(5)) }
            rest = rest.dropFirst(length)
        }
        return nil
    }

    /// Names must fit in 100 bytes.
    static func pack(_ entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        for entry in entries {
            var header = [UInt8](repeating: 0, count: 512)
            func put(_ s: String, at start: Int) { for (i, b) in s.utf8.enumerated() { header[start + i] = b } }
            precondition(entry.name.utf8.count <= 100)
            put(entry.name, at: 0)
            put("0000644", at: 100); put("0000000", at: 108); put("0000000", at: 116)
            put(String(format: "%011o", entry.data.count), at: 124)
            put(String(format: "%011o", Int(Date().timeIntervalSince1970)), at: 136)
            put("        ", at: 148)
            header[156] = UInt8(ascii: "0")
            put("ustar", at: 257); put("00", at: 263)
            let sum = header.reduce(0) { $0 + Int($1) }
            put(String(format: "%06o", sum), at: 148)
            header[154] = 0
            out.append(contentsOf: header)
            out.append(entry.data)
            out.append(Data(count: (512 - entry.data.count % 512) % 512))
        }
        out.append(Data(count: 1024))
        return out
    }
}

/// The parts of PKZIP a RootsMagic backup uses: stored or deflated entries, found through the central directory.
/// ponytail: no ZIP64 (over 4 GB or 65,535 files) and no encryption; both are refused with a message. Each entry is
/// unpacked in memory, so a single multi-gigabyte video would need streaming.
enum ZipArchive {
    struct Entry { let name: String, method: Int, flags: Int, crc: UInt32, packedSize: Int, size: Int, offset: Int }

    static let damaged = DzindeError.importFailed("The backup is damaged or isn't a zip file.")

    /// Little-endian number at `at`, bounds-checked so a damaged file throws instead of crashing.
    private static func int(_ d: Data, _ at: Int, _ width: Int) throws -> Int {
        guard at >= 0, at + width <= d.count else { throw damaged }
        return (0..<width).reversed().reduce(0) { $0 << 8 | Int(d[d.startIndex + at + $1]) }
    }

    static func entries(_ d: Data) throws -> [Entry] {
        // The end record sits in the last 22 bytes, or before a comment of up to 64 KB.
        guard let end = stride(from: d.count - 22, through: max(0, d.count - 22 - 65_535), by: -1).first(where: { (try? int(d, $0, 4)) == 0x0605_4b50 }) else { throw damaged }
        let count = try int(d, end + 10, 2), size = try int(d, end + 12, 4), start = try int(d, end + 16, 4)
        if count == 0xFFFF || size == 0xFFFF_FFFF || start == 0xFFFF_FFFF { throw DzindeError.importFailed("This backup is too large for Dzinde to open (ZIP64).") }
        var out: [Entry] = [], at = start
        for _ in 0..<count {
            guard try int(d, at, 4) == 0x0201_4b50 else { throw damaged }
            let nameLength = try int(d, at + 28, 2), extraLength = try int(d, at + 30, 2), commentLength = try int(d, at + 32, 2)
            guard at + 46 + nameLength <= d.count else { throw damaged }
            let name = String(decoding: d[(d.startIndex + at + 46)..<(d.startIndex + at + 46 + nameLength)], as: UTF8.self)
            out.append(Entry(name: name, method: try int(d, at + 10, 2), flags: try int(d, at + 8, 2), crc: UInt32(try int(d, at + 16, 4)),
                             packedSize: try int(d, at + 20, 4), size: try int(d, at + 24, 4), offset: try int(d, at + 42, 4)))
            at += 46 + nameLength + extraLength + commentLength
        }
        return out
    }

    /// The entry's bytes, checked against its recorded size and CRC.
    static func data(of e: Entry, in d: Data) throws -> Data {
        guard e.flags & 1 == 0 else { throw DzindeError.importFailed("“\(e.name)” is password-protected.") }
        guard try int(d, e.offset, 4) == 0x0403_4b50 else { throw damaged }
        let start = e.offset + 30 + (try int(d, e.offset + 26, 2)) + (try int(d, e.offset + 28, 2))
        guard start + e.packedSize <= d.count else { throw damaged }
        let packed = d[(d.startIndex + start)..<(d.startIndex + start + e.packedSize)]
        let out: Data?
        switch e.method {
        case 0: out = Data(packed)
        case 8: out = GrampsCodec.inflated(packed, windowBits: -MAX_WBITS, limit: min(e.size, GrampsCodec.maxUnpacked))
        default: throw DzindeError.importFailed("“\(e.name)” is compressed in a way Dzinde can't read.")
        }
        guard let out, out.count == e.size,
              out.withUnsafeBytes({ UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))) }) == e.crc else { throw damaged }
        return out
    }
}

/// RootsMagic backups (.rmbackup): a zip holding the tree and, when chosen in RootsMagic, its media files.
public enum RMBackup {
    /// Unpacks `backup` into a new tree at `tree`, which must not exist yet. Other files in the backup go to "<tree> Media",
    /// and photo links that don't lead anywhere on this Mac are pointed at the unpacked file sharing the most of their path.
    /// Returns what was left out. On failure nothing is left behind.
    @discardableResult
    public static func restore(_ backup: URL, to tree: URL) throws -> [String] {
        let fm = FileManager.default
        let archive = try Data(contentsOf: backup, options: .mappedIfSafe)
        let files = try ZipArchive.entries(archive).filter { !$0.name.hasSuffix("/") }
        // ponytail: RootsMagic writes one tree, at the top; take the shallowest if there are more
        guard let main = files.filter({ $0.name.lowercased().hasSuffix(".rmtree") }).min(by: { pathParts($0.name).count < pathParts($1.name).count }) else {
            throw DzindeError.invalidDatabase("“\(backup.lastPathComponent)” has no family tree (.rmtree) in it.")
        }
        guard !fm.fileExists(atPath: tree.path) else { throw DzindeError.fileAlreadyExists(tree.path) }
        let folder = URL(fileURLWithPath: tree.deletingPathExtension().path + " Media")
        let folderExisted = fm.fileExists(atPath: folder.path)
        for suffix in ["-wal", "-shm"] { try? fm.removeItem(atPath: tree.path + suffix) } // another file's journal would be replayed into this one
        try fm.createDirectory(at: tree.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ZipArchive.data(of: main, in: archive).write(to: tree, options: .withoutOverwriting)

        var db: GenealogyDatabase?
        do {
            let opened = try GenealogyDatabase.open(at: tree.path)
            db = opened
            var warnings: [String] = [], unpacked: [(parts: [String], url: URL)] = []
            for e in files where e.name != main.name {
                let parts = pathParts(e.name)
                guard !parts.isEmpty, !parts.contains("..") else { warnings.append("Left out “\(e.name)”, which points outside the backup."); continue }
                let url = parts.reduce(folder) { $0.appendingPathComponent($1) }
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try ZipArchive.data(of: e, in: archive).write(to: url, options: .withoutOverwriting)
                unpacked.append((parts.map { $0.lowercased() }, url))
            }
            if !unpacked.isEmpty {
                for m in try opened.allMedia() where !m.fileExists {
                    let wanted = Array(pathParts(m.fullPath).map { $0.lowercased() }.reversed())
                    func shared(_ parts: [String]) -> Int { zip(parts.reversed(), wanted).prefix { $0 == $1 }.count }
                    if let best = unpacked.max(by: { shared($0.parts) < shared($1.parts) }), shared(best.parts) > 0 {
                        try opened.updateMedia(m.id, filePath: best.url.path)
                    }
                }
            }
            opened.close()
            return warnings
        } catch {
            db?.close()
            for suffix in ["", "-wal", "-shm"] { try? fm.removeItem(atPath: tree.path + suffix) }
            if !folderExisted { try? fm.removeItem(at: folder) } // made by this call, so it holds only what it unpacked
            throw error
        }
    }

    /// Folder and file names from a zip entry or a Windows or Mac path, without drive letters or "." parts.
    private static func pathParts(_ path: String) -> [String] {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init).filter { $0 != "." && !($0.count == 2 && $0.hasSuffix(":")) }
    }
}
