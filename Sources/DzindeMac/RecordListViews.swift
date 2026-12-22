import SwiftUI
import AppKit
import QuickLook
import QuickLookThumbnailing
import UniformTypeIdentifiers
import DzindeCore

// MARK: - People

struct PeopleDirectoryView: View {
    @Environment(AppState.self) private var state
    @State private var query = ""
    @State private var filter: Filter = .everyone
    @State private var groups: [GroupRecord] = []
    @State private var groupMembers: Set<Int> = []
    @State private var sort = [KeyPathComparator(\PersonSummary.sortName, comparator: .localizedStandard)]

    private enum Filter: Hashable {
        case everyone, bookmarked, living, noParents, noDates, group(Int)
    }

    private var rows: [PersonSummary] {
        state.people(matching: query).filter { p in
            switch filter {
            case .everyone: true
            case .bookmarked: p.bookmark
            case .living: p.living
            case .noParents: !p.hasParents
            case .noDates: p.birthYear == 0 && p.deathYear == 0
            case .group: groupMembers.contains(p.id)
            }
        }
        .sorted(using: sort)
    }

    var body: some View {
        let rows = rows
        Table(rows, selection: Binding(
            get: { state.selectedPersonID as Int? },
            set: { if let id = $0 { state.selectPerson(id) } }
        ), sortOrder: $sort) {
            TableColumn("Name", value: \.sortName, comparator: .localizedStandard) { p in
                HStack(spacing: 8) {
                    PersonAvatar(person: p, size: 22)
                    Text(p.name.isEmpty ? "(Unnamed)" : p.name)
                    if p.bookmark {
                        Image(systemName: "star.fill").imageScale(.small).foregroundStyle(DzindeTheme.ochre).accessibilityLabel("Bookmarked")
                    }
                }
            }
            .width(min: 180, ideal: 260)
            TableColumn("Born", value: \.birthYear) { p in Text(year(p.birthYear)).monospacedDigit() }
                .width(min: 50, ideal: 60, max: 90)
            TableColumn("Birthplace", value: \.birthPlace, comparator: .localizedStandard) { p in
                Text(p.birthPlace).foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 260)
            TableColumn("Died", value: \.deathYear) { p in
                Text(p.living && p.deathYear == 0 ? "Living" : year(p.deathYear)).monospacedDigit()
            }
            .width(min: 50, ideal: 60, max: 90)
            TableColumn("Sex", value: \.sex.label) { p in Text(p.sex.label).foregroundStyle(.secondary) }
                .width(min: 60, ideal: 70, max: 100)
            TableColumn("ID", value: \.id) { p in Text(verbatim: "\(p.id)").monospacedDigit().foregroundStyle(.secondary) }
                .width(min: 36, ideal: 44, max: 80)
        }
        .contextMenu(forSelectionType: Int.self) { ids in
            if let id = ids.first {
                Button("Show in Family Tree") { state.selectPerson(id, openTree: true) }
                Divider()
                Button("Add Spouse…") { state.addRelativeSheet = .spouse(of: id) }
                Button("Add Child…") { state.addRelativeSheet = .child(of: id, familyID: 0) }
            }
        } primaryAction: { ids in
            if let id = ids.first { state.selectPerson(id, openTree: true) }
        }
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(rows.isEmpty ? .disabled : .enabled)
        .background(DzindeTheme.surface)
        .overlay {
            if rows.isEmpty {
                if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if state.peopleIndex.isEmpty {
                    EmptyStudioState(symbol: "person.2", title: "No people yet", message: "Add the first person, or import a GEDCOM or Gramps file.", actionTitle: "Add Person") {
                        state.addRelativeSheet = .individual
                    }
                } else {
                    ContentUnavailableView("Nobody matches this filter", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Name or year")
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: $filter) {
                    Text("Everyone").tag(Filter.everyone)
                    Text("Bookmarked").tag(Filter.bookmarked)
                    Text("Living").tag(Filter.living)
                    Text("Without Parents").tag(Filter.noParents)
                    Text("Without Dates").tag(Filter.noDates)
                    if !groups.isEmpty {
                        Section("Groups") {
                            ForEach(groups) { g in Text("\(g.name) (\(g.memberCount))").tag(Filter.group(g.id)) }
                        }
                    }
                }
                .help("Choose which people are listed")
            }
        }
        .task(id: state.revision) { groups = (try? state.db?.allGroups()) ?? [] }
        .onChange(of: filter) { _, new in
            if case .group(let id) = new { groupMembers = Set((try? state.db?.groupMembers(id)) ?? []) }
        }
    }

    private func year(_ y: Int) -> String { y > 0 ? "\(y)" : "" }
}

private extension PersonSummary {
    var sortName: String { "\(surname) \(given)" }
    var birthPlace: String { birth?.place ?? "" }
}

// MARK: - Sources

struct SourcesArchiveView: View {
    @Environment(AppState.self) private var state
    @State private var sources: [SourceRecord] = []
    @State private var templates: [SourceTemplateRecord] = []
    @State private var selection: Int?
    @State private var query = ""

    private var rows: [SourceRecord] {
        query.isEmpty ? sources : sources.filter { $0.name.localizedStandardContains(query) || $0.comments.localizedStandardContains(query) }
    }

    var body: some View {
        ListDetailLayout {
            List(rows, selection: $selection) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).lineLimit(2)
                    Text("\(s.templateID == 0 ? "Free-form" : s.templateName) · cited \(s.citationCount) \(s.citationCount == 1 ? "time" : "times")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            }
            .overlay {
                if !query.isEmpty && rows.isEmpty { ContentUnavailableView.search(text: query) }
            }
        } detail: {
            if let source = sources.first(where: { $0.id == selection }) {
                SourceEditor(source: source).id(source.id)
            } else {
                EmptyStudioState(symbol: "books.vertical", title: sources.isEmpty ? "No sources yet" : "Select a source",
                                 message: "Record each register, certificate, book or website once, then cite it from any fact.")
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search sources")
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Free-Form Source") { add(templateID: 0, label: "Untitled source") }
                    Divider()
                    ForEach(Dictionary(grouping: templates, by: \.category).sorted { $0.key < $1.key }, id: \.key) { category, items in
                        Section(category) {
                            ForEach(items) { t in Button(t.name) { add(templateID: t.id, label: "Untitled \(t.name.lowercased())") } }
                        }
                    }
                } label: {
                    Label("New Source", systemImage: "plus.square")
                }
                .help("Add a source")
            }
        }
        .task(id: state.revision) {
            sources = (try? state.db?.allSources()) ?? []
            templates = (try? state.db?.allSourceTemplates()) ?? []
            if let reveal = state.revealID { selection = reveal; state.revealID = nil }
            if selection == nil || !sources.contains(where: { $0.id == selection }) { selection = sources.first?.id }
        }
    }

    private func add(templateID: Int, label: String) {
        state.commitPendingEdit()
        state.perform { selection = try $0.saveSource(name: label, templateID: templateID) }
    }
}

private struct SourceEditor: View {
    @Environment(AppState.self) private var state
    let source: SourceRecord
    @State private var draft: Draft
    @State private var fields: [SourceFieldDefinition] = []
    @State private var uses: [CitationUse] = []
    @State private var confirmDelete = false

    struct Draft: Equatable {
        var name, refNumber, actualText, comments: String
        var isPrivate: Bool
        var fields: [String: String]

        init(_ s: SourceRecord) {
            name = s.name; refNumber = s.refNumber; actualText = s.actualText; comments = s.comments
            isPrivate = s.isPrivate; fields = s.fields
        }
    }

    init(source: SourceRecord) {
        self.source = source
        _draft = State(initialValue: Draft(source))
    }

    var body: some View {
        Form {
            Section {
                TextField("Title", text: $draft.name, axis: .vertical)
                ForEach(fields.filter { !$0.isCitationField }) { f in
                    TextField(f.label, text: Binding(get: { draft.fields[f.name] ?? "" }, set: { draft.fields[f.name] = $0 }),
                              prompt: f.hint.isEmpty ? nil : Text(f.hint), axis: .vertical)
                }
                TextField("Reference number", text: $draft.refNumber)
            }
            Section("Transcription") {
                TextEditor(text: $draft.actualText).font(.body).frame(minHeight: 70).accessibilityLabel("Transcription")
            }
            Section("Comments") {
                TextEditor(text: $draft.comments).font(.body).frame(minHeight: 50).accessibilityLabel("Comments")
                Toggle("Private: leave out of exports", isOn: $draft.isPrivate)
            }
            Section("Cited by") {
                if uses.isEmpty {
                    Text("Nothing cites this source yet. Open a person, then Evidence, to cite it.").foregroundStyle(.secondary)
                }
                ForEach(uses) { use in
                    LabeledContent {
                        if use.personID > 0 { Button("Show") { state.selectPerson(use.personID, openTree: true) } }
                    } label: {
                        Text(use.owner)
                        Text([use.fact, use.detail].filter { !$0.isEmpty }.joined(separator: " · "))
                    }
                }
            }
            Section {
                Button("Delete Source…", role: .destructive) { confirmDelete = true }
            }
        }
        .recordForm()
        .autosave(draft, saved: Draft(source)) { d in
            state.perform {
                try $0.saveSource(sourceID: source.id, name: d.name.isEmpty ? source.name : d.name, templateID: source.templateID, fields: d.fields,
                                  refNumber: d.refNumber, actualText: d.actualText, comments: d.comments, isPrivate: d.isPrivate)
            }
        }
        .task(id: state.revision) {
            fields = (try? state.db?.templateFields(source.templateID)) ?? []
            uses = (try? state.db?.citationUses(sourceID: source.id)) ?? []
        }
        .confirmationDialog("Delete “\(source.name)”?", isPresented: $confirmDelete) {
            Button("Delete Source", role: .destructive) {
                state.setPendingEdit(nil)
                state.perform("Source deleted.") { try $0.deleteSource(source.id) }
            }
        } message: {
            if !uses.isEmpty { Text("Its \(uses.count) citation\(uses.count == 1 ? "" : "s") will be removed too.") }
        }
    }
}

// MARK: - Notes & tags

struct NotesAndTagsView: View {
    @State private var showsTags = false

    var body: some View {
        Group {
            if showsTags { TagsView() } else { NotesView() }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $showsTags) {
                    Text("Notes").tag(false)
                    Text("Tags").tag(true)
                }
                .pickerStyle(.segmented)
            }
        }
    }
}

private struct NotesView: View {
    @Environment(AppState.self) private var state
    @State private var notes: [ReusableNoteRecord] = []
    @State private var selection: Int?
    @State private var query = ""

    private var rows: [ReusableNoteRecord] {
        query.isEmpty ? notes : notes.filter { $0.title.localizedStandardContains(query) || $0.body.localizedStandardContains(query) }
    }

    var body: some View {
        ListDetailLayout {
            List(rows, selection: $selection) { n in
                VStack(alignment: .leading, spacing: 2) {
                    Text(n.title.isEmpty ? "Untitled note" : n.title).lineLimit(1)
                    Text(n.body.isEmpty ? "Empty" : n.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .padding(.vertical, 3)
            }
            .overlay {
                if !query.isEmpty && rows.isEmpty { ContentUnavailableView.search(text: query) }
            }
        } detail: {
            if let note = notes.first(where: { $0.id == selection }) {
                NoteEditor(note: note).id(note.id)
            } else {
                EmptyStudioState(symbol: "note.text", title: "No notes yet",
                                 message: "Write a note once and link it to everyone it concerns, such as a family story or a voyage.",
                                 actionTitle: "New Note", action: add)
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search notes")
        .toolbar {
            ToolbarItem {
                Button("New Note", systemImage: "square.and.pencil", action: add).help("Write a new note")
            }
        }
        .task(id: state.revision) {
            notes = (try? state.db?.allReusableNotes()) ?? []
            if let reveal = state.revealID { selection = reveal; state.revealID = nil }
            if !notes.contains(where: { $0.id == selection }) { selection = notes.first?.id }
        }
    }

    private func add() {
        state.commitPendingEdit()
        state.perform { selection = try $0.saveReusableNote(title: "Untitled note", body: "") }
    }
}

private struct NoteEditor: View {
    @Environment(AppState.self) private var state
    let note: ReusableNoteRecord
    @State private var draft: Draft
    @State private var people: [PersonSummary] = []
    @State private var personToLink = 0
    @State private var confirmDelete = false

    struct Draft: Equatable { var title, category, body: String; var isPrivate: Bool }

    init(note: ReusableNoteRecord) {
        self.note = note
        _draft = State(initialValue: Self.saved(note))
    }

    private static func saved(_ n: ReusableNoteRecord) -> Draft {
        Draft(title: n.title, category: n.category, body: n.body, isPrivate: n.isPrivate)
    }

    var body: some View {
        Form {
            Section {
                TextField("Title", text: $draft.title)
                TextField("Category", text: $draft.category)
            }
            Section("Note") {
                TextEditor(text: $draft.body)
                    .font(DzindeTheme.editorialBody())
                    .lineSpacing(4)
                    .frame(minHeight: 200)
                    .accessibilityLabel("Note text")
                Toggle("Private: leave out of exports", isOn: $draft.isPrivate)
            }
            Section("Linked people") {
                ForEach(people) { p in
                    HStack {
                        Button { state.selectPerson(p.id, openTree: true) } label: { PersonRow(person: p) }.buttonStyle(.plain)
                        Button("Unlink", systemImage: "minus.circle") {
                            state.commitPendingEdit()
                            state.perform { try $0.unlinkReusableNote(noteID: note.id, ownerType: .person, ownerID: p.id) }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Unlink \(p.name)")
                    }
                }
                PersonPicker(prompt: "Link a person…", personID: $personToLink)
                    .onChange(of: personToLink) { _, id in
                        guard id > 0 else { return }
                        state.commitPendingEdit()
                        state.perform { try $0.linkReusableNote(noteID: note.id, ownerType: .person, ownerID: id) }
                        personToLink = 0
                    }
            }
            Section {
                Button("Delete Note…", role: .destructive) { confirmDelete = true }
            }
        }
        .recordForm()
        .autosave(draft, saved: Self.saved(note)) { d in
            state.perform { try $0.saveReusableNote(id: note.id, title: d.title, category: d.category, body: d.body, isPrivate: d.isPrivate) }
        }
        .task(id: state.revision) { people = (try? state.db?.people(linkedToNote: note.id)) ?? [] }
        .confirmationDialog("Delete “\(note.title)”?", isPresented: $confirmDelete) {
            Button("Delete Note", role: .destructive) {
                state.setPendingEdit(nil)
                state.perform("Note deleted.") { try $0.deleteReusableNote(note.id) }
            }
        } message: {
            Text("It will also be unlinked from everyone.")
        }
    }
}

private struct TagsView: View {
    @Environment(AppState.self) private var state
    @State private var tags: [TagRecord] = []
    @State private var selection: Int?

    var body: some View {
        ListDetailLayout {
            List(tags, selection: $selection) { t in
                HStack {
                    Circle().fill(DzindeTheme.hexColor(t.colorHex)).frame(width: 10, height: 10)
                    Text(t.name)
                    Spacer()
                    Text("\(t.usageCount)").monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        } detail: {
            if let tag = tags.first(where: { $0.id == selection }) {
                TagEditor(tag: tag).id(tag.id)
            } else {
                EmptyStudioState(symbol: "tag", title: "No tags yet", message: "Use coloured tags to mark people while you research, such as “DNA match” or “Needs proof”.",
                                 actionTitle: "New Tag", action: add)
            }
        }
        .toolbar {
            ToolbarItem { Button("New Tag", systemImage: "plus.square", action: add).help("Create a tag") }
        }
        .task(id: state.revision) {
            tags = (try? state.db?.allTags()) ?? []
            if !tags.contains(where: { $0.id == selection }) { selection = tags.first?.id }
        }
    }

    private func add() {
        state.commitPendingEdit()
        // createTag returns the existing tag for a name already in use, so pick a free one
        var name = "New tag", n = 2
        while tags.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { name = "New tag \(n)"; n += 1 }
        state.perform { selection = try $0.createTag(name: name) }
    }
}

private struct TagEditor: View {
    @Environment(AppState.self) private var state
    let tag: TagRecord
    @State private var draft: Draft
    @State private var people: [PersonSummary] = []
    @State private var confirmDelete = false

    struct Draft: Equatable { var name, color, description: String }

    init(tag: TagRecord) {
        self.tag = tag
        _draft = State(initialValue: Draft(name: tag.name, color: tag.colorHex, description: tag.description))
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft.name)
                ColorPicker("Color", selection: Binding(get: { DzindeTheme.hexColor(draft.color) }, set: { draft.color = $0.hexString }), supportsOpacity: false)
                TextField("Description", text: $draft.description, axis: .vertical)
            }
            Section("Tagged people") {
                if people.isEmpty {
                    Text("Nobody has this tag. Open a person, then Evidence, to add it.").foregroundStyle(.secondary)
                }
                ForEach(people) { p in
                    Button { state.selectPerson(p.id, openTree: true) } label: { PersonRow(person: p) }.buttonStyle(.plain)
                }
            }
            Section {
                Button("Delete Tag…", role: .destructive) { confirmDelete = true }
            }
        }
        .recordForm()
        .autosave(draft, saved: Draft(name: tag.name, color: tag.colorHex, description: tag.description)) { d in
            state.perform { try $0.updateTag(tag.id, name: d.name.isEmpty ? tag.name : d.name, colorHex: d.color, description: d.description) }
        }
        .task(id: state.revision) { people = (try? state.db?.people(withTag: tag.id)) ?? [] }
        .confirmationDialog("Delete the tag “\(tag.name)”?", isPresented: $confirmDelete) {
            Button("Delete Tag", role: .destructive) {
                state.setPendingEdit(nil)
                state.perform("Tag deleted.") { try $0.deleteTag(tag.id) }
            }
        } message: {
            Text("It will be removed from \(tag.usageCount) \(tag.usageCount == 1 ? "record" : "records"). The people themselves stay.")
        }
    }
}

// MARK: - Tasks

struct TasksWorkspaceView: View {
    @Environment(AppState.self) private var state
    @State private var tasks: [TaskRecord] = []
    @State private var selection: Int?
    @State private var kind: TaskKind?

    var body: some View {
        ListDetailLayout {
            List(selection: $selection) {
                ForEach(TaskStatus.allCases) { status in
                    let rows = tasks.filter { $0.status == status && (kind == nil || $0.taskType == kind) }
                    if !rows.isEmpty {
                        Section(status.label) {
                            ForEach(rows) { t in row(t).tag(t.id) }
                        }
                    }
                }
            }
        } detail: {
            if let task = tasks.first(where: { $0.id == selection }) {
                TaskEditor(task: task).id(task.id)
            } else {
                EmptyStudioState(symbol: "checklist", title: "No tasks yet", message: "Keep track of records to look up, letters to send and what each search found.",
                                 actionTitle: "New Task", action: add)
            }
        }
        .toolbar {
            ToolbarItem {
                Picker("Type", selection: $kind) {
                    Text("All Types").tag(TaskKind?.none)
                    ForEach(TaskKind.allCases) { Text($0.label).tag(TaskKind?.some($0)) }
                }
                .help("Choose which tasks are listed")
            }
            ToolbarItem { Button("New Task", systemImage: "plus.square", action: add).help("Add a research task") }
        }
        .task(id: state.revision) {
            tasks = (try? state.db?.allTasks()) ?? []
            if let reveal = state.revealID { selection = reveal; state.revealID = nil }
            if !tasks.contains(where: { $0.id == selection }) { selection = tasks.first?.id }
        }
    }

    private func row(_ t: TaskRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TaskCheckbox(task: t)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).lineLimit(2).strikethrough(t.status == .completed).foregroundStyle(t.status == .completed ? .secondary : .primary)
                let detail = [t.taskType.label, t.linkedOwnerName, t.startDate].filter { !$0.isEmpty }.joined(separator: " · ")
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }

    private func add() {
        state.commitPendingEdit()
        state.perform { selection = try $0.saveTask(name: "New task", kind: kind ?? .todo) }
    }
}

struct TaskCheckbox: View {
    @Environment(AppState.self) private var state
    let task: TaskRecord

    var body: some View {
        let done = task.status == .completed
        Button {
            state.commitPendingEdit()
            state.perform { try $0.setTaskStatus(task.id, done ? .open : .completed) }
        } label: {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(DzindeTheme.rootAccent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(done ? "Mark \(task.name) as open" : "Mark \(task.name) as completed")
        .help(done ? "Mark as open" : "Mark as completed")
    }
}

private struct TaskEditor: View {
    @Environment(AppState.self) private var state
    let task: TaskRecord
    @State private var draft: Draft
    @State private var confirmDelete = false

    private static let priorities = ["None", "Highest", "Very high", "High", "Medium", "Low", "Very low", "Lowest"] // RootsMagic's 0–7

    struct Draft: Equatable {
        var name, startDate, details, results: String
        var kind: TaskKind
        var status: TaskStatus
        var priority: Int

        init(_ t: TaskRecord) {
            name = t.name; startDate = t.startDate; details = t.details; results = t.results
            kind = t.taskType; status = t.status; priority = t.priority
        }
    }

    init(task: TaskRecord) {
        self.task = task
        _draft = State(initialValue: Draft(task))
    }

    var body: some View {
        Form {
            Section {
                TextField("Task", text: $draft.name, axis: .vertical)
                Picker("Type", selection: $draft.kind) { ForEach(TaskKind.allCases) { Text($0.label).tag($0) } }
                Picker("Status", selection: $draft.status) { ForEach(TaskStatus.allCases) { Text($0.label).tag($0) } }
                Picker("Priority", selection: $draft.priority) {
                    ForEach(Self.priorities.indices, id: \.self) { Text(Self.priorities[$0]).tag($0) }
                }
                TextField("Start date", text: $draft.startDate, prompt: Text("12 Jan 2026"))
                if !task.linkedOwnerName.isEmpty { LabeledContent("About", value: task.linkedOwnerName) }
            }
            Section("Plan") { TextEditor(text: $draft.details).font(.body).frame(minHeight: 90).accessibilityLabel("Plan") }
            Section("What you found") { TextEditor(text: $draft.results).font(.body).frame(minHeight: 90).accessibilityLabel("What you found") }
            Section { Button("Delete Task…", role: .destructive) { confirmDelete = true } }
        }
        .recordForm()
        .autosave(draft, saved: Draft(task)) { d in
            state.perform {
                try $0.saveTask(taskID: task.id, name: d.name.isEmpty ? task.name : d.name, kind: d.kind, status: d.status, priority: d.priority,
                                startDate: d.startDate, details: d.details, results: d.results)
            }
        }
        .onChange(of: task) { _, new in draft.status = new.status } // ticked in the list
        .confirmationDialog("Delete “\(task.name)”?", isPresented: $confirmDelete) {
            Button("Delete Task", role: .destructive) {
                state.setPendingEdit(nil)
                state.perform("Task deleted.") { try $0.deleteTask(task.id) }
            }
        }
    }
}

// MARK: - Media

struct MediaGalleryView: View {
    @Environment(AppState.self) private var state
    @State private var media: [MediaRecord] = []
    @State private var query = ""
    @State private var selection: Int?
    @State private var preview: URL?
    @State private var renaming: MediaRecord?
    @State private var newCaption = ""
    @State private var removing: MediaRecord?

    private var rows: [MediaRecord] {
        query.isEmpty ? media : media.filter { $0.caption.localizedStandardContains(query) || $0.mediaFile.localizedStandardContains(query) }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 18)], spacing: 22) {
                ForEach(rows) { item in cell(item) }
            }
            .padding(24)
        }
        .background(DzindeTheme.canvas)
        .overlay {
            if media.isEmpty {
                EmptyStudioState(symbol: "photo.on.rectangle.angled", title: "No photos or documents yet",
                                 message: "Drag files here, or choose Add Media. Dzinde links to your files and leaves them where they are.",
                                 actionTitle: "Add Media…") { state.presentAddMediaPanel() }
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            if !files.isEmpty { state.addMedia(files) }
            return !files.isEmpty
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search media")
        .toolbar {
            ToolbarItem { Button("Add Media…", systemImage: "photo.badge.plus") { state.presentAddMediaPanel() }.help("Add photos or documents") }
        }
        .quickLookPreview($preview, in: rows.filter(\.fileExists).map { URL(fileURLWithPath: $0.fullPath) })
        .task(id: state.revision) { media = (try? state.db?.allMedia()) ?? [] }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { item in
            TextField("Caption", text: $newCaption)
            Button("Rename") { state.perform { try $0.updateMedia(item.id, caption: newCaption) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Remove “\(removing?.caption ?? "")” from this tree?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("Remove from Tree", role: .destructive) { state.perform { try $0.deleteMedia(item.id) } }
        } message: { _ in Text("The file itself stays on your Mac.") }
    }

    private func cell(_ item: MediaRecord) -> some View {
        Button {
            if selection == item.id, item.fileExists { preview = URL(fileURLWithPath: item.fullPath) }
            selection = item.id
        } label: {
            VStack(spacing: 8) {
                MediaThumbnail(item: item)
                    .frame(height: 130)
                    .frame(maxWidth: .infinity)
                Text(item.caption.isEmpty ? item.mediaFile : item.caption).lineLimit(2).multilineTextAlignment(.center)
                if !item.fileExists {
                    Label("File not found", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(DzindeTheme.ochre)
                } else if !item.dateText.isEmpty {
                    Text(item.dateText).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .background(selection == item.id ? DzindeTheme.rootAccentSoft : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.fullPath)
        .contextMenu {
            if item.fileExists {
                Button("Quick Look") { preview = URL(fileURLWithPath: item.fullPath) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.fullPath)]) }
            } else {
                Button("Locate File…") { state.presentLocateMediaPanel(item) }
            }
            Button("Rename…") { newCaption = item.caption; renaming = item }
            if let person = state.selectedPersonDetail?.summary {
                Divider()
                Button("Link to \(person.name)") { state.perform("Linked to \(person.name).") { try $0.linkMedia(mediaID: item.id, ownerType: .person, ownerID: person.id) } }
                if item.mediaType == .image {
                    Button("Use as Portrait of \(person.name)") {
                        state.perform("Portrait updated.") { try $0.linkMedia(mediaID: item.id, ownerType: .person, ownerID: person.id, isPrimary: true) }
                    }
                }
            }
            Divider()
            Button("Remove from Tree…", role: .destructive) { removing = item }
        }
    }
}

struct MediaThumbnail: View {
    let item: MediaRecord
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
            } else {
                Image(systemName: symbol).font(.largeTitle).foregroundStyle(.tertiary)
            }
        }
        .task(id: item.fullPath) {
            guard item.fileExists else { image = nil; return }
            let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: item.fullPath), size: CGSize(width: 220, height: 160),
                                                       scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }

    private var symbol: String {
        switch item.mediaType {
        case .image: "photo"
        case .file: "doc.text"
        case .sound: "waveform"
        case .video: "film"
        }
    }
}

extension AppState {
    /// Adds files to the tree, linked to `personID` when given. Their first image becomes the portrait.
    func addMedia(_ urls: [URL], linkTo personID: Int? = nil) {
        perform("Added \(urls.count) \(urls.count == 1 ? "file" : "files").") { db in
            var needsPortrait = try personID.map { try db.primaryPhotoPath(for: $0) == nil } ?? false
            for url in urls {
                let type = UTType(filenameExtension: url.pathExtension) ?? .data
                let kind: MediaKind = type.conforms(to: .image) ? .image : type.conforms(to: .audio) ? .sound : type.conforms(to: .audiovisualContent) ? .video : .file
                let portrait = needsPortrait && kind == .image
                try db.addMedia(filePath: url.path, mediaType: kind, linkToOwner: personID.map { (.person, $0) }, isPrimary: portrait)
                if portrait { needsPortrait = false }
            }
        }
    }

    func presentAddMediaPanel(linkTo personID: Int? = nil) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose photos, scans, recordings or documents."
        if panel.runModal() == .OK, !panel.urls.isEmpty { addMedia(panel.urls, linkTo: personID) }
    }

    func presentLocateMediaPanel(_ item: MediaRecord) {
        let panel = NSOpenPanel()
        panel.prompt = "Use This File"
        panel.message = "Find “\(item.mediaFile)”. It was last at \(item.mediaPath)."
        if panel.runModal() == .OK, let url = panel.url { perform("File found.") { try $0.updateMedia(item.id, filePath: url.path) } }
    }
}
