import SwiftUI
import AppKit
import DzindeCore

// MARK: - Search

struct SearchStudioView: View {
    @Environment(AppState.self) private var state
    @State private var query = ""

    private static let kinds: [(String, String, String)] = [
        ("person", "People", "person"), ("family", "Families", "person.2"), ("place", "Places", "map"),
        ("source", "Sources", "books.vertical"), ("note", "Notes", "note.text")
    ]

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespaces)
        Group {
            if term.count < 2 {
                EmptyStudioState(symbol: "magnifyingglass", title: "Search everything",
                                 message: "Finds words in names, facts, notes, places and sources. To jump straight to a person, press ⌘K anywhere.")
            } else {
                LoadedView(id: AnyHashable([AnyHashable(term), AnyHashable(state.revision)]), message: "Searching…") { db in
                    try AnalysisTools.findEverywhere(in: db, query: term)
                } content: { hits in
                    if hits.isEmpty { ContentUnavailableView.search(text: term) } else { results(hits) }
                }
            }
        }
        .background(DzindeTheme.canvas)
        .searchable(text: $query, placement: .toolbar, prompt: "Names, facts, places, notes, sources")
    }

    private func results(_ hits: [SearchHit]) -> some View {
        List {
            ForEach(Self.kinds, id: \.0) { kind, title, symbol in
                let group = hits.filter { $0.kind == kind }
                if !group.isEmpty {
                    Section("\(title) (\(group.count))") {
                        ForEach(group) { hit in
                            Button { open(hit) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Image(systemName: symbol).foregroundStyle(DzindeTheme.rootAccent).frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(hit.title)
                                        if hit.snippet != hit.title { Text(hit.snippet).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                                    }
                                    Spacer()
                                    Text(hit.whereFound).font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func open(_ hit: SearchHit) {
        switch hit.kind {
        case "person": state.selectPerson(hit.ownerID, openTree: true)
        case "family":
            state.selectPerson((try? state.db?.anyPerson(ownerType: 1, ownerID: hit.ownerID)) ?? 0, openTree: true)
            state.treeMode = .family
        case "place": state.revealID = hit.ownerID; state.selectedSection = .places
        case "source": state.revealID = hit.ownerID; state.selectedSection = .sources
        default: state.revealID = hit.ownerID; state.selectedSection = .notesTags
        }
    }
}

// MARK: - Tools

struct ToolsWorkbenchView: View {
    enum Tool: String, CaseIterable, Identifiable {
        case problems = "Possible Problems"
        case duplicates = "Duplicate People"
        case cleanup = "Clean Up Text"
        case relationship = "Relationship Calculator"
        case trees = "Separate Trees"
        case prompt = "Research Summary"
        case maintenance = "File Maintenance"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .problems: "exclamationmark.triangle"
            case .duplicates: "person.2.badge.minus"
            case .cleanup: "textformat"
            case .relationship: "point.topleft.down.to.point.bottomright.curvepath"
            case .trees: "square.on.square.dashed"
            case .prompt: "text.quote"
            case .maintenance: "externaldrive"
            }
        }
    }

    @State private var tool: Tool? = .problems

    var body: some View {
        ListDetailLayout {
            List(Tool.allCases, selection: $tool) { Label($0.rawValue, systemImage: $0.symbol).padding(.vertical, 3) }
        } detail: {
            switch tool ?? .problems {
            case .problems: ProblemsTool()
            case .duplicates: DuplicatesTool()
            case .cleanup: CleanupTool()
            case .relationship: RelationshipTool()
            case .trees: SeparateTreesTool()
            case .prompt: ResearchSummaryTool()
            case .maintenance: MaintenanceTool()
            }
        }
    }
}

/// One line saying what the tool does, above its results.
private struct ToolPage<Content: View>: View {
    let intro: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(intro).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct AllClear: View {
    let title: String
    let message: String
    var body: some View { ContentUnavailableView(title, systemImage: "checkmark.circle", description: Text(message)) }
}

private struct ProblemsTool: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ToolPage(intro: "Dates and ages that can't be right or look unlikely, such as a birth after a mother's death. Ignore the ones you have checked.") {
            LoadedView(id: state.revision, message: "Checking every person…") { try AnalysisTools.findProblems(in: $0) } content: { problems in
                if problems.isEmpty {
                    AllClear(title: "No problems found", message: "Every date and age in this tree is plausible.")
                } else {
                    List(problems) { p in
                        HStack(spacing: 12) {
                            Image(systemName: p.severity == "error" ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(p.severity == "error" ? DzindeTheme.crimson : DzindeTheme.ochre)
                                .accessibilityLabel(p.severity == "error" ? "Error" : "Warning")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.person.name)
                                Text(p.message).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Show") { state.selectPerson(p.person.id, openTree: true) }
                            Button("Ignore") { state.perform { try AnalysisTools.dismissProblem(in: $0, personID: p.person.id, ruleID: p.ruleID) } }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
        }
    }
}

private struct DuplicatesTool: View {
    @Environment(AppState.self) private var state
    @State private var pending: (keep: PersonSummary, drop: PersonSummary)?

    var body: some View {
        ToolPage(intro: "People who may have been entered twice. Merging moves every fact, family, note and photo to the person you keep.") {
            LoadedView(id: state.revision, message: "Comparing people…") { try AnalysisTools.findDuplicates(in: $0) } content: { pairs in
                if pairs.isEmpty {
                    AllClear(title: "No likely duplicates", message: "Nobody shares a similar name and birth year.")
                } else {
                    List(pairs) { pair in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top, spacing: 16) {
                                side(pair.personA, other: pair.personB)
                                side(pair.personB, other: pair.personA)
                            }
                            HStack {
                                Text(pair.reasons.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                Button("Not the Same Person") {
                                    state.perform { try AnalysisTools.markNotDuplicate(in: $0, a: pair.personA.id, b: pair.personB.id) }
                                }
                            }
                        }
                        .padding(.vertical, 10)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
        }
        .confirmationDialog("Merge these two people?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            if let pending {
                Button("Merge into \(pending.keep.name)", role: .destructive) {
                    state.perform("Merged into \(pending.keep.name).") { try AnalysisTools.mergePeople(in: $0, keepID: pending.keep.id, dropID: pending.drop.id) }
                }
            }
        } message: {
            Text("\(pending?.drop.name ?? "") (\(pending?.drop.lifespanText ?? "")) becomes part of \(pending?.keep.name ?? "") (\(pending?.keep.lifespanText ?? "")').")
        }
    }

    private func side(_ person: PersonSummary, other: PersonSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { state.selectPerson(person.id, openTree: true) } label: { PersonRow(person: person) }.buttonStyle(.plain)
            Text([person.birth?.date, person.birth?.place].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Button("Keep This One…") { pending = (person, other) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CleanupTool: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ToolPage(intro: "Names and places with stray spaces, stray commas or surnames typed in capitals. Check each change before you apply it.") {
            LoadedView(id: state.revision, message: "Reading names and places…") { try AnalysisTools.dataCleanSuggestions(in: $0) } content: { items in
                if items.isEmpty {
                    AllClear(title: "Nothing to clean up", message: "Names and places are written consistently.")
                } else {
                    VStack(spacing: 0) {
                        List(items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.before).strikethrough().foregroundStyle(.secondary)
                                    Text(item.after)
                                }
                                Spacer()
                                Text(item.issue).font(.caption).foregroundStyle(.secondary)
                                Button("Apply") { state.perform { _ = try AnalysisTools.applyDataClean(in: $0, suggestions: [item]) } }
                            }
                            .padding(.vertical, 4)
                        }
                        .scrollContentBackground(.hidden)
                        Divider()
                        HStack {
                            Spacer()
                            Button("Apply All \(items.count)") {
                                state.perform("Cleaned up \(items.count) records.") { _ = try AnalysisTools.applyDataClean(in: $0, suggestions: items) }
                            }
                        }
                        .padding(12)
                    }
                }
            }
        }
    }
}

private struct RelationshipTool: View {
    @Environment(AppState.self) private var state
    @State private var a = 0
    @State private var b = 0

    var body: some View {
        ToolPage(intro: "Find out how any two people in the tree are related.") {
            VStack(spacing: 28) {
                Form {
                    LabeledContent("First person") { PersonPicker(prompt: "Choose…", personID: $a) }
                    LabeledContent("Second person") { PersonPicker(prompt: "Choose…", personID: $b) }
                }
                .fixedSize()
                if a > 0 && b > 0 { answer }
                Spacer()
            }
            .padding(.top, 28)
        }
        .onAppear {
            a = state.settings.rootPersonId > 0 ? state.settings.rootPersonId : state.selectedPersonID
            if state.selectedPersonID != a { b = state.selectedPersonID }
        }
    }

    @ViewBuilder private var answer: some View {
        let results = (try? state.db?.relationships(from: a, to: b)) ?? []
        let first = name(a), second = name(b)
        if let r = results.first, a != b {
            VStack(spacing: 14) {
                Text("\(second) is \(first)’s \(r.name)").font(DzindeTheme.editorialTitle(22)).multilineTextAlignment(.center)
                if !r.commonAncestors.isEmpty && r.generationsFromA > 0 && r.generationsFromB > 0 {
                    Text(r.commonAncestors.count == 1 ? "Shared ancestor" : "Shared ancestors").foregroundStyle(.secondary)
                    ForEach(r.commonAncestors) { p in
                        Button { state.selectPerson(p.id, openTree: true) } label: { PersonRow(person: p).frame(width: 300) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 24)
        } else {
            Text(a == b ? "Choose two different people." : "\(first) and \(second) have no shared ancestor in this tree.").foregroundStyle(.secondary)
        }
    }

    private func name(_ id: Int) -> String { state.peopleIndex.first { $0.id == id }?.name ?? "" }
}

private extension GenealogyDatabase {
    func relationships(from a: Int, to b: Int) throws -> [RelationshipResult] { try AnalysisTools.relationships(in: self, from: a, to: b) }
}

private struct SeparateTreesTool: View {
    @Environment(AppState.self) private var state
    private struct Tree: Identifiable, Sendable { let size: Int; let start: PersonSummary; var id: Int { start.id } }

    var body: some View {
        ToolPage(intro: "Groups of people with no family link between them. A tree of one is usually someone who still needs a parent, spouse or child added.") {
            LoadedView(id: state.revision, message: "Following family links…") { db in
                try AnalysisTools.countTrees(in: db).map { Tree(size: $0.size, start: $0.start) }
            } content: { trees in
                if trees.count <= 1 {
                    AllClear(title: "Everyone is connected", message: "All the people in this file belong to one tree.")
                } else {
                    List(trees) { t in
                        Button { state.selectPerson(t.start.id, openTree: true) } label: {
                            PersonRow(person: t.start, detail: t.size == 1 ? "On their own" : "\(t.size) connected people")
                        }
                        .buttonStyle(.plain).padding(.vertical, 3)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
        }
    }
}

private struct ResearchSummaryTool: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ToolPage(intro: "Everything known about the selected person as plain text, to paste into an email, a forum post or an AI assistant. Nothing is sent anywhere until you paste it.") {
            let text = state.selectedPersonID > 0 ? (try? state.db.map { try AnalysisTools.buildResearchPrompt(in: $0, personID: state.selectedPersonID) }) ?? "" : ""
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    Text(text).textSelection(.enabled).frame(maxWidth: 640, alignment: .leading).padding(20).frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack {
                    if state.selectedPersonDetail?.summary.living == true {
                        Label("This person is living. Think before sharing their details.", systemImage: "hand.raised").foregroundStyle(DzindeTheme.ochre)
                    }
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        state.notify("Copied.")
                    }
                    .disabled(text.isEmpty)
                }
                .padding(12)
            }
        }
    }
}

private struct MaintenanceTool: View {
    @Environment(AppState.self) private var state
    @State private var confirming: Job?

    struct Job: Identifiable {
        let id, title, detail, button: String
        var removesRecords = false
    }

    private let jobs = [
        Job(id: "integrity", title: "Check the file", detail: "Looks for damage in the tree file. Changes nothing.", button: "Check"),
        Job(id: "compact", title: "Compact the file", detail: "Frees space left by deleted records.", button: "Compact"),
        Job(id: "reindex", title: "Rebuild indexes", detail: "Try this if lists or searches look wrong.", button: "Rebuild"),
        Job(id: "unusedPlaces", title: "Remove unused places", detail: "Deletes places no fact refers to.", button: "Remove…", removesRecords: true),
        Job(id: "unusedSources", title: "Remove uncited sources", detail: "Deletes sources that nothing cites.", button: "Remove…", removesRecords: true)
    ]

    var body: some View {
        ToolPage(intro: "Housekeeping for the open tree file. Make a backup first if you are about to remove anything.") {
            Form {
                ForEach(jobs) { job in
                    LabeledContent {
                        Button(job.button) { if job.removesRecords { confirming = job } else { run(job) } }
                    } label: {
                        Text(job.title)
                        Text(job.detail)
                    }
                }
                LabeledContent {
                    Button("Update") {
                        state.perform("Living status updated.") { _ = try AnalysisTools.setLivingFlags(in: $0, maxYears: state.settings.livingYears) }
                    }
                } label: {
                    Text("Update who is living")
                    Text("Marks people as living or deceased from their dates, using the \(state.settings.livingYears)-year limit in Settings.")
                }
                LabeledContent {
                    Button("Back Up…") { state.presentBackupPanel() }
                } label: {
                    Text("Back up this tree")
                    Text("Saves a complete copy anywhere you like.")
                }
            }
            .recordForm()
        }
        .confirmationDialog(confirming?.title ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { job in
            Button("Remove", role: .destructive) { run(job) }
        } message: { job in Text(job.detail) }
    }

    private func run(_ job: Job) {
        var message = ""
        if state.perform(nil, { message = try $0.runMaintenance(job.id).joined(separator: " ") }) {
            if job.id == "compact" { state.forgetUndoHistory() } // compacting can renumber rows the undo history points at
            state.notify(message == "ok" ? "The file is in good shape." : message, isError: job.id == "integrity" && message != "ok")
        }
    }
}
