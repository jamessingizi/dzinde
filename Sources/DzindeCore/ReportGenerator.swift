import Foundation

public enum ReportGenerator {

    public static let catalog: [ReportDefinition] = [
        ReportDefinition(id: "individualSummary", category: "Dossiers", title: "Individual Summary", description: "One person's facts, family, notes and sources.", symbol: "person.text.rectangle", requiresPerson: true),
        ReportDefinition(id: "familyGroupSheet", category: "Dossiers", title: "Family Group Sheet", description: "A couple, their marriage and all their children.", symbol: "person.3.sequence", requiresPerson: true),
        ReportDefinition(id: "narrativeRegister", category: "Narratives", title: "Descendants, in Prose", description: "A numbered family history in the Register style, ready to print.", symbol: "book.pages", requiresPerson: true),
        ReportDefinition(id: "ahnentafel", category: "Narratives", title: "Ancestors, Numbered", description: "Every known ancestor with their ahnentafel number.", symbol: "list.number", requiresPerson: true),
        ReportDefinition(id: "pedigreeSVG", category: "Charts", title: "Pedigree Chart", description: "Up to five generations on one page.", symbol: "chart.bar.doc.horizontal", requiresPerson: true),
        ReportDefinition(id: "fanChartSVG", category: "Charts", title: "Fan Chart", description: "Ancestors in a half circle, ready to frame.", symbol: "circle.grid.cross", requiresPerson: true),
        ReportDefinition(id: "placeGazetteer", category: "Lists", title: "Places", description: "Every place with its coordinates and number of events.", symbol: "map", requiresPerson: false),
        ReportDefinition(id: "sourceBibliography", category: "Lists", title: "Bibliography", description: "All the sources in this tree.", symbol: "books.vertical", requiresPerson: false),
        ReportDefinition(id: "statisticsSummary", category: "Analysis", title: "Statistics", description: "People, years covered, sources and common surnames.", symbol: "chart.xyaxis.line", requiresPerson: false),
        ReportDefinition(id: "problemAudit", category: "Analysis", title: "Possible Problems", description: "Dates and ages worth checking.", symbol: "checkmark.shield", requiresPerson: false),
    ]

    public static func render(reportID: String, db: GenealogyDatabase, personID: Int?, generations: Int = 5, privatizeLiving: Bool = false, excludePrivate: Bool = false) throws -> String {
        guard excludePrivate else { return try render(reportID, db, personID, generations, privatizeLiving) }
        let shown = try db.withoutPrivateRecords(hidingLiving: privatizeLiving)
        defer { shown.close() }
        return try render(reportID, shown, personID, generations, privatizeLiving)
    }

    private static func render(_ reportID: String, _ db: GenealogyDatabase, _ personID: Int?, _ generations: Int, _ privatizeLiving: Bool) throws -> String {
        let s = try db.settings()
        let pid = try personID ?? (s.rootPersonId > 0 ? s.rootPersonId : db.allPeople(limit: 1).first?.id ?? 0)
        if let report = catalog.first(where: { $0.id == reportID }), report.requiresPerson,
           try db.connection.queryOne("SELECT 1 FROM PersonTable WHERE PersonID=?;", [.int(Int64(pid))]) == nil,
           try db.connection.queryOne("SELECT 1 FROM main.PersonTable WHERE PersonID=?;", [.int(Int64(pid))]) != nil {
            return wrapHTML(title: report.title, preparer: s.preparer.name, fileName: db.fileName, body: "<p><em>This person is marked private, so they're left out.</em></p>")
        }
        let body: String
        let title: String

        switch reportID {
        case "individualSummary":
            let d = try db.personDetail(pid, hidingLiving: privatizeLiving)
            title = "Individual Summary: \(d.summary.publicName(privatize: privatizeLiving))"
            body = renderIndividualSummary(d, db: db, privatizeLiving: privatizeLiving)
        case "familyGroupSheet":
            let d = try db.personDetail(pid, hidingLiving: privatizeLiving)
            title = "Family Group Sheet: \(d.summary.publicName(privatize: privatizeLiving))"
            body = renderFamilyGroupSheet(d, privatizeLiving: privatizeLiving)
        case "narrativeRegister":
            let d = try db.personDetail(pid, hidingLiving: privatizeLiving)
            title = "Descendants of \(d.summary.publicName(privatize: privatizeLiving))"
            body = try renderDescendantNarrative(rootID: pid, db: db, maxGens: generations, privatizeLiving: privatizeLiving)
        case "ahnentafel":
            let d = try db.personDetail(pid, hidingLiving: privatizeLiving)
            title = "Ancestors of \(d.summary.publicName(privatize: privatizeLiving))"
            body = try renderAhnentafel(rootID: pid, db: db, generations: generations, privatizeLiving: privatizeLiving)
        case "pedigreeSVG":
            let ped = try db.pedigree(rootID: pid, generations: min(generations, 5))
            title = "Pedigree Chart: \(ped.people[1]?.publicName(privatize: privatizeLiving) ?? "Unknown")"
            body = renderPedigreeSVG(ped, privatizeLiving: privatizeLiving)
        case "fanChartSVG":
            let ped = try db.pedigree(rootID: pid, generations: min(generations, 5))
            title = "Fan Chart: \(ped.people[1]?.publicName(privatize: privatizeLiving) ?? "Unknown")"
            body = renderFanSVG(ped, privatizeLiving: privatizeLiving)
        case "placeGazetteer":
            title = "Places: \(db.fileName)"
            body = try renderPlaceGazetteer(db)
        case "sourceBibliography":
            title = "Bibliography: \(db.fileName)"
            body = try renderSourceBibliography(db)
        case "statisticsSummary":
            title = "Statistics: \(db.fileName)"
            body = try renderStatistics(db)
        case "problemAudit":
            title = "Possible Problems: \(db.fileName)"
            body = try renderProblemAudit(db, privatizeLiving: privatizeLiving)
        default:
            title = "Dzinde Report"
            body = "<p>Unknown report ID: \(TemplateEngine.escapeHTML(reportID))</p>"
        }

        return wrapHTML(title: title, preparer: s.preparer.name, fileName: db.fileName, body: body)
    }

    private static func wrapHTML(title: String, preparer: String, fileName: String, body: String) -> String {
        let df = DateFormatter()
        df.dateStyle = .long
        let dateStr = df.string(from: Date())
        let esc = TemplateEngine.escapeHTML
        let meta = [preparer.isEmpty ? nil : "Prepared by \(preparer)", fileName, dateStr].compactMap { $0 }.joined(separator: " · ")

        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <title>\(esc(title))</title>
        <style>
          @page { margin: 0.7in; }
          * { box-sizing: border-box; }
          body {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
            color: #1D231F; background: #FAF8F4; margin: 0; padding: 36px 44px; line-height: 1.55; font-size: 13.5px;
          }
          .sheet { max-width: 920px; margin: 0 auto; background: #FFFFFF; border: 1px solid #E2DDD4; border-radius: 10px; padding: 36px 42px; }
          header.doc-head { border-bottom: 2px solid #266D4E; padding-bottom: 14px; margin-bottom: 24px; }
          h1 { font-family: "New York", Georgia, serif; font-size: 26px; font-weight: 600; margin: 0 0 6px; color: #16221B; letter-spacing: -0.01em; }
          h2 { font-family: "New York", Georgia, serif; font-size: 18px; font-weight: 600; margin: 26px 0 10px; color: #266D4E; border-bottom: 1px solid #E6E1D8; padding-bottom: 4px; }
          h3 { font-size: 14px; font-weight: 600; margin: 16px 0 6px; color: #1D231F; }
          .meta { font-size: 12px; color: #636B65; }
          .lead { font-family: "New York", Georgia, serif; font-size: 15px; color: #2D3831; background: #F7F5F0; border-radius: 8px; padding: 14px 18px; margin: 14px 0 20px; }
          table { width: 100%; border-collapse: collapse; margin: 10px 0 18px; font-variant-numeric: tabular-nums; }
          th, td { padding: 7px 10px; border-bottom: 1px solid #ECE8DF; text-align: left; vertical-align: top; }
          th { font-size: 11px; text-transform: uppercase; letter-spacing: 0.04em; color: #5C655F; background: #F7F5F0; }
          .pill { display: inline-block; padding: 2px 8px; border-radius: 99px; font-size: 11px; background: #E6F1EC; color: #266D4E; font-weight: 500; }
          .pill.warn { background: #FAF0DD; color: #9A6314; }
          .pill.err { background: #FCE8E8; color: #A62F2F; }
          .grid2 { display: grid; grid-template-columns: 1fr 1fr; gap: 18px; }
          .box { border: 1px solid #E5E0D7; border-radius: 8px; padding: 14px 16px; background: #FCFBF9; }
          .gen-head { font-family: "New York", Georgia, serif; font-size: 16px; color: #266D4E; margin-top: 22px; }
          .cite { color: #266D4E; font-weight: 600; font-size: 10px; }
          ol.endnotes { font-size: 12px; color: #4A524C; padding-left: 20px; }
          @media print {
            body { background: #FFF; padding: 0; }
            .sheet { border: none; padding: 0; max-width: none; }
          }
        </style>
        </head>
        <body>
        <div class="sheet">
          <header class="doc-head">
            <h1>\(esc(title))</h1>
            <div class="meta">\(esc(meta))</div>
          </header>
          \(body)
        </div>
        </body>
        </html>
        """
    }

    private static func renderIndividualSummary(_ d: PersonDetail, db: GenealogyDatabase, privatizeLiving: Bool) -> String {
        let esc = TemplateEngine.escapeHTML
        if privatizeLiving && d.summary.living {
            return "<p><em>Living person. Details are hidden.</em></p>"
        }
        var html = ""
        if !d.narrativeSummary.isEmpty {
            html += "<div class=\"lead\">\(esc(d.narrativeSummary))</div>"
        }
        if !d.facts.isEmpty { html += "<h2>Life Events</h2><table><thead><tr><th>Event</th><th>Date</th><th>Place</th><th>Details</th></tr></thead><tbody>" }
        for f in d.facts {
            html += "<tr><td><strong>\(esc(f.typeName))</strong></td><td>\(esc(f.dateText))</td><td>\(esc(f.place))</td><td>\(esc(f.description))</td></tr>"
        }
        if !d.facts.isEmpty { html += "</tbody></table>" }

        html += "<div class=\"grid2\">"
        html += "<div class=\"box\"><h3>Parents</h3>"
        if d.parents.isEmpty { html += "<p class=\"meta\">None recorded</p>" }
        for pf in d.parents {
            html += "<p>Father: <strong>\(esc(pf.father?.publicName(privatize: privatizeLiving) ?? "Unknown"))</strong><br>Mother: <strong>\(esc(pf.mother?.publicName(privatize: privatizeLiving) ?? "Unknown"))</strong></p>"
        }
        html += "</div><div class=\"box\"><h3>Spouses & Children</h3>"
        if d.spouses.isEmpty { html += "<p class=\"meta\">None recorded</p>" }
        for sf in d.spouses {
            html += "<p><strong>\(esc(sf.spouse?.publicName(privatize: privatizeLiving) ?? "Unknown"))</strong>"
            if let mar = sf.marriage, !mar.date.isEmpty, !(privatizeLiving && sf.spouse?.living == true) { html += " — m. \(esc(mar.date))" }
            html += "</p>"
            if !sf.children.isEmpty {
                html += "<ul>" + sf.children.map { "<li>\(esc($0.person.publicName(privatize: privatizeLiving))) <span class=\"meta\">\(esc($0.person.publicLifespan(privatize: privatizeLiving)))</span></li>" }.joined() + "</ul>"
            }
        }
        html += "</div></div>"

        let note = (try? db.withoutPrivateNotes(d.note, personID: d.summary.id)) ?? ""
        if !note.isEmpty {
            html += "<h2>Biographical Notes</h2><p>\(esc(note).replacingOccurrences(of: "\n", with: "<br>"))</p>"
        }
        let allCites = d.citations + (d.facts.flatMap { (try? db.citationsFor(ownerType: .event, ownerID: $0.id)) ?? [] })
        if !allCites.isEmpty {
            html += "<h2>Source Citations</h2><ol class=\"endnotes\">"
            for c in allCites {
                html += "<li>\(esc(c.footnotePlain.isEmpty ? c.sourceName : c.footnotePlain))</li>"
            }
            html += "</ol>"
        }
        return html
    }

    private static func renderFamilyGroupSheet(_ d: PersonDetail, privatizeLiving: Bool) -> String {
        let esc = TemplateEngine.escapeHTML
        guard let fam = d.spouses.first else {
            return "<p>No family unit recorded for \(esc(d.summary.publicName(privatize: privatizeLiving))). Showing parents instead.</p>"
        }
        func partnerBox(_ title: String, _ p: PersonSummary?) -> String {
            guard let p else { return "<div class=\"box\"><h3>\(title)</h3><p class=\"meta\">Unknown</p></div>" }
            if privatizeLiving && p.living {
                return "<div class=\"box\"><h3>\(title)</h3><p>Living \(esc(p.surname))</p></div>"
            }
            return """
            <div class="box">
              <h3>\(title)</h3>
              <p style="font-family:'New York',Georgia,serif;font-size:17px;margin:4px 0 8px;"><strong>\(esc(p.publicName(privatize: privatizeLiving)))</strong></p>
              <div class="meta">Born: \(esc(p.birth?.date ?? "—")) \(esc(p.birth?.place ?? ""))</div>
              <div class="meta">Died: \(esc(p.death?.date ?? "—")) \(esc(p.death?.place ?? ""))</div>
            </div>
            """
        }
        var html = "<div class=\"grid2\">\(partnerBox("Father / Partner 1", fam.father))\(partnerBox("Mother / Partner 2", fam.mother))</div>"
        if let m = fam.marriage, !(privatizeLiving && [fam.father, fam.mother].contains { $0?.living == true }) {
            html += "<p style=\"margin-top:14px;\"><strong>Marriage:</strong> \(esc([m.date, m.place].filter { !$0.isEmpty }.joined(separator: ", ")))</p>"
        }
        html += "<h2>Children (\(fam.children.count))</h2><table><thead><tr><th>#</th><th>Name</th><th>Sex</th><th>Born</th><th>Died</th></tr></thead><tbody>"
        for (idx, c) in fam.children.enumerated() {
            let hide = privatizeLiving && c.person.living
            html += "<tr><td>\(idx + 1)</td><td><strong>\(esc(c.person.publicName(privatize: privatizeLiving)))</strong></td><td>\(esc(c.person.sex.label))</td><td>\(esc(hide ? "" : (c.person.birth?.date ?? "")))</td><td>\(esc(hide ? "" : (c.person.death?.date ?? "")))</td></tr>"
        }
        html += "</tbody></table>"
        return html
    }

    private static func renderDescendantNarrative(rootID: Int, db: GenealogyDatabase, maxGens: Int, privatizeLiving: Bool) throws -> String {
        let esc = TemplateEngine.escapeHTML
        guard let tree = try db.descendants(rootID: rootID, generations: maxGens) else { return "<p>Person not found.</p>" }
        var html = ""
        var endnotes: [String] = []
        var noteIndex: [Int: Int] = [:]

        func citeBadge(_ pid: Int) -> String {
            guard let detail = try? db.personDetail(pid, hidingLiving: privatizeLiving) else { return "" }
            let cites = detail.citations + detail.facts.flatMap { (try? db.citationsFor(ownerType: .event, ownerID: $0.id)) ?? [] }
            var nums: [Int] = []
            for c in cites {
                if let idx = noteIndex[c.id] {
                    nums.append(idx)
                } else {
                    endnotes.append(c.footnotePlain.isEmpty ? c.sourceName : c.footnotePlain)
                    let idx = endnotes.count
                    noteIndex[c.id] = idx
                    nums.append(idx)
                }
            }
            let uniq = Array(Set(nums)).sorted()
            return uniq.isEmpty ? "" : "<sup class=\"cite\">[\(uniq.map(String.init).joined(separator: ","))]</sup>"
        }

        func walk(_ node: DescendantNode, gen: Int, number: String) {
            let p = node.person
            let hide = privatizeLiving && p.living
            let displayName = p.publicName(privatize: privatizeLiving)
            html += "<div style=\"margin-left:\((gen - 1) * 20)px;margin-bottom:12px;\">"
            html += "<p><strong>\(esc(number)). \(esc(displayName))</strong> \(hide ? "" : citeBadge(p.id)) <span class=\"meta\">\(esc(hide ? "" : p.lifespanText))</span>"
            if !hide, let detail = try? db.personDetail(p.id, hidingLiving: privatizeLiving), !detail.narrativeSummary.isEmpty {
                html += " — \(esc(detail.narrativeSummary))"
            }
            html += "</p>"
            for fam in node.families {
                if let sp = fam.spouse {
                    let spName = sp.publicName(privatize: privatizeLiving)
                    html += "<p class=\"meta\">Married <strong>\(esc(spName))</strong>\(fam.marriageDate.isEmpty || hide || (privatizeLiving && sp.living) ? "" : " on \(esc(fam.marriageDate))")</p>"
                }
                for (idx, child) in fam.children.enumerated() {
                    walk(child, gen: gen + 1, number: "\(number).\(idx + 1)")
                }
            }
            html += "</div>"
        }
        walk(tree, gen: 1, number: "1")

        if !endnotes.isEmpty {
            html += "<h2>Endnotes</h2><ol class=\"endnotes\">"
            for n in endnotes { html += "<li>\(esc(n))</li>" }
            html += "</ol>"
        }
        return html
    }

    private static func renderAhnentafel(rootID: Int, db: GenealogyDatabase, generations: Int, privatizeLiving: Bool) throws -> String {
        let esc = TemplateEngine.escapeHTML
        let ped = try db.pedigree(rootID: rootID, generations: generations)
        var html = ""
        for g in 0..<generations {
            let start = 1 << g
            let end = (1 << (g + 1)) - 1
            let members = (start...end).compactMap { n -> (Int, PersonSummary)? in
                guard let p = ped.people[n] else { return nil }
                return (n, p)
            }
            if members.isEmpty { continue }
            html += "<div class=\"gen-head\">Generation \(g + 1)</div>"
            for (ahn, p) in members {
                let hide = privatizeLiving && p.living
                html += "<p><strong>\(ahn). \(esc(p.publicName(privatize: privatizeLiving)))</strong> <span class=\"meta\">\(esc(hide ? "" : p.lifespanText))</span>"
                if !hide, let b = p.birth {
                    html += " · Born \(esc([b.date, b.place].filter { !$0.isEmpty }.joined(separator: ", ")))"
                }
                if !hide, let d = p.death {
                    html += " · Died \(esc([d.date, d.place].filter { !$0.isEmpty }.joined(separator: ", ")))"
                }
                html += "</p>"
            }
        }
        return html
    }

    private static func renderPedigreeSVG(_ ped: PedigreeData, privatizeLiving: Bool) -> String {
        let gens = min(ped.generations, 5)
        let colW: Double = 165
        let gapX: Double = 24
        let leaves = 1 << (gens - 1)
        let h: Double = max(460, Double(leaves) * 44)
        let w: Double = Double(gens) * (colW + gapX) + 20
        let boxH: Double = min(46, max(28, h / Double(leaves) - 8))
        let esc = TemplateEngine.escapeHTML

        var svg = "<svg viewBox=\"0 0 \(Int(w)) \(Int(h))\" width=\"100%\" style=\"max-height:760px;\">"
        for g in 0..<gens {
            let count = 1 << g
            let span = h / Double(count)
            for i in 0..<count {
                let ahn = count + i
                let x = 10 + Double(g) * (colW + gapX)
                let y = span * Double(i) + span / 2 - boxH / 2
                guard let p = ped.people[ahn] else { continue }
                if g < gens - 1 {
                    for childAhn in [2 * ahn, 2 * ahn + 1] where ped.people[childAhn] != nil {
                        let cj = childAhn - 2 * count
                        let cSpan = h / Double(2 * count)
                        let cy = cSpan * Double(cj) + cSpan / 2
                        let mx = x + colW + gapX / 2
                        svg += "<path d=\"M \(x + colW) \(y + boxH / 2) C \(mx) \(y + boxH / 2), \(mx) \(cy), \(x + colW + gapX) \(cy)\" fill=\"none\" stroke=\"#B5BEB8\" stroke-width=\"1.4\"/>"
                    }
                }
                let stroke = ahn == 1 ? "#266D4E" : (ahn % 2 == 0 ? "#3D6B8C" : "#A65D43")
                svg += "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(colW)\" height=\"\(boxH)\" rx=\"6\" fill=\"#FAF8F4\" stroke=\"\(stroke)\" stroke-width=\"\(ahn == 1 ? 2 : 1.2)\"/>"
                svg += "<text x=\"\(x + 8)\" y=\"\(y + 16)\" font-size=\"11\" font-weight=\"600\" fill=\"#1D231F\">\(esc(String(p.publicName(privatize: privatizeLiving).prefix(24))))</text>"
                if boxH >= 32 {
                    svg += "<text x=\"\(x + 8)\" y=\"\(y + 30)\" font-size=\"9.5\" fill=\"#5C655F\">\(esc(p.publicLifespan(privatize: privatizeLiving)))</text>"
                }
            }
        }
        svg += "</svg>"
        return svg
    }

    private static func renderFanSVG(_ ped: PedigreeData, privatizeLiving: Bool) -> String {
        let gens = min(ped.generations, 5)
        let cx = 420.0, cy = 400.0
        let ringW = 68.0
        let esc = TemplateEngine.escapeHTML
        var svg = "<svg viewBox=\"0 0 840 450\" width=\"100%\">"
        if let root = ped.people[1] {
            svg += "<circle cx=\"\(cx)\" cy=\"\(cy)\" r=\"58\" fill=\"#266D4E\"/>"
            svg += "<text x=\"\(cx)\" y=\"\(cy - 4)\" text-anchor=\"middle\" font-size=\"12\" font-weight=\"600\" fill=\"#FFFFFF\">\(esc(String(root.publicName(privatize: privatizeLiving).prefix(16))))</text>"
            svg += "<text x=\"\(cx)\" y=\"\(cy + 14)\" text-anchor=\"middle\" font-size=\"10\" fill=\"#D7ECE2\">\(esc(root.publicLifespan(privatize: privatizeLiving)))</text>"
        }
        for g in 1..<gens {
            let count = 1 << g
            let rIn = 62.0 + Double(g - 1) * ringW
            let rOut = rIn + ringW - 3
            let step = Double.pi / Double(count)
            for i in 0..<count {
                let ahn = count + i
                let a0 = Double.pi + Double(i) * step
                let a1 = a0 + step
                let x1 = cx + rIn * cos(a0), y1 = cy + rIn * sin(a0)
                let x2 = cx + rOut * cos(a0), y2 = cy + rOut * sin(a0)
                let x3 = cx + rOut * cos(a1), y3 = cy + rOut * sin(a1)
                let x4 = cx + rIn * cos(a1), y4 = cy + rIn * sin(a1)
                let hasP = ped.people[ahn] != nil
                let fill = !hasP ? "#F5F2EC" : (i < count / 2 ? "#EBF2F7" : "#F8EFEA")
                let stroke = !hasP ? "#E0DBD2" : (i < count / 2 ? "#3D6B8C" : "#A65D43")
                let d = "M \(x1) \(y1) L \(x2) \(y2) A \(rOut) \(rOut) 0 0 1 \(x3) \(y3) L \(x4) \(y4) A \(rIn) \(rIn) 0 0 0 \(x1) \(y1) Z"
                svg += "<path d=\"\(d)\" fill=\"\(fill)\" stroke=\"\(stroke)\" stroke-width=\"1\"/>"
                if let p = ped.people[ahn] {
                    let mid = (a0 + a1) / 2
                    let rMid = (rIn + rOut) / 2
                    let tx = cx + rMid * cos(mid)
                    let ty = cy + rMid * sin(mid)
                    let deg = mid * 180 / Double.pi + 90
                    svg += "<text x=\"\(tx)\" y=\"\(ty)\" text-anchor=\"middle\" font-size=\"\(g <= 2 ? 10 : 8.5)\" fill=\"#1D231F\" transform=\"rotate(\(deg) \(tx) \(ty))\">\(esc(String(p.publicName(privatize: privatizeLiving).prefix(16))))</text>"
                }
            }
        }
        svg += "</svg>"
        return svg
    }

    private static func renderPlaceGazetteer(_ db: GenealogyDatabase) throws -> String {
        let esc = TemplateEngine.escapeHTML
        // Places have no private mark, so one that only private events use is left out with them.
        let used = Set(try db.connection.query("SELECT PlaceID AS ID FROM main.EventTable UNION SELECT SiteID FROM main.EventTable;").map { $0.int("ID") })
        let places = try db.allPlaces().filter { $0.usageCount > 0 || !used.contains($0.id) }
        var html = "<table><thead><tr><th>Place</th><th>Category</th><th>Coordinates</th><th>Events</th></tr></thead><tbody>"
        for p in places {
            let coords = p.hasCoordinates ? String(format: "%.4f, %.4f", p.latitude, p.longitude) : "—"
            html += "<tr><td><strong>\(esc(p.name))</strong></td><td>\(esc(p.category.isEmpty ? "—" : p.category))</td><td>\(coords)</td><td>\(p.usageCount)</td></tr>"
        }
        html += "</tbody></table>"
        return html
    }

    private static func renderSourceBibliography(_ db: GenealogyDatabase) throws -> String {
        let esc = TemplateEngine.escapeHTML
        let sources = try db.allSources()
        guard !sources.isEmpty else { return "<p>No sources recorded yet.</p>" }
        var html = "<ol>"
        for s in sources {
            let bib = s.fields["Bibliography"] ?? s.fields["Footnote"] ?? s.name
            html += "<li style=\"margin-bottom:8px;\"><strong>\(esc(s.name))</strong> — \(esc(bib)) <span class=\"meta\">(\(s.citationCount) citations)</span></li>"
        }
        html += "</ol>"
        return html
    }

    private static func renderStatistics(_ db: GenealogyDatabase) throws -> String {
        let esc = TemplateEngine.escapeHTML
        let st = try db.statistics()
        var html = """
        <div class="grid2">
          <div class="box">
            <h3>Archive Counts</h3>
            <p>People: <strong>\(st.people)</strong> (\(st.livingCount) living)<br>
               Families: <strong>\(st.families)</strong><br>
               Events: <strong>\(st.events)</strong><br>
               Places: <strong>\(st.places)</strong><br>
               Sources / Citations: <strong>\(st.sources) / \(st.citations)</strong></p>
          </div>
          <div class="box">
            <h3>Coverage & Quality</h3>
            <p>Time span: <strong>\(st.earliestYear > 0 ? "\(st.earliestYear)–\(st.latestYear)" : "—")</strong><br>
               Unique surnames: <strong>\(st.surnames)</strong><br>
               Facts with citations: <strong>\(Int(st.sourcedFactRatio * 100))%</strong><br>
               Geocoded places: <strong>\(Int(st.geocodedPlaceRatio * 100))%</strong></p>
          </div>
        </div>
        <h2>Top Surnames</h2>
        <table><thead><tr><th>Surname</th><th>People</th></tr></thead><tbody>
        """
        for s in st.topSurnames {
            html += "<tr><td>\(esc(s.surname))</td><td>\(s.count)</td></tr>"
        }
        html += "</tbody></table>"
        return html
    }

    private static func renderProblemAudit(_ db: GenealogyDatabase, privatizeLiving: Bool) throws -> String {
        let esc = TemplateEngine.escapeHTML
        let all = try AnalysisTools.findProblems(in: db)
        // A problem can name the parents too, so it's hidden when any of the three is living.
        let probs = !privatizeLiving ? all : try all.filter { p in
            try !p.person.living && !db.parentLinks(for: p.person.id).contains { $0.father?.living == true || $0.mother?.living == true }
        }
        let hidden = all.count - probs.count
        let hiddenLine = hidden == 0 ? "" : "<p class=\"meta\">\(hidden) about living people \(hidden == 1 ? "is" : "are") hidden.</p>"
        guard !probs.isEmpty || hidden > 0 else { return "<p><span class=\"pill\">Clean Archive</span> No data quality issues detected.</p>" }
        guard !probs.isEmpty else { return hiddenLine }
        var html = hiddenLine + "<table><thead><tr><th>Severity</th><th>Person</th><th>Issue</th></tr></thead><tbody>"
        for p in probs {
            let cls = p.severity == "error" ? "err" : "warn"
            html += "<tr><td><span class=\"pill \(cls)\">\(esc(p.severity.capitalized))</span></td><td><strong>\(esc(p.person.name))</strong></td><td>\(esc(p.message))</td></tr>"
        }
        html += "</tbody></table>"
        return html
    }
}

extension GenealogyDatabase {
    /// The same file through a connection of its own, where private records don't exist: temporary views, which SQLite
    /// looks up before the file's tables, hide them and what belongs to them. The caller closes it. It's a separate
    /// connection because background exports use the app's own. Only for reading.
    /// `hidingLiving` also drops a couple's events when a hidden partner is living: once hidden, nothing later can tell they are.
    func withoutPrivateRecords(hidingLiving: Bool = false) throws -> GenealogyDatabase {
        let db = try GenealogyDatabase.open(at: path)
        func open(_ table: String, _ alias: String = "t") throws -> String {
            try db.connection.tableColumns(table).contains("IsPrivate") ? "IFNULL(\(alias).IsPrivate, 0) = 0" : "1"
        }
        /// True unless the row `id` of `table` is private. Rows that point nowhere stay as they are.
        func unhidden(_ table: String, _ key: String, _ id: String) throws -> String {
            "NOT EXISTS (SELECT 1 FROM main.\(table) x WHERE x.\(key) = \(id) AND NOT (\(try open(table, "x"))))"
        }
        func view(_ table: String, replacing: [String: String] = [:], where conditions: String...) throws {
            let columns = replacing.isEmpty ? "*" : try db.connection.tableColumns(table).sorted().map { c in
                let quoted = "\"" + c.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                return replacing[c].map { "\($0) AS \(quoted)" } ?? "t.\(quoted)"
            }.joined(separator: ", ")
            try db.connection.run("CREATE TEMP VIEW \(table) AS SELECT \(columns) FROM main.\(table) t WHERE \(([try open(table)] + conditions).joined(separator: " AND "));")
        }
        do {
            // The years saved with a name would otherwise give away a private birth or death.
            func year(_ column: String, _ types: String) throws -> String {
                "CASE WHEN EXISTS (SELECT 1 FROM main.EventTable e WHERE e.OwnerID = t.OwnerID AND e.OwnerType = 0 AND e.EventType IN (\(types)) AND NOT (\(try open("EventTable", "e")))) THEN 0 ELSE t.\(column) END"
            }
            let privateLink = "SELECT 1 FROM main.ChildTable c WHERE c.ChildID = t.PersonID AND c.FamilyID = t.ParentID AND NOT (\(try open("ChildTable", "c")))"
            try view("PersonTable", replacing: ["ParentID": "CASE WHEN EXISTS (\(privateLink)) THEN 0 ELSE t.ParentID END"])
            try view("NameTable", replacing: ["BirthYear": year("BirthYear", "1, 3, 7"), "DeathYear": year("DeathYear", "2, 4, 5")], where: unhidden("PersonTable", "PersonID", "t.OwnerID"))
            try view("FamilyTable")
            try view("ChildTable", where: unhidden("PersonTable", "PersonID", "t.ChildID"), unhidden("FamilyTable", "FamilyID", "t.FamilyID"))
            let hiddenLivingPartner = """
                SELECT 1 FROM main.FamilyTable f JOIN main.PersonTable p ON p.PersonID IN (f.FatherID, f.MotherID)
                WHERE f.FamilyID = t.OwnerID AND p.Living <> 0 AND NOT (\(try open("PersonTable", "p")))
                """
            try view("EventTable", where: hidingLiving ? "(t.OwnerType <> 1 OR NOT EXISTS (\(hiddenLivingPartner)))" : "1", "(t.OwnerType <> 0 OR \(unhidden("PersonTable", "PersonID", "t.OwnerID")))", "(t.OwnerType <> 1 OR \(unhidden("FamilyTable", "FamilyID", "t.OwnerID")))")
            try view("SourceTable")
            try view("CitationTable", where: unhidden("SourceTable", "SourceID", "t.SourceID"))
            try view("CitationLinkTable", where: "(t.OwnerType <> 2 OR EXISTS (SELECT 1 FROM temp.EventTable e WHERE e.EventID = t.OwnerID))")
            try view("DzindeNoteTable")
            return db
        } catch {
            db.close()
            throw error
        }
    }

    /// On a connection from `withoutPrivateRecords`, takes out private notes that an older Gramps import also copied into the person's own note.
    func withoutPrivateNotes(_ text: String, personID: Int) throws -> String {
        let hidden = try connection.query("""
            SELECT n.Body FROM main.DzindeNoteTable n JOIN main.DzindeNoteLinkTable l ON l.NoteID = n.NoteID
            WHERE l.OwnerType = 0 AND l.OwnerID = ? AND n.Body <> '' AND n.NoteID NOT IN (SELECT NoteID FROM DzindeNoteTable);
            """, [.int(Int64(personID))])
        // Found in the original text and removed together, because one note can contain or overlap another.
        var secret = IndexSet()
        let whole = text as NSString
        for body in hidden.map({ $0.string("Body") }) {
            var from = 0
            while from < whole.length {
                let hit = whole.range(of: body, range: NSRange(location: from, length: whole.length - from))
                guard hit.length > 0 else { break }
                secret.insert(integersIn: hit.location..<(hit.location + hit.length))
                from = hit.location + 1
            }
        }
        let rest = NSMutableString(string: text)
        for range in secret.rangeView.reversed() { rest.deleteCharacters(in: NSRange(range)) }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
