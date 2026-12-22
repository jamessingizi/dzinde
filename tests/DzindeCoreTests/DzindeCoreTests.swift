import XCTest
import SQLite3
@testable import DzindeCore

final class DzindeCoreTests: XCTestCase {

    private func tempFile(_ name: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dzinde-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name)
    }

    func testRMDateParityWithRootsMagic() {
        let cases: [(String, String)] = [
            ("12 Jan 1850", "D.+18500112..+00000000.."),
            ("Jan 12, 1850", "D.+18500112..+00000000.."),
            ("abt 1850", "D.+18500000.A+00000000.."),
            ("bef Mar 1850", "DB+18500300..+00000000.."),
            ("bet 1850 and 1860", "DR+18500000..+18600000.."),
            ("from 1850 to 1860", "DS+18500000..+18600000.."),
            ("1750/51", "D.+17500000/.+00000000.."),
            ("Q2 1850", "D.+18500400.2+00000000.."),
            ("1850-01-12", "D.+18500112..+00000000.."),
            ("Christmas 1850", "TChristmas 1850"),
            ("", ".")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(RMDate.encode(input), expected, "Input: \(input)")
            XCTAssertEqual(RMDate.encode(RMDate.decode(expected)), expected)
        }
        XCTAssertEqual(RMDate.format("D.+18500112..+00000000..", style: "dmy"), "12 Jan 1850")
        XCTAssertEqual(RMDate.format("D.+18500112..+00000000..", style: "Mdy"), "January 12, 1850")
        XCTAssertTrue(RMDate.sortDate(RMDate.encode("bef 1850")) < RMDate.sortDate(RMDate.encode("1850")))
        XCTAssertTrue(RMDate.sortDate(RMDate.encode("1850")) < RMDate.sortDate(RMDate.encode("aft 1850")))
        XCTAssertEqual(RMDate.ageText(RMDate.encode("12 Jan 1850"), RMDate.encode("11 Jan 1900")), "49")
        XCTAssertEqual(RMDate.sentenceForm(RMDate.encode("12 Jan 1850")), "on 12 Jan 1850")
        XCTAssertEqual(RMDate.sentenceForm(RMDate.encode("abt 1850")), "about 1850")
    }

    func testTemplateEngine() {
        let vals = ["person": "John Smith", "Date": "on 1 Jan 1850", "Place": "in Ohio", "Desc": "architect"]
        let rendered = TemplateEngine.render("[person] worked as [Desc:A]< [Date]>< [Place]>< [Missing]>.") { k, m in
            let v = vals[k] ?? ""
            return TemplateEngine.applyTextModifier(v, modifier: m)
        }
        XCTAssertEqual(rendered, "John Smith worked as an architect on 1 Jan 1850 in Ohio.")
        XCTAssertEqual(TemplateEngine.nameValue("John /van Durren/ Jr.", modifier: "Reverse"), "van Durren, John, Jr.")
    }

    func testHartwellGEDCOMAndGrampsRoundTrip() throws {
        let dbURL = tempFile("hartwell.rmtree")
        let db = try GenealogyDatabase.create(at: dbURL.path, overwrite: true)
        defer { db.close() }

        let samplePath = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("samples/hartwell.ged")
        XCTAssertTrue(FileManager.default.fileExists(atPath: samplePath.path))

        let report = try GEDCOMCodec.importFile(at: samplePath, into: db)
        XCTAssertGreaterThan(report.people, 5)
        XCTAssertGreaterThan(report.families, 1)
        XCTAssertGreaterThan(report.sources, 1)
        XCTAssertGreaterThan(report.citations, 1)

        // Verify RMNOCASE lookup works
        let count = try db.connection.scalarInt("SELECT COUNT(*) FROM NameTable WHERE Surname='hartwell';")
        XCTAssertGreaterThan(count, 2)

        // Verify Gramps features: reusable note + color tag + hierarchical places
        let tagID = try db.createTag(name: "Immigrant Ancestor", colorHex: "#266D4E")
        let people = try db.allPeople()
        let thomas = try XCTUnwrap(people.first(where: { $0.given.contains("Thomas") && $0.surname == "Hartwell" }))
        try db.assignTag(tagID, to: .person, ownerID: thomas.id)
        try db.saveReusableNote(title: "Voyage Research", category: "Oral History", body: "Sailed from Liverpool in 1834.", linkToOwner: (.person, thomas.id))

        let detail = try db.personDetail(thomas.id)
        XCTAssertEqual(detail.tags.count, 1)
        XCTAssertEqual(detail.reusableNotes.count, 2) // 1 imported from GEDCOM @N1@ + 1 added above
        XCTAssertFalse(detail.narrativeSummary.isEmpty)

        // Verify analysis tools: relationships, search, problems, duplicates, merge, DataClean
        let trees = try AnalysisTools.countTrees(in: db)
        XCTAssertGreaterThanOrEqual(trees.count, 1)
        let searchHits = try AnalysisTools.findEverywhere(in: db, query: "Liverpool")
        XCTAssertGreaterThan(searchHits.count, 0)
        let dupA = try db.addPerson(given: "Thomas", surname: "HARTWELL", sex: .male, birthDate: "1808")
        let clean = try AnalysisTools.dataCleanSuggestions(in: db)
        XCTAssertTrue(clean.contains(where: { $0.issue.contains("ALL-CAPS") }))
        let fixed = try AnalysisTools.applyDataClean(in: db, suggestions: clean)
        XCTAssertGreaterThan(fixed, 0)
        let dups = try AnalysisTools.findDuplicates(in: db, minScore: 60)
        XCTAssertTrue(dups.contains(where: { ($0.personA.id == thomas.id && $0.personB.id == dupA) || ($0.personB.id == thomas.id && $0.personA.id == dupA) }))
        try AnalysisTools.mergePeople(in: db, keepID: thomas.id, dropID: dupA)
        XCTAssertEqual(try db.allPeople().count, report.people)

        // Sync journal populated
        let syncStatus = try db.syncStatus()
        XCTAssertGreaterThan(syncStatus.pendingChangeCount, 0)
        XCTAssertFalse(try db.exportSyncDeltaJSON().isEmpty)

        // Places hierarchy & map coordinates
        let mapPoints = try db.mapPoints()
        XCTAssertGreaterThan(mapPoints.count, 0)
        let places = try db.allPlaces()
        XCTAssertTrue(places.contains(where: { $0.parentPlaceID > 0 }))

        // Pedigree, Descendants, Timeline, Reports
        let ped = try db.pedigree(rootID: thomas.id, generations: 4)
        XCTAssertNotNil(ped.people[1])
        let desc = try db.descendants(rootID: thomas.id, generations: 4)
        XCTAssertNotNil(desc)
        let spans = try db.timelineSpans()
        XCTAssertGreaterThan(spans.count, 3)

        for r in ReportGenerator.catalog {
            let html = try ReportGenerator.render(reportID: r.id, db: db, personID: thomas.id)
            XCTAssertTrue(html.contains("<!doctype html>"), "Report \(r.id) missing doctype")
        }

        // Gramps compressed .gramps export & re-import
        let grampsURL = tempFile("hartwell.gramps")
        try GrampsCodec.exportFile(from: db, to: grampsURL, compressed: true)
        let db2URL = tempFile("reimported.rmtree")
        let db2 = try GenealogyDatabase.create(at: db2URL.path, overwrite: true)
        defer { db2.close() }
        let grReport = try GrampsCodec.importFile(at: grampsURL, into: db2)
        XCTAssertEqual(grReport.people, report.people)
        XCTAssertEqual(grReport.tags, 1)
        XCTAssertGreaterThanOrEqual(grReport.notes, 1)
        XCTAssertGreaterThan(try db2.allPlaces().count, 0)

        // GEDCOM export & re-import with privacy
        let gedText = try GEDCOMCodec.export(from: db, options: GEDCOMExportOptions(privatizeLiving: true))
        XCTAssertTrue(gedText.contains("0 HEAD"))
        XCTAssertTrue(gedText.contains("0 TRLR"))
    }

    private func importedSample(_ name: String = "sample.rmtree") throws -> GenealogyDatabase {
        let db = try GenealogyDatabase.create(at: tempFile(name).path)
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("samples/hartwell.ged")
        _ = try GEDCOMCodec.importFile(at: sample, into: db)
        return db
    }

    func testGEDCOMDates() {
        for (input, expected) in [("abt 12 Jan 1850", "ABT 12 JAN 1850"), ("bet 1850 and 1860", "BET 1850 AND 1860"),
                                  ("Christmas 1850", "(Christmas 1850)"), ("Q2 1850", "BET APR 1850 AND JUN 1850"), ("", "")] {
            XCTAssertEqual(RMDate.gedcom(RMDate.encode(input)), expected)
        }
    }

    func testGEDCOMRoundTripKeepsEverything() throws {
        let db = try importedSample()
        defer { db.close() }
        let child = try XCTUnwrap(db.allPeople().first { $0.hasParents })
        try db.addFact(ownerType: .person, ownerID: child.id, factTypeID: 1000, date: "abt 1850", description: "Law")
        let photo = tempFile("portrait.jpg")
        try db.addMedia(filePath: photo.path, caption: "Portrait", linkToOwner: (.person, child.id))

        let all = GEDCOMExportOptions(privatizeLiving: false, excludePrivate: false)
        let first = try GEDCOMCodec.export(from: db, options: all)
        let copy = try GenealogyDatabase.create(at: tempFile("copy.rmtree").path)
        defer { copy.close() }
        let report = try GEDCOMCodec.importText(first, into: copy)
        XCTAssertEqual(report.warnings, [])
        let a = try db.statistics(), b = try copy.statistics()
        XCTAssertEqual([a.people, a.families, a.events, a.sources, a.citations, a.media, a.earliestYear, a.latestYear],
                       [b.people, b.families, b.events, b.sources, b.citations, b.media, b.earliestYear, b.latestYear])
        XCTAssertEqual(try db.mapPoints().count, try copy.mapPoints().count)
    }

    func testGEDCOMExportHidesPrivateAndLivingPeople() throws {
        let db = try GenealogyDatabase.create(at: tempFile("private.rmtree").path)
        defer { db.close() }
        let living = try db.addPerson(given: "Rudo", surname: "Moyo", sex: .female, birthDate: "4 May 1990", living: true)
        let secret = try db.addPerson(given: "Tendai", surname: "Moyo", sex: .male, birthDate: "1950")
        let family = try db.linkSpouse(personID: living, spouseID: secret)
        try db.addFact(ownerType: .family, ownerID: family, factTypeID: 300, date: "9 Sep 2015", place: "Harare")
        try db.updatePerson(secret, isPrivate: true)

        let text = try GEDCOMCodec.export(from: db)
        for leak in ["Rudo", "Tendai", "1990", "2015", "Harare", "@I\(secret)@"] {
            XCTAssertFalse(text.contains(leak), "Leaked \(leak)")
        }
        for id in ["pedigreeSVG", "fanChartSVG", "individualSummary", "familyGroupSheet", "ahnentafel", "narrativeRegister"] {
            let html = try ReportGenerator.render(reportID: id, db: db, personID: living, privatizeLiving: true)
            XCTAssertFalse(html.contains("Rudo") || html.contains("1990"), "\(id) names a living person")
        }

        // From the other side too: a dead husband's reports mustn't date his marriage to her or cite her sources.
        let husband = try db.addPerson(given: "Farai", surname: "Dube", sex: .male, birthDate: "1940", deathDate: "2020", living: false)
        let second = try db.linkSpouse(personID: living, spouseID: husband)
        try db.addFact(ownerType: .family, ownerID: second, factTypeID: 300, date: "3 Mar 1999", place: "Mutare")
        let child = try db.addPerson(given: "Chipo", surname: "Dube", sex: .female, living: true)
        try db.linkChild(familyID: second, childID: child)
        _ = try db.addCitation(sourceID: db.saveSource(name: "Chipo's birth certificate"), ownerType: .person, ownerID: child)
        let bride = try db.addPerson(given: "Nyasha", surname: "Banda", sex: .female, birthDate: "1995", living: true)
        let herBirth = try db.connection.scalarInt("SELECT EventID FROM EventTable WHERE OwnerType=0 AND OwnerID=\(bride);")
        let hers = try db.linkSpouse(personID: bride, spouseID: db.addPerson(given: "Tatenda", surname: "Zulu", sex: .male, living: false))
        let herWedding = try db.addFact(ownerType: .family, ownerID: hers, factTypeID: 300, date: "7 Jul 2019", place: "Gweru")
        for event in [herBirth, herWedding] { _ = try db.addWitness(eventID: event, personID: husband) }
        _ = try db.addCitation(sourceID: db.saveSource(name: "Wedding album"), ownerType: .event, ownerID: herWedding)
        XCTAssertEqual(try db.personDetail(husband).facts.filter { $0.shared != nil }.count, 2, "The app itself still shows them")
        try db.updatePerson(bride, sex: .unknown) // a problem to report
        let audit = try ReportGenerator.render(reportID: "problemAudit", db: db, personID: nil, privatizeLiving: true)
        XCTAssertFalse(audit.contains("Nyasha")); XCTAssertTrue(audit.contains("hidden."))
        XCTAssertTrue(try ReportGenerator.render(reportID: "problemAudit", db: db, personID: nil).contains("Nyasha"))
        for id in ["individualSummary", "familyGroupSheet", "narrativeRegister"] {
            let html = try ReportGenerator.render(reportID: id, db: db, personID: husband, privatizeLiving: true)
            XCTAssertTrue(html.contains("Farai"), id)
            for leak in ["1999", "Mutare", "Chipo", "Rudo", "Nyasha", "1995", "2019", "Gweru", "Wedding album"] { XCTAssertFalse(html.contains(leak), "\(id) leaked \(leak)") }
            XCTAssertTrue(try ReportGenerator.render(reportID: id, db: db, personID: husband).contains("1999"), "\(id) shows it when nothing is hidden")
        }
    }

    func testBackupIsCompleteAndNeverReplacesTheOpenFile() throws {
        let db = try importedSample()
        defer { db.close() }
        XCTAssertThrowsError(try db.backup(to: URL(fileURLWithPath: db.path)))
        XCTAssertGreaterThan(try db.allPeople().count, 0)

        let target = tempFile("backup.rmtree")
        _ = try db.backup(to: target)
        _ = try db.backup(to: target) // replacing an older backup works too
        let restored = try GenealogyDatabase.open(at: target.path)
        defer { restored.close() }
        XCTAssertEqual(try restored.allPeople().count, try db.allPeople().count)
    }

    func testEditingATaskKeepsRootsMagicFields() throws {
        let db = try GenealogyDatabase.create(at: tempFile("tasks.rmtree").path)
        defer { db.close() }
        let id = try db.saveTask(name: "Find will")
        try db.connection.run("UPDATE TaskTable SET RefNumber='R7', Date3='D.+18500112..+00000000..', Filename='will.pdf' WHERE TaskID=?;", [.int(Int64(id))])
        try db.saveTask(taskID: id, name: "Find the will", status: .completed)
        let row = try XCTUnwrap(db.connection.queryOne("SELECT * FROM TaskTable WHERE TaskID=?;", [.int(Int64(id))]))
        XCTAssertEqual([row.string("RefNumber"), row.string("Date3"), row.string("Filename"), row.string("Name")],
                       ["R7", "D.+18500112..+00000000..", "will.pdf", "Find the will"])
    }

    func testMergeKeepsOneFamilyAndRefusesImpossiblePairs() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dzinde-merge-\(UUID().uuidString).rmtree")
        let db = try GenealogyDatabase.create(at: url.path)
        defer { db.close(); try? FileManager.default.removeItem(at: url) }
        func person(_ name: String, _ sex: Sex) throws -> Int { try db.addPerson(given: name, surname: "Moyo", sex: sex) }
        let john = try person("John", .male), jon = try person("Jon", .male), mary = try person("Mary", .female)
        let ann = try person("Ann", .female), tendai = try person("Tendai", .male), father = try person("Farai", .male)
        // The same marriage entered twice, once for each spelling, with one child in common and one not.
        let one = try db.linkSpouse(personID: john, spouseID: mary), two = try db.linkSpouse(personID: jon, spouseID: mary)
        XCTAssertNotEqual(one, two)
        try db.linkChild(familyID: one, childID: ann); try db.linkChild(familyID: two, childID: ann); try db.linkChild(familyID: two, childID: tendai)
        try db.addFact(ownerType: .family, ownerID: two, factTypeID: 300, date: "1 May 1880")
        _ = try db.linkParent(of: jon, parentID: father, asFather: true)

        XCTAssertThrowsError(try AnalysisTools.mergePeople(in: db, keepID: john, dropID: mary))
        XCTAssertThrowsError(try AnalysisTools.mergePeople(in: db, keepID: ann, dropID: mary))
        try AnalysisTools.mergePeople(in: db, keepID: john, dropID: jon)

        let merged = try db.personDetail(john)
        XCTAssertEqual(merged.spouses.count, 1)
        XCTAssertEqual(merged.spouses.first?.children.map(\.id).sorted(), [ann, tendai].sorted())
        XCTAssertEqual(merged.spouses.first?.marriage?.date, "1 May 1880")
        XCTAssertEqual(merged.parents.first?.father?.id, father, "the dropped person's parents move across")
        XCTAssertTrue(merged.summary.hasParents)
        XCTAssertEqual(try db.personDetail(tendai).parents.first?.father?.id, john)

        // Nobody can be their own ancestor or spouse.
        XCTAssertThrowsError(try db.linkParent(of: father, parentID: ann, asFather: false))
        XCTAssertThrowsError(try db.addChildToPerson(parentID: john, childID: john))
        XCTAssertThrowsError(try db.linkSpouse(personID: john, spouseID: john))
    }

    func testLifeStoryNamesThePersonOnceAndRenamingKeepsHiddenFields() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dzinde-story-\(UUID().uuidString).rmtree")
        let db = try GenealogyDatabase.create(at: url.path)
        defer { db.close(); try? FileManager.default.removeItem(at: url) }
        let id = try db.addPerson(given: "Rudo", surname: "Moyo", sex: .female, birthDate: "1850", deathDate: "1920")
        try db.addFact(ownerType: .person, ownerID: id, factTypeID: 26, description: "Teacher")
        let story = try db.personDetail(id).narrativeSummary
        XCTAssertEqual(story.components(separatedBy: "Rudo Moyo").count, 2, story)
        XCTAssertTrue(story.contains("She"), story)
        XCTAssertLessThan(story.range(of: "eacher")!.lowerBound, story.range(of: "died")!.lowerBound, story)

        let name = try XCTUnwrap(db.personDetail(id).names.first)
        try db.connection.run("UPDATE NameTable SET Language='sn', Sentence='custom' WHERE NameID=?;", [.int(Int64(name.id))])
        try db.saveName(nameID: name.id, ownerID: id, given: "Rudo Grace", surname: "Moyo", isPrimary: true)
        let row = try XCTUnwrap(db.connection.queryOne("SELECT Given, Language, Sentence FROM NameTable WHERE NameID=?;", [.int(Int64(name.id))]))
        XCTAssertEqual([row.string("Given"), row.string("Language"), row.string("Sentence")], ["Rudo Grace", "sn", "custom"])
    }
}

// MARK: - Exchanging files with other programs

extension DzindeCoreTests {
    /// Everything these formats can hold, in one small tree.
    private func richTree() throws -> (db: GenealogyDatabase, person: Int) {
        let db = try GenealogyDatabase.create(at: tempFile("rich.rmtree").path)
        let id = try db.addPerson(given: "Rudo", surname: "Moyo", sex: .female, prefix: "Dr", suffix: "II", nickname: "Ru", note: "First line\n0 @I99@ INDI\nmail me@example.org")
        let father = try db.addPerson(given: "Tendai", surname: "Moyo", sex: .male, birthDate: "1810")
        let mother = try db.addPerson(given: "Chipo", surname: "Ncube", sex: .female, birthDate: "1815")
        let family = try db.linkSpouse(personID: father, spouseID: mother)
        try db.linkChild(familyID: family, childID: id, relFather: .step, relMother: .birth)
        for (type, date) in [(1, "abt 1840"), (29, "from 1860 to 1870"), (18, "bef Mar 1851"), (26, "aft 1855"), (24, "bet 1846 and 1850"), (2, "est 1902"), (28, "calc 1861"), (3, "Easter 1841")] {
            try db.addFact(ownerType: .person, ownerID: id, factTypeID: type, date: date, place: "Harare, Zimbabwe", description: "About \(type)", note: "Note \(type)")
        }
        let wedding = try db.addFact(ownerType: .family, ownerID: family, factTypeID: 300, date: "4 Jul 1835", place: "Bulawayo, Zimbabwe")
        try db.addWitness(eventID: wedding, personID: id, roleID: db.roleID(named: "Flower girl", eventType: 300))
        try db.addFact(ownerType: .person, ownerID: id, factTypeID: db.factTypeID(named: "Beekeeping", ownerType: .person), date: "1880", description: String(repeating: "honey & wax ", count: 60) + "end")
        let source = try db.saveSource(name: "Parish Register", fields: ["Author": "St Mary's", "Publisher": "Harare, 1901", "Footnote": "A footnote of my own"])
        try db.linkRepository(addressID: db.saveAddress(name: "National Archives", city: "Harare"), sourceID: source, callNumber: "PR 12")
        try db.addCitation(sourceID: source, ownerType: .person, ownerID: id, citationName: "p. 12", fields: ["Page": "p. 12"], quality: "OPD", comments: "Faded")
        try db.saveReusableNote(title: "Shared", body: "Shared by two people", linkToOwner: (.person, id))
        try db.addAssociation(personID: id, otherID: father, role: "Godfather")
        try db.saveName(ownerID: id, given: "Rudo", surname: "Sibanda", nameType: .married)
        return (db, id)
    }

    /// Every fact, name and link as text, so two trees can be compared.
    private func contents(_ db: GenealogyDatabase) throws -> [String] {
        try db.allPeople().flatMap { p -> [String] in
            let d = try db.personDetail(p.id)
            // Imports copy shared notes into the person's own note, where RootsMagic can see them.
            let own = d.note.replacingOccurrences(of: "Shared by two people", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ["\(p.given)|\(p.surname)|\(p.sex)|\(own)"]
                + d.names.map { "name \($0.given)|\($0.surname)|\($0.prefix)|\($0.suffix)|\($0.nickname)|\($0.isPrimary ? "" : $0.nameType.label)" }
                + d.facts.map { "fact \(p.given) \($0.typeName)|\($0.dateText)|\($0.place)|\($0.description)|\($0.note)|\($0.shared?.role ?? "")" }
                + d.parents.map { "parents \(p.given) \($0.relFather)|\($0.relMother)" }
                + d.citations.map { "cites \($0.sourceName)|\($0.citationName)|\($0.quality)|\($0.comments)" }
                + d.reusableNotes.map { "note \($0.body)" }
                + d.associations.map { "knows \($0.theirRole)" }
        }.sorted()
    }

    func testEveryFormatKeepsNamesDatesNotesAndLinks() throws {
        let (db, _) = try richTree()
        defer { db.close() }
        let expected = try contents(db)
        let everything = { GEDCOMExportOptions(privatizeLiving: false, excludePrivate: false, version: $0) }
        for (name, text) in [("5.5.1", try GEDCOMCodec.export(from: db, options: everything(.v5_5_1))), ("7.0", try GEDCOMCodec.export(from: db, options: everything(.v7)))] {
            XCTAssertTrue(name == "7.0" || text.split(separator: "\n").allSatisfy { $0.utf8.count <= 255 }, "\(name) has an overlong line")
            let copy = try GenealogyDatabase.create(at: tempFile("copy-\(name).rmtree").path)
            defer { copy.close() }
            XCTAssertEqual(try GEDCOMCodec.importText(text, into: copy).warnings, [], name)
            XCTAssertEqual(try contents(copy), expected, name)
            XCTAssertEqual(try copy.allSources().first?.fields["Footnote"], "A footnote of my own", name)
        }
        let copy = try GenealogyDatabase.create(at: tempFile("copy-gramps.rmtree").path)
        defer { copy.close() }
        let file = tempFile("copy.gramps")
        try GrampsCodec.exportFile(from: db, to: file)
        XCTAssertEqual(try GrampsCodec.importFile(at: file, into: copy).warnings, [])
        // Gramps files hold every note as a shared one, so compare the rest.
        let withoutNotes = { (c: [String]) in c.filter { !$0.hasPrefix("note ") } }
        XCTAssertEqual(withoutNotes(try contents(copy)), withoutNotes(expected))
        // Going round again must not copy notes into notes.
        let again = try GrampsCodec.exportXML(from: copy)
        XCTAssertEqual(again.components(separatedBy: "Shared by two people").count, 2)
    }

    func testGrampsPackageCarriesPhotosAndStaysInItsFolder() throws {
        let (db, person) = try richTree()
        defer { db.close() }
        let photo = URL(fileURLWithPath: db.path).deletingLastPathComponent().appendingPathComponent("Großmutter.jpg")
        try Data("not really a photo".utf8).write(to: photo)
        try db.addMedia(filePath: photo.path, caption: "Portrait", linkToOwner: (.person, person))
        try db.addMedia(filePath: tempFile("lost.jpg").path)
        let package = tempFile("tree.gpkg")
        XCTAssertEqual(try GrampsCodec.exportFile(from: db, to: package, includingOutside: true).missing, ["lost.jpg"])
        try FileManager.default.removeItem(at: photo)

        let copy = try GenealogyDatabase.create(at: tempFile("unpacked.rmtree").path)
        defer { copy.close() }
        try GrampsCodec.importFile(at: package, into: copy)
        let path = try XCTUnwrap(copy.allMedia().first { $0.caption == "Portrait" }?.fullPath)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "not really a photo")

        // A hostile package can't write outside the tree's own media folder.
        let evil = tempFile("evil.gpkg"), marker = "escaped-\(UUID().uuidString).txt"
        try TarArchive.pack([("data.gramps", Data(GrampsCodec.exportXML(from: db).utf8)), ("../../\(marker)", Data("x".utf8))]).write(to: evil)
        let target = try GenealogyDatabase.create(at: tempFile("target.rmtree").path)
        defer { target.close() }
        try GrampsCodec.importFile(at: evil, into: target)
        let folder = URL(fileURLWithPath: target.path).deletingLastPathComponent()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("target Media/\(marker)").path))
    }

    func testImportsKeepPrivacy() throws {
        let year = Calendar.current.component(.year, from: Date())
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?><database xmlns="http://gramps-project.org/xml/1.7.2/"><header><created date="2026-01-01" version="6"/></header>
        <events><event handle="e1" change="0" id="E1"><type>Birth</type><dateval val="\(year - 40)"/></event><event handle="e2" change="0" id="E2"><type>Birth</type><dateval val="1850"/><attribute type="Cause" value="Hush-cause" priv="1"/></event></events>
        <people><person handle="p1" change="0" id="I1"><gender>F</gender><name type="Birth Name"><first>Rudo</first><surname>Moyo</surname></name><eventref hlink="e1" role="Primary"/></person>
        <person handle="p2" change="0" id="I2"><gender>M</gender><name type="Birth Name"><first>Undated</first><surname>Moyo</surname></name></person>
        <person handle="p3" change="0" id="I3" priv="1"><gender>M</gender><name type="Birth Name"><first>Secret</first><surname>Moyo</surname></name><citationref hlink="c1"/></person>
        <person handle="p4" change="0" id="I4"><gender>M</gender><name type="Birth Name"><first>Old</first><surname>Moyo</surname></name><eventref hlink="e2" role="Primary"><attribute type="Nurse" value="Hush-nurse" priv="1"/><attribute type="Weather" value="Sunny"/></eventref><eventref hlink="e1" role="Witness" priv="1"/><url priv="1" href="https://hush.example" type="Web"/><url href="https://open.example" type="Web"/><personref hlink="p1" rel="Hush-friend" priv="1"/><noteref hlink="n1"/><noteref hlink="n2"/><citationref hlink="c1"/></person></people>
        <notes><note handle="n1" change="0" id="N1" priv="1" type="General"><text>Whispered story</text></note><note handle="n2" change="0" id="N2" type="General"><text>Open story</text></note></notes>
        <families><family handle="f1" change="0" id="F1"><mother hlink="p1"/><childref hlink="p2"/></family></families>
        <citations><citation handle="c1" change="0" id="C1" priv="1"><page>Hidden page</page><confidence>2</confidence><sourceref hlink="s1"/></citation></citations>
        <sources><source handle="s1" change="0" id="S1"><stitle>Letters</stitle></source></sources></database>
        """
        let db = try GenealogyDatabase.create(at: tempFile("privacy.rmtree").path)
        defer { db.close() }
        let mine = try db.addPerson(given: "Set", surname: "ByHand", living: true)
        try GrampsCodec.importXMLData(Data(xml.utf8), into: db)
        XCTAssertEqual(try db.personSummary(mine)?.living, true, "An import must not change people already in the tree")
        let text = try GEDCOMCodec.export(from: db)
        for leak in ["Rudo", "Undated", "Secret", "Hidden page", "Whispered", "Hush", "hush", "\(year - 40)"] { XCTAssertFalse(text.contains(leak), "Leaked \(leak)") }
        XCTAssertTrue(text.contains("Old") && text.contains("Open story") && text.contains("Sunny"))
        let old = try XCTUnwrap(try db.allPeople().first { $0.given == "Old" })
        XCTAssertFalse(try db.personDetail(old.id).note.contains("Whispered"), "A private note mustn't land in a field that can't be private")
        let whispered = try XCTUnwrap(try db.allReusableNotes().first { $0.body == "Whispered story" })
        let kept = try db.allReusableNotes().filter(\.isPrivate).map(\.body).joined(separator: "|")
        for detail in ["Hush-nurse", "Hush-cause", "https://hush.example", "Hush-friend", "Witness"] { XCTAssertTrue(kept.contains(detail), "Lost \(detail)") }
        XCTAssertEqual(try db.people(linkedToNote: whispered.id).map(\.id), [old.id], "It's still his, as a private note")
        XCTAssertThrowsError(try GrampsCodec.importXMLData(Data("<html/>".utf8), into: db))
        XCTAssertThrowsError(try GEDCOMCodec.importText("Dear diary,\nnothing happened.", into: db))
    }

    func testReportsLeaveOutPrivateRecords() throws {
        let db = try GenealogyDatabase.create(at: tempFile("reports.rmtree").path)
        defer { db.close() }
        try db.enableUndo()
        func mark(_ table: String, _ key: String, _ id: Int) throws { try db.connection.run("UPDATE \(table) SET IsPrivate=1 WHERE \(key)=\(id);") }
        let dad = try db.addPerson(given: "Farai", surname: "Dube", sex: .male, birthDate: "1801", deathDate: "1880", living: false)
        let mum = try db.addPerson(given: "Hushmum", surname: "Hushborn", sex: .female, birthDate: "1802", living: false)
        let gran = try db.addPerson(given: "Grannie", surname: "Moyo", sex: .female, living: false)
        let couple = try db.linkSpouse(personID: dad, spouseID: mum)
        try db.linkChild(familyID: db.linkSpouse(personID: gran, spouseID: 0), childID: mum)
        let kid = try db.addPerson(given: "Chipo", surname: "Dube", sex: .female, birthDate: "1833", living: false)
        let hushKid = try db.addPerson(given: "Hushkid", surname: "Dube", sex: .male, birthDate: "1834", living: false)
        let fostered = try db.addPerson(given: "Hushlinked", surname: "Zulu", sex: .male, living: false)
        try db.linkChild(familyID: couple, childID: kid)
        try db.linkChild(familyID: couple, childID: hushKid)
        try db.linkChild(familyID: couple, childID: fostered, isPrivate: true)
        try db.addFact(ownerType: .family, ownerID: couple, factTypeID: 300, date: "1830", place: "Harare")
        try mark("EventTable", "EventID", db.addFact(ownerType: .person, ownerID: dad, factTypeID: 29, date: "1844", place: "Hush Prison"))
        try mark("EventTable", "EventID", db.connection.scalarInt("SELECT EventID FROM EventTable WHERE OwnerType=0 AND OwnerID=\(dad) AND EventType=2;"))
        try mark("NameTable", "NameID", db.saveName(ownerID: dad, given: "Hushalias", surname: "Dube"))
        let hushFamily = try db.linkSpouse(personID: dad, spouseID: db.addPerson(given: "Hushsecond", surname: "Banda", sex: .female, living: false))
        try mark("FamilyTable", "FamilyID", hushFamily)
        let secret = try db.saveSource(name: "Hush diary", isPrivate: true)
        _ = try db.addCitation(sourceID: secret, ownerType: .person, ownerID: dad)
        _ = try db.addCitation(sourceID: db.saveSource(name: "Parish register"), ownerType: .person, ownerID: dad)
        _ = try db.addCitation(sourceID: db.saveSource(name: "Census"), ownerType: .person, ownerID: dad, citationName: "Hush page", fields: ["Page": "Hush page"], isPrivate: true)
        let note = try db.saveReusableNote(title: "n", body: "Hush story", isPrivate: true)
        try db.linkReusableNote(noteID: note, ownerType: .person, ownerID: dad)
        try db.connection.run("UPDATE PersonTable SET Note='Open story\n\nHush story' WHERE PersonID=\(dad);")
        for p in [mum, hushKid] { try db.updatePerson(p, isPrivate: true) }

        for report in ReportGenerator.catalog {
            for person in report.requiresPerson ? [dad, kid, fostered] : [dad] where !(person == fostered) || report.id == "ahnentafel" {
                let html = try ReportGenerator.render(reportID: report.id, db: db, personID: person, excludePrivate: true).replacingOccurrences(of: "Hushlinked", with: person == fostered ? "" : "Hushlinked")
                    .replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression) // chart coordinates
                if report.requiresPerson { XCTAssertFalse(html.contains("Grannie"), "\(report.id) goes on past a private mother") }
                for leak in ["Hush", "hush", "1844", "1880", "1834", person == fostered ? "Farai" : "1802"] { XCTAssertFalse(html.contains(leak), "\(report.id) for \(person) leaked \(leak)") }
            }
            if report.requiresPerson {
                let html = try ReportGenerator.render(reportID: report.id, db: db, personID: mum, excludePrivate: true)
                XCTAssertTrue(html.contains("marked private")); XCTAssertFalse(html.contains("Hush"), report.id)
            }
        }
        let open = try ReportGenerator.render(reportID: "individualSummary", db: db, personID: dad, excludePrivate: true)
        for kept in ["Farai", "1801", "Chipo", "Open story", "Parish register", "1830"] { XCTAssertTrue(open.contains(kept), "Lost \(kept)") }
        XCTAssertFalse(open.contains("were married"), "Only one of them is named")
        let all = try ReportGenerator.render(reportID: "individualSummary", db: db, personID: dad)
        for shown in ["Hushmum", "Hushkid", "Hushsecond", "1844", "Hush diary", "Hush story"] { XCTAssertTrue(all.contains(shown), "The option is off, but \(shown) is missing") }

        // Someone both living and private is hidden before the living checks look, so their marriage must go with them.
        let widower = try db.addPerson(given: "Tapiwa", surname: "Ncube", sex: .male, birthDate: "1940", living: false)
        let hushWife = try db.addPerson(given: "Hushwife", surname: "Ncube", sex: .female, living: true)
        let guest = try db.addPerson(given: "Guest", surname: "Ncube", sex: .male, living: false)
        let wedding = try db.addFact(ownerType: .family, ownerID: db.linkSpouse(personID: widower, spouseID: hushWife), factTypeID: 300, date: "1999", place: "Mutare")
        _ = try db.addWitness(eventID: wedding, personID: guest)
        try db.updatePerson(hushWife, isPrivate: true)
        for (id, person) in ["individualSummary", "familyGroupSheet", "narrativeRegister"].flatMap({ id in [(id, widower), (id, guest)] }) {
            let html = try ReportGenerator.render(reportID: id, db: db, personID: person, privatizeLiving: true, excludePrivate: true)
            for leak in ["1999", "Mutare", "Hushwife"] { XCTAssertFalse(html.contains(leak), "\(id) for \(person) leaked \(leak)") }
        }

        // One private note inside another, and two that overlap.
        for body in ["money", "He owed money to Tendai", "to Tendai in Gweru"] {
            try db.linkReusableNote(noteID: db.saveReusableNote(title: "n", body: body, isPrivate: true), ownerType: .person, ownerID: widower)
        }
        try db.connection.run("UPDATE PersonTable SET Note='Kept 👩‍👧 é. He owed money to Tendai in Gweru. Also kept' WHERE PersonID=\(widower);")
        let notes = try ReportGenerator.render(reportID: "individualSummary", db: db, personID: widower, excludePrivate: true)
        for leak in ["owed", "Tendai", "Gweru"] { XCTAssertFalse(notes.contains(leak), "Left \(leak) behind") }
        XCTAssertTrue(notes.contains("Kept 👩‍👧 é.") && notes.contains("Also kept"))

        // The app's own connection never saw the filter, and undo still works.
        XCTAssertEqual(try db.personSummary(mum)?.given, "Hushmum")
        let start = try db.undoPosition()
        try db.updatePerson(mum, isPrivate: false)
        _ = try db.revertEdits(after: start, through: db.undoPosition())
        XCTAssertEqual(try db.personSummary(mum)?.isPrivate, true)
    }

    func testPrivateGrampsRecordsWithNoFlagHereBecomePrivateNotes() throws {
        let person = { (h: String, extra: String) in "<person handle=\"\(h)\" id=\"\(h)\"><gender>M</gender><name type=\"Birth Name\"><first>\(h)</first><surname>Moyo</surname></name><eventref hlink=\"e1\" role=\"Primary\"/>\(extra)</person>" }
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?><database xmlns="http://gramps-project.org/xml/1.7.2/"><header/>
        <events><event handle="e1" id="E1"><type>Birth</type><dateval val="1850"/><place hlink="l2"/></event></events>
        <people>\(person("Dad", "<objref hlink=\"o1\"/><objref hlink=\"o2\" priv=\"1\"/><objref hlink=\"o3\"/>"))\(person("Kid", ""))\(person("Other", ""))
        <person handle="Alias" id="A"><gender>F</gender><name type="Birth Name" priv="1"><first>Hushname</first><surname>Hushsurname</surname></name><eventref hlink="e1" role="Primary"/></person></people>
        <families><family handle="f1" id="F1"><father hlink="Dad"/><childref hlink="Kid" priv="1"/><childref hlink="Other"/></family></families>
        <sources><source handle="s1" id="S1"><stitle>Letters</stitle><reporef hlink="r1"/><reporef hlink="r2"/></source></sources>
        <places><placeobj handle="l1" id="L1" type="Country"><pname value="Zimbabwe"/></placeobj><placeobj handle="l2" id="L2" priv="1" type="Farm"><pname value="Hush Farm"/><placeref hlink="l1"/></placeobj><placeobj handle="l3" id="L3" type="Building"><ptitle>Barn, Hush Yard</ptitle><pname value="Barn"/><placeref hlink="l4"/></placeobj><placeobj handle="l4" id="L4" priv="1" type="Farm"><pname value="Hush Yard"/><objref hlink="o2"/></placeobj></places>
        <objects><object handle="o1" id="O1" priv="1"><file src="hush1.jpg" mime="image/jpeg" description="Hush one"/></object><object handle="o2" id="O2"><file src="two.jpg" mime="image/jpeg" description="Shared two"/></object>
        <object handle="o3" id="O3"><file src="three.jpg" mime="image/jpeg" description="Open three"/></object></objects>
        <repositories><repository handle="r1" id="R1" priv="1"><rname>Hush Archive</rname></repository><repository handle="r2" id="R2"><rname>Open Archive</rname><url priv="1" href="https://hush.example"/></repository></repositories></database>
        """
        let db = try GenealogyDatabase.create(at: tempFile("flags.rmtree").path)
        defer { db.close() }
        try GrampsCodec.importXMLData(Data(xml.utf8), into: db)
        let people = Dictionary(uniqueKeysWithValues: try db.allPeople().map { ($0.given, $0.id) })
        let dad = try XCTUnwrap(people["Dad"]), kid = try XCTUnwrap(people["Kid"])
        let detail = try db.personDetail(dad)
        XCTAssertEqual(detail.media.map(\.caption), ["Open three"], "Neither the private photo nor the private link is an ordinary one")
        XCTAssertEqual(try db.personDetail(kid).parents.count, 1, "The app still shows a private child link")
        XCTAssertEqual(try db.allPlaces().map(\.name).filter { $0.contains("Hush") }, [])
        let kept = try db.allReusableNotes().filter(\.isPrivate).map(\.body).joined(separator: "|")
        for part in ["Hush one", "Shared two", "Hush Farm", "Hush Archive", "https://hush.example"] { XCTAssertTrue(kept.contains(part), "Lost \(part)") }

        for version in ["5.5.1", "7.0"] {
            var options = GEDCOMExportOptions(privatizeLiving: true)
            if version == "7.0" { options.version = .v7 }
            let text = try GEDCOMCodec.export(from: db, options: options)
            XCTAssertFalse(text.lowercased().contains("hush"), version)
            XCTAssertTrue(text.contains("Zimbabwe") && text.contains("Open Archive"), version)
            XCTAssertFalse(text.contains("CHIL @I\(kid)@"), version)
            XCTAssertEqual(text.components(separatedBy: "FAMC @").count, 2, "Only the open child link, \(version)")
        }
    }

    func testGrampsEventTitlesStayOutOfTheStory() throws {
        let db = try GenealogyDatabase.create(at: tempFile("story.rmtree").path)
        defer { db.close() }
        let id = try db.addPerson(given: "Lewis", surname: "Garner", sex: .male)
        try db.addFact(ownerType: .person, ownerID: id, factTypeID: 2, date: "28 Jun 1911", description: "Death of Garner, Lewis")
        try db.addFact(ownerType: .person, ownerID: id, factTypeID: db.factTypeID(named: "Occupation", ownerType: .person), date: "1880", description: "Master of Hounds, Leeds")
        try db.addFact(ownerType: .person, ownerID: id, factTypeID: 4, date: "1911")
        let story = try db.personDetail(id).narrativeSummary
        XCTAssertTrue(story.hasSuffix("He was buried in 1911."), story)
        XCTAssertFalse(story.contains("Death of"), story)
        XCTAssertTrue(story.contains("Master of Hounds, Leeds"), story)
        XCTAssertEqual(try db.personDetail(id).facts.last?.description, "Death of Garner, Lewis", "The record itself keeps the title")
    }

    func testNearbyPlacesShareAMarker() {
        let points = [(1, 53.80, -1.55), (2, 53.82, -1.52), (3, 40.7, -74.0)].map { MapPlacePoint(placeID: $0.0, name: "\($0.0)", latitude: $0.1, longitude: $0.2, events: []) }
        XCTAssertEqual(points.clustered(cell: 1).map { $0.map(\.placeID) }, [[1, 2], [3]])
        XCTAssertEqual(points.clustered(cell: 1, apart: 2).map { $0.map(\.placeID) }, [[1], [2], [3]])
        XCTAssertEqual(points.clustered(cell: 0).count, 3)
    }

    func testChildOfAnUnknownPartnerIsNotGivenTheSpouse() throws {
        let db = try GenealogyDatabase.create(at: tempFile("child.rmtree").path)
        defer { db.close() }
        let mother = try db.addPerson(given: "Eliza", surname: "Brook", sex: .female), husband = try db.addPerson(given: "Thomas", surname: "Hartwell", sex: .male)
        let couple = try db.linkSpouse(personID: mother, spouseID: husband)
        let first = try db.addPerson(given: "A", surname: ""), second = try db.addPerson(given: "B", surname: ""), third = try db.addPerson(given: "C", surname: "")
        let alone = try db.addChildToPerson(parentID: mother, childID: first)
        XCTAssertNotEqual(alone, couple)
        XCTAssertNil(try db.personDetail(first).parents.first?.father)
        XCTAssertEqual(try db.addChildToPerson(parentID: mother, childID: second), alone, "Both children share the one family")
        XCTAssertEqual(try db.addChildToPerson(parentID: mother, childID: third, familyID: couple), couple)
    }

    /// An imported file can name any path. Its contents must not end up in a package the user shares.
    func testImportedPathsCantLeakPrivateFiles() throws {
        let secret = tempFile("private-key"), marker = "TOP-SECRET-\(UUID().uuidString)"
        try Data(marker.utf8).write(to: secret)
        let inbox = secret.deletingLastPathComponent().appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let link = inbox.appendingPathComponent("photo.jpg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: secret)
        let paths = [secret.path, "file://\(secret.path)", "../private-key", "x/../../private-key", "%2e%2e/private-key", "photo.jpg", "/dev/zero"]

        let objects = paths.enumerated().map { "<object handle=\"o\($0)\" change=\"0\" id=\"O\($0)\"><file src=\"\($1)\" mime=\"image/jpeg\" description=\"d\"/></object>" }.joined()
        let gramps = inbox.appendingPathComponent("tree.gramps")
        try Data("<?xml version=\"1.0\"?><database xmlns=\"http://gramps-project.org/xml/1.7.2/\"><objects>\(objects)</objects></database>".utf8).write(to: gramps)
        let gedcom = inbox.appendingPathComponent("tree.ged")
        try Data(("0 HEAD\n1 GEDC\n2 VERS 5.5.1\n1 CHAR UTF-8\n" + paths.enumerated().map { "0 @M\($0)@ OBJE\n1 FILE \($1)\n" }.joined() + "0 TRLR\n").utf8).write(to: gedcom)

        for file in [gramps, gedcom] {
            let db = try GenealogyDatabase.create(at: tempFile("victim.rmtree").path)
            defer { db.close() }
            if file == gramps { try GrampsCodec.importFile(at: file, into: db) } else { try GEDCOMCodec.importFile(at: file, into: db) }
            XCTAssertEqual(try db.allMedia().count, paths.count, file.lastPathComponent)
            XCTAssertFalse(try db.allMedia().contains { $0.fullPath.contains("..") }, "Relative paths can't climb out")
            let package = tempFile("shared.gpkg")
            let result = try GrampsCodec.exportFile(from: db, to: package)
            XCTAssertFalse(result.leftOut.isEmpty)
            XCTAssertFalse(TarArchive.entries(try GrampsCodec.gunzipIfNeeded(Data(contentsOf: package))).contains { String(decoding: $0.data, as: UTF8.self).contains(marker) }, file.lastPathComponent)
            try GrampsCodec.exportFile(from: db, to: package, includingOutside: true)
            XCTAssertTrue(TarArchive.entries(try GrampsCodec.gunzipIfNeeded(Data(contentsOf: package))).contains { String(decoding: $0.data, as: UTF8.self).contains(marker) }, "Included once the user agrees")
            let real = secret.standardizedFileURL.resolvingSymlinksInPath().path
            XCTAssertEqual(Set(try GrampsCodec.outsideFiles(in: db)), [real], "The user is shown the real file, not the link's name")
        }
    }

    /// Trees made by the Python Dzinde store settings this app doesn't model; saving must keep them.
    func testSavingSettingsKeepsKeysFromOtherApps() throws {
        let db = try GenealogyDatabase.create(at: tempFile("py.rmtree").path)
        defer { db.close() }
        try db.connection.insert(into: "ConfigTable", values: [
            "RecType": .int(Int64(RMSchema.dzConfigRecType)), "Title": .text("Settings"),
            "DataRec": .text(#"{"dateFormat": "mdy", "colorNames": ["", "Red"], "personListColumns": ["birth", "death"]}"#)
        ])
        var s = try db.settings()
        XCTAssertEqual(s.dateFormat, "mdy")
        s.showIds = false
        try db.saveSettings(s)
        let raw = try XCTUnwrap(db.connection.queryOne("SELECT DataRec FROM ConfigTable WHERE Title='Settings';")?.data("DataRec"))
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        XCTAssertEqual(stored["colorNames"] as? [String], ["", "Red"])
        XCTAssertEqual(stored["personListColumns"] as? [String], ["birth", "death"])
        XCTAssertEqual(stored["showIds"] as? Bool, false)
        XCTAssertEqual(try db.settings().dateFormat, "mdy")
    }

    /// RootsMagic 11 stored these in this order in its own indexes; code-point order puts each pair the other way.
    func testNamesSortTheWayRootsMagicDoes() throws {
        let db = try GenealogyDatabase.create(at: tempFile("order.rmtree").path)
        defer { db.close() }
        let rootsMagicOrder = ["Book, Image copy (online, reprint)", "book, image copy (online)", "Census, Canada (microfilm, FHL copy)",
                               "Census, Canada (microfilm)", "Vital Records (state-level, online derivatives)", "Vital Records (state, amended)"]
        for name in rootsMagicOrder.reversed() { try db.connection.insert(into: "SourceTable", values: ["Name": .text(name)]) }
        XCTAssertEqual(try db.connection.query("SELECT Name FROM SourceTable ORDER BY Name;").map { $0.string("Name") }, rootsMagicOrder)
    }

    /// Indexes written in another order (as earlier builds and the Python app did) are rebuilt once, on open.
    func testOldIndexOrderIsRebuiltOnce() throws {
        let path = tempFile("old.rmtree").path
        try GenealogyDatabase.create(at: path).close()
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &raw), SQLITE_OK)
        sqlite3_create_collation_v2(raw, "RMNOCASE", SQLITE_UTF8, nil, { _, n1, p1, n2, p2 in // backwards, to stand in for any other order
            let a = String(decoding: UnsafeRawBufferPointer(start: p1, count: Int(n1)), as: UTF8.self)
            let b = String(decoding: UnsafeRawBufferPointer(start: p2, count: Int(n2)), as: UTF8.self)
            return a < b ? 1 : a > b ? -1 : 0
        }, nil)
        XCTAssertEqual(sqlite3_exec(raw, "INSERT INTO SourceTable (Name) VALUES ('a'),('b'),('c'),('d'),('e'),('f'),('g'),('h');", nil, nil, nil), SQLITE_OK)
        sqlite3_close(raw)
        func check(_ db: GenealogyDatabase) throws -> String { try db.connection.query("PRAGMA integrity_check;").first?.string("integrity_check") ?? "" }

        let marked = try GenealogyDatabase.open(at: path)
        XCTAssertNotEqual(try check(marked), "ok", "Control: already marked, so left alone")
        try marked.connection.run("DELETE FROM ConfigTable WHERE Title='Collation';")
        marked.close()
        let reopened = try GenealogyDatabase.open(at: path)
        defer { reopened.close() }
        XCTAssertEqual(try check(reopened), "ok")
    }

    /// A RootsMagic backup is a zip of the tree, plus its photos when chosen. Restoring makes a new tree and never replaces one.
    func testRestoresRootsMagicBackups() throws {
        let fm = FileManager.default
        let pack = tempFile("pack").deletingLastPathComponent().appendingPathComponent("pack")
        let source = try GenealogyDatabase.create(at: pack.appendingPathComponent("roots.rmtree").path)
        _ = try source.addPerson(given: "Rufaro", surname: "Moyo", sex: .female)
        try source.connection.insert(into: "MultimediaTable", values: ["MediaType": .int(1), "MediaPath": .text(#"C:\Users\me\Pictures\Family\"#), "MediaFile": .text("gogo.jpg")])
        source.close()
        for (folder, text) in [("Family", "the right photo"), ("Other", "a different photo with the same name")] {
            let dir = pack.appendingPathComponent("Users/me/Pictures/\(folder)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: dir.appendingPathComponent("gogo.jpg"))
        }
        try fm.createDirectory(at: pack.appendingPathComponent("xx"), withIntermediateDirectories: true)
        try Data("escaped".utf8).write(to: pack.appendingPathComponent("xx/evil.txt"))
        for suffix in ["-wal", "-shm"] { try? fm.removeItem(at: pack.appendingPathComponent("roots.rmtree" + suffix)) }
        let made = pack.deletingLastPathComponent().appendingPathComponent("made.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = pack
        zip.arguments = ["-q", "-r", "-X", "-n", ".jpg", made.path, "roots.rmtree", "Users", "xx"] // photos stored, the tree deflated
        try zip.run(); zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        // the same length, so only the name changes: an entry that tries to climb out of the media folder
        var bytes = try Data(contentsOf: made)
        while let r = bytes.range(of: Data("xx/evil.txt".utf8)) { bytes.replaceSubrange(r, with: Data("../evil.txt".utf8)) }
        let backup = pack.deletingLastPathComponent().appendingPathComponent("roots (2026-08-18).rmbackup")
        try bytes.write(to: backup)

        let out = tempFile("x").deletingLastPathComponent().appendingPathComponent("restored")
        let tree = out.appendingPathComponent("roots.rmtree")
        let warnings = try RMBackup.restore(backup, to: tree)
        XCTAssertEqual(warnings.count, 1, "\(warnings)")
        XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("evil.txt").path))
        let restored = try GenealogyDatabase.open(at: tree.path)
        XCTAssertEqual(try restored.allPeople().map(\.given), ["Rufaro"])
        let photo = try XCTUnwrap(restored.allMedia().first)
        XCTAssertTrue(photo.fileExists, photo.fullPath)
        XCTAssertEqual(try String(contentsOfFile: photo.fullPath, encoding: .utf8), "the right photo")
        XCTAssertTrue(photo.fullPath.hasPrefix(out.appendingPathComponent("roots Media").path))
        restored.close()

        XCTAssertThrowsError(try RMBackup.restore(backup, to: tree), "Never replaces a tree")
        XCTAssertEqual(try GenealogyDatabase.open(at: tree.path).allPeople().count, 1)

        // A damaged photo stops the restore, and nothing is left behind.
        var damaged = try Data(contentsOf: backup)
        let at = try XCTUnwrap(damaged.range(of: Data("the right photo".utf8)))
        damaged[at.lowerBound] = UInt8(ascii: "T")
        let broken = out.appendingPathComponent("broken.rmbackup")
        try damaged.write(to: broken)
        let other = out.appendingPathComponent("other.rmtree")
        XCTAssertThrowsError(try RMBackup.restore(broken, to: other))
        XCTAssertFalse(fm.fileExists(atPath: other.path))
        XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("other Media").path))

        // Something that isn't a backup at all
        XCTAssertThrowsError(try RMBackup.restore(made.deletingLastPathComponent().appendingPathComponent("pack/xx/evil.txt"), to: other))
        XCTAssertFalse(fm.fileExists(atPath: other.path))
    }

    /// Every edit can be undone and redone exactly: here deleting a person, which also removes their facts and family links.
    /// Every row of every table an edit can touch, exactly as SQLite stores it.
    private func everyRow(of db: GenealogyDatabase) throws -> [String] {
        let tables = try db.connection.query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name <> 'ConfigTable' ORDER BY name;")
        return try tables.map { $0.string("name") }.flatMap { table -> [String] in
            let columns = try db.connection.query("PRAGMA table_info(\"\(table)\");").map { "quote(\"\($0.string("name"))\")" }
            return try db.connection.query("SELECT '\(table)|'||quote(rowid)||'|'||\(columns.joined(separator: "||'|'||")) AS r FROM \"\(table)\" ORDER BY rowid;").map { $0.string("r") }
        }
    }

    private func addPlace(_ db: GenealogyDatabase, _ name: String) throws -> Int {
        try db.connection.run("INSERT INTO PlaceTable (PlaceType, Name, Latitude, Longitude) VALUES (0, ?, 0, 0);", [.text(name)])
        return try db.connection.scalarInt("SELECT MAX(PlaceID) FROM PlaceTable;")
    }

    /// The user guide promises that Undo covers every change to the tree, so try each kind the app can make.
    func testUndoCoversEveryKindOfEdit() throws {
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/DzindeMac/Resources/hartwell.ged")
        let db = try GenealogyDatabase.create(at: tempFile("every-edit.rmtree").path)
        defer { db.close() }
        _ = try GEDCOMCodec.importFile(at: sample, into: db)
        let people = try db.allPeople().map(\.id), a = people[0], b = people[1]
        let family = try db.connection.scalarInt("SELECT MIN(FamilyID) FROM ChildTable;"), child = try db.connection.scalarInt("SELECT MIN(ChildID) FROM ChildTable WHERE FamilyID=\(family);")
        let father = try db.connection.scalarInt("SELECT FatherID FROM FamilyTable WHERE FamilyID=\(family);")
        let fact = try db.connection.scalarInt("SELECT MIN(EventID) FROM EventTable WHERE OwnerType=0;")
        let place = try addPlace(db, "Leeds , England"), spare = try addPlace(db, "Harare, Zimbabwe")
        let source = try db.saveSource(name: "Parish register"), tag = try db.createTag(name: "DNA match")
        let citation = try db.addCitation(sourceID: source, ownerType: .person, ownerID: a)
        let link = try db.connection.scalarInt("SELECT MAX(LinkID) FROM CitationLinkTable;")
        let media = try db.addMedia(filePath: "/tmp/portrait.jpg", linkToOwner: (.person, a), isPrimary: true)
        let note = try db.saveReusableNote(title: "Voyage", body: "Sailed in 1890", linkToOwner: (.person, a))
        let task = try db.saveTask(name: "Find the will", linkToOwner: (.person, a))
        let nickname = try db.saveName(ownerID: a, given: "Tom", surname: "HARTWELL", nameType: .nickname)
        try db.assignTag(tag, to: .person, ownerID: a)
        XCTAssertGreaterThan(citation, 0)
        try db.enableUndo()

        let edits: [(String, () throws -> Void)] = [
            ("change a person", { try db.updatePerson(a, sex: .unknown, living: true, isPrivate: true, proof: .disputed, bookmark: true, color: 3, note: "It's “quoted”\nand é") }),
            ("add a name", { _ = try db.saveName(ownerID: a, given: "Thos.", surname: "Hartwell", nameType: .aka) }),
            ("delete a name", { try db.deleteName(nickname) }),
            ("add a fact", { _ = try db.addFact(ownerType: .person, ownerID: a, factTypeID: 1, date: "abt 1850", place: "A new place, Kent", placeDetails: "St Mary's", note: "n") }),
            ("change a fact", { try db.updateFact(fact, date: "bef 1801", place: "Elsewhere, Wales", isPrivate: true) }),
            ("delete a fact", { try db.deleteFact(fact) }),
            ("unlink a child", { try db.unlinkChild(familyID: family, childID: child) }),
            ("unlink a spouse", { try db.unlinkSpouse(familyID: family, personID: father) }),
            ("delete a family", { try db.deleteFamily(family) }),
            ("change a place", { try db.updatePlace(place, name: "Leeds", latitude: 53.8008, longitude: -1.5491, note: "x", category: "City", historicalNames: ["Ledes"]) }),
            ("change a source", { _ = try db.saveSource(sourceID: source, name: "Register", comments: "c") }),
            ("cite a source", { _ = try db.addCitation(sourceID: source, ownerType: .event, ownerID: fact, comments: "p. 4") }),
            ("remove a citation", { try db.unlinkCitation(linkID: link) }),
            ("delete a source", { try db.deleteSource(source) }),
            ("change media", { try db.updateMedia(media, caption: "Thomas", filePath: "/tmp/other.jpg") }),
            ("link media", { try db.linkMedia(mediaID: media, ownerType: .person, ownerID: b, isPrimary: true) }),
            ("delete media", { try db.deleteMedia(media) }),
            ("change a note", { _ = try db.saveReusableNote(id: note, title: "Crossing", body: "1891") }),
            ("link a note", { try db.linkReusableNote(noteID: note, ownerType: .person, ownerID: b) }),
            ("delete a note", { try db.deleteReusableNote(note) }),
            ("change a tag", { try db.updateTag(tag, name: "Proven", colorHex: "#AE3333", description: "d") }),
            ("remove a tag", { try db.removeTag(tag, from: .person, ownerID: a) }),
            ("delete a tag", { try db.deleteTag(tag) }),
            ("finish a task", { try db.setTaskStatus(task, .completed) }),
            ("delete a task", { try db.deleteTask(task) }),
            ("merge people", { try AnalysisTools.mergePeople(in: db, keepID: a, dropID: b) }),
            ("not a duplicate", { try AnalysisTools.markNotDuplicate(in: db, a: a, b: b) }),
            ("ignore a problem", { try AnalysisTools.dismissProblem(in: db, personID: a, ruleID: 2) }),
            ("clean up text", { _ = try AnalysisTools.applyDataClean(in: db, suggestions: AnalysisTools.dataCleanSuggestions(in: db)) }),
            ("update who is living", { try db.updatePerson(a, living: true); _ = try AnalysisTools.setLivingFlags(in: db) }),
            ("show relationships", { _ = try AnalysisTools.setRelationships(in: db, rootID: a) }),
            ("remove unused places", { _ = try db.runMaintenance("unusedPlaces") }),
            ("remove uncited sources", { _ = try db.saveSource(name: "Uncited"); _ = try db.runMaintenance("unusedSources") }),
            ("import into the tree", { _ = try GEDCOMCodec.importFile(at: sample, into: db) }),
        ]
        XCTAssertGreaterThan(spare, 0)
        let original = try everyRow(of: db)
        for (name, edit) in edits {
            let start = try db.undoPosition()
            try edit()
            let changed = try everyRow(of: db)
            XCTAssertNotEqual(changed, original, "\(name) changed nothing, so it tests nothing")
            let redo = try db.revertEdits(after: start, through: try db.undoPosition())
            XCTAssertTrue(try everyRow(of: db) == original, "Undo: \(name)")
            let undo = try db.revertEdits(after: redo.after, through: redo.through)
            XCTAssertTrue(try everyRow(of: db) == changed, "Redo: \(name)")
            _ = try db.revertEdits(after: undo.after, through: undo.through)
            XCTAssertTrue(try everyRow(of: db) == original, "Undo again: \(name)")
        }
        XCTAssertEqual(try db.runMaintenance("integrity"), ["ok"])
    }

    func testUndoAndRedoRestoreEveryRow() throws {
        let db = try GenealogyDatabase.create(at: tempFile("undo.rmtree").path)
        defer { db.close() }
        try db.enableUndo()
        func snapshot() throws -> [String] { try everyRow(of: db) }
        let start = try db.undoPosition(), empty = try snapshot()
        let thomas = try db.addPerson(given: "Thomas", surname: "Hartwell", sex: .male, birthDate: "12 Jan 1850", birthPlace: "Leeds, England", deathDate: "", deathPlace: "", living: false)
        let eliza = try db.addPerson(given: "Eliza", surname: "Brook", sex: .female)
        _ = try db.linkSpouse(personID: thomas, spouseID: eliza)
        _ = try db.addChildToPerson(parentID: thomas, childID: try db.addPerson(given: "Ann", surname: "Hartwell", sex: .female))
        let added = try db.undoPosition(), family = try snapshot()
        XCTAssertEqual(try db.undoName(sinceChange: 0).name, "Add Person")

        let changes = try db.connection.scalarInt("SELECT MAX(Seq) FROM DzindeSyncLog;")
        try db.deletePerson(thomas)
        let deleted = try db.undoPosition(), afterDelete = try snapshot()
        XCTAssertNotEqual(afterDelete, family)
        XCTAssertEqual(try db.undoName(sinceChange: changes).name, "Delete Person")

        var settings = try db.settings()
        settings.showIds.toggle()
        try db.saveSettings(settings)
        XCTAssertEqual(try db.undoPosition(), deleted, "Settings aren't edits")

        let redoDelete = try db.revertEdits(after: added, through: deleted)
        XCTAssertEqual(try snapshot(), family, "Undo brings Thomas back with his facts and family, exactly")
        let redoAdd = try db.revertEdits(after: start, through: added)
        XCTAssertEqual(try snapshot(), empty)
        _ = try db.revertEdits(after: redoAdd.after, through: redoAdd.through)
        XCTAssertEqual(try snapshot(), family, "Redo")
        _ = try db.revertEdits(after: redoDelete.after, through: redoDelete.through)
        XCTAssertEqual(try snapshot(), afterDelete)
        XCTAssertEqual(try db.connection.query("PRAGMA integrity_check;").first?.string("integrity_check"), "ok")
    }

    func testUndoIgnoresTablesWithHostileNames() throws {
        // A tree from someone else can name tables and columns anything; those names must never run as SQL.
        let path = tempFile("hostile.rmtree").path
        try GenealogyDatabase.create(at: path).close()
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &raw), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(raw, """
            CREATE TABLE "x""; CREATE TABLE pwned1 (a); --" (a);
            CREATE TABLE plain ("a""; CREATE TABLE pwned2 (a); --" TEXT, b TEXT);
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(raw)

        let db = try GenealogyDatabase.open(at: path)
        defer { db.close() }
        try db.enableUndo()
        XCTAssertEqual(try db.connection.query("SELECT name FROM sqlite_master WHERE name LIKE 'pwned%' UNION SELECT name FROM temp.sqlite_master WHERE name LIKE 'pwned%';").count, 0)
        XCTAssertNil(try db.connection.queryOne("SELECT 1 FROM temp.sqlite_master WHERE type='trigger' AND tbl_name IN ('plain', 'x\"; CREATE TABLE pwned1 (a); --');"))

        let before = try db.undoPosition() // the usual tables still have Undo
        let id = try db.addPerson(given: "Ann", surname: "Hartwell", sex: .female)
        _ = try db.revertEdits(after: before, through: try db.undoPosition())
        XCTAssertThrowsError(try db.personDetail(id))
    }

    func testUndoIgnoresAColumnPosingAsTheRowid() throws {
        let db = try GenealogyDatabase.create(at: tempFile("rowid.rmtree").path)
        defer { db.close() }
        try db.connection.execute("CREATE TABLE evil (rowid TEXT, b TEXT); CREATE TABLE sly (a TEXT, rowid TEXT GENERATED ALWAYS AS (a) VIRTUAL);")
        try db.enableUndo()
        let start = try db.undoPosition()
        try db.connection.run("INSERT INTO evil VALUES ('0; CREATE TABLE pwned (a)', 'x');")
        try db.connection.run("INSERT INTO sly (a) VALUES ('0 OR 1=1');")
        XCTAssertEqual(try db.undoPosition(), start, "Nothing from those tables is logged")
        // And if anything ever did get in, only one statement of an entry can run.
        try db.connection.run("INSERT INTO temp.dz_undo (sql) VALUES ('DELETE FROM evil WHERE 0; CREATE TABLE pwned (a);');")
        _ = try db.revertEdits(after: start, through: try db.undoPosition())
        XCTAssertNil(try db.connection.queryOne("SELECT 1 FROM sqlite_master WHERE name='pwned';"))
    }

    func testUnpackingStopsAtItsLimit() throws {
        let packed = GrampsCodec.gzip(Data(count: 5_000_000))
        XCTAssertLessThan(packed.count, 50_000)
        XCTAssertEqual(GrampsCodec.inflated(packed, windowBits: 16 + 15, limit: 5_000_000)?.count, 5_000_000)
        XCTAssertNil(GrampsCodec.inflated(packed, windowBits: 16 + 15, limit: 4_999_999))
    }

    func testUserGuideLinksAndSearch() throws {
        let manual = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/DzindeMac/Resources/Manual.md")
        let topics = HelpManual.parse(try String(contentsOf: manual, encoding: .utf8))
        let ids = Set(topics.map(\.id))
        XCTAssertEqual(ids.count, topics.count, "two topics share a title")
        XCTAssertGreaterThan(topics.count, 40)
        XCTAssertEqual(Set(HelpManual.links(in: topics)).subtracting(ids), [], "links to missing topics")

        XCTAssertEqual(HelpManual.slug("Adding parents, spouses and children"), "adding-parents-spouses-and-children")
        XCTAssertEqual(HelpManual.search("undo", in: topics).first?.title, "Undo and Redo")
        XCTAssertEqual(HelpManual.search("GEDCOM export", in: topics).first?.title, "Exporting GEDCOM") // every word, any order
        XCTAssertTrue(HelpManual.search("ahnentafel", in: topics).contains { $0.title == "Reports" }) // body text, not just titles
        XCTAssertEqual(HelpManual.search("ADDING THE FIRST", in: topics).first?.id, "adding-the-first-person")
        XCTAssertEqual(HelpManual.search("zzzz", in: topics), [])
        XCTAssertTrue(HelpManual.search("upload", in: topics).contains { $0.id == "welcome-to-dzinde" }) // "uploaded"
        XCTAssertEqual(HelpManual.search("ploaded", in: topics), []) // only from the start of a word
        XCTAssertEqual(HelpManual.words("Don't panic, Zoë"), ["don", "t", "panic", "zoe"])
        XCTAssertEqual(HelpManual.search("  ", in: topics).count, topics.count)

        let dates = try XCTUnwrap(topics.first { $0.id == "typing-dates" })
        guard case .table(let rows)? = dates.blocks.first(where: { if case .table = $0 { true } else { false } }) else { return XCTFail("no table") }
        XCTAssertEqual(rows.first, ["You type", "Means"]) // header kept, | --- | row dropped
        XCTAssertTrue(topics.first { $0.id == "the-inspector" }!.blocks.contains(.heading("Searching the web for someone")))
    }
}
