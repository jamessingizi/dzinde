import SwiftUI
import AppKit
import DzindeCore

/// Everything about the selected person: their story and family first, the paperwork further along.
public struct PersonInspectorView: View {
    @Environment(AppState.self) private var state
    @State private var editingName: PersonNameRecord?
    @State private var unlinking: Unlink?
    @State private var confirmDelete = false
    @State private var showTags = false
    @State private var citing = false

    private struct Unlink {
        let title, message: String
        let run: (GenealogyDatabase) throws -> Void
    }

    public init() {}

    public var body: some View {
        if let d = state.selectedPersonDetail {
            VStack(spacing: 0) {
                header(d)
                Picker("Show", selection: Bindable(state).inspectorTab) {
                    ForEach(InspectorTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 16).padding(.bottom, 12)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        switch state.inspectorTab {
                        case .story: story(d)
                        case .facts: facts(d)
                        case .evidence: evidence(d)
                        case .more: more(d)
                        }
                    }
                    .padding(16)
                }
                .id("\(d.id) \(state.inspectorTab.rawValue)") // a new person or tab starts at the top
            }
            .background(DzindeTheme.surface)
            .sheet(item: $editingName) { NameSheet(name: $0) }
            .sheet(isPresented: $citing) { CitationSheet(ownerType: .person, ownerID: d.id) }
            .confirmationDialog(unlinking?.title ?? "", isPresented: Binding(get: { unlinking != nil }, set: { if !$0 { unlinking = nil } })) {
                if let unlinking { Button("Remove Link", role: .destructive) { state.perform(nil, unlinking.run) } }
            } message: { Text(unlinking?.message ?? "") }
            .confirmationDialog("Delete \(d.summary.name)?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    state.setPendingEdit(nil)
                    state.perform("Deleted \(d.summary.name).") { try $0.deletePerson(d.id) }
                }
            } message: { Text("Their facts, notes and family links are deleted too.") }
        } else {
            EmptyStudioState(symbol: "person.crop.circle", title: "Nobody selected", message: "Click someone to see their life, family and sources.")
                .background(DzindeTheme.surface)
        }
    }

    // MARK: Header

    private func header(_ d: PersonDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                PersonAvatar(person: d.summary, size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(d.summary.name.isEmpty ? "(Unnamed)" : d.summary.name)
                        .font(DzindeTheme.editorialTitle(20))
                        .lineLimit(4) // not fixedSize: its height at zero width would push the whole window up under the toolbar
                        .textSelection(.enabled)
                    Text([d.summary.lifespanText, d.summary.sex == .unknown ? "" : d.summary.sex.label, state.settings.showIds ? "No. \(d.id)" : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .monospacedDigit().foregroundStyle(.secondary)
                    if let relation = relation(d) { Text(relation).foregroundStyle(DzindeTheme.rootAccent) }
                }
                Spacer(minLength: 0)
                Button(d.summary.bookmark ? "Remove Bookmark" : "Bookmark", systemImage: d.summary.bookmark ? "bookmark.fill" : "bookmark") { state.toggleBookmarkForSelected() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help(d.summary.bookmark ? "Remove the bookmark (⌘D)" : "Bookmark this person (⌘D)")
            }
            HStack {
                Button("Add Fact…") { state.addingFactForPersonID = d.id }
                Menu("Add Relative") { relativeItems(d.id) }.fixedSize()
                Spacer()
                Menu {
                    Button("Edit Name…") { editingName = d.names.first(where: \.isPrimary) ?? d.names.first }
                    Button("Add Photos or Documents…") { state.presentAddMediaPanel(linkTo: d.id) }
                    Button("Show Relationships from This Person") { state.setSelectedAsRootPerson() }
                    Divider()
                    Button("Delete Person…", role: .destructive) { confirmDelete = true }
                } label: { Label("More Actions", systemImage: "ellipsis.circle") }
                    .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("More actions for this person")
            }
        }
        .padding(16)
    }

    private func relation(_ d: PersonDetail) -> String? {
        guard !d.relationshipToRoot.isEmpty, let root = state.dashboard?.rootPerson else { return nil }
        if root.id == d.id { return "Relationships are shown from this person" }
        return "\(d.relationshipToRoot.prefix(1).uppercased())\(d.relationshipToRoot.dropFirst()) of \(root.name)"
    }

    @ViewBuilder private func relativeItems(_ id: Int) -> some View {
        Button("Father…") { state.addRelativeSheet = .father(of: id) }
        Button("Mother…") { state.addRelativeSheet = .mother(of: id) }
        Button("Spouse…") { state.addRelativeSheet = .spouse(of: id) }
        Button("Child…") { state.addRelativeSheet = .child(of: id, familyID: 0) }
    }

    // MARK: Story

    @ViewBuilder private func story(_ d: PersonDetail) -> some View {
        if d.narrativeSummary.isEmpty {
            Text("Add a birth, a home or an occupation and their story starts here.").foregroundStyle(.secondary)
        } else {
            Text(d.narrativeSummary).font(DzindeTheme.editorialBody(14)).lineSpacing(5).textSelection(.enabled)
        }

        InspectorSection("Parents") {
            ForEach(d.parents) { family in
                if let father = family.father { relative(father, parentRole("Father", family.relFather)) { removeParents(d, family) } }
                if let mother = family.mother { relative(mother, parentRole("Mother", family.relMother)) { removeParents(d, family) } }
            }
            if !d.parents.contains(where: { $0.father != nil }) { addRow("Add Father…", .father(of: d.id)) }
            if !d.parents.contains(where: { $0.mother != nil }) { addRow("Add Mother…", .mother(of: d.id)) }
        }

        ForEach(d.spouses) { family in
            InspectorSection(d.spouses.count > 1 ? "Family with \(family.spouse?.name ?? "unknown partner")" : "Spouse and children") {
                if let spouse = family.spouse {
                    relative(spouse, family.marriage.map { $0.date.isEmpty ? "Married" : "Married \($0.date)" } ?? "Spouse or partner") {
                        unlinking = Unlink(title: "Remove \(spouse.name) from this family?",
                                           message: "\(spouse.name) stays in the tree but is no longer linked to \(d.summary.name) or this family's children.") {
                            try $0.unlinkSpouse(familyID: family.id, personID: spouse.id)
                        }
                    }
                }
                ForEach(family.children) { child in
                    relative(child.person, child.relFather == .birth ? "Child" : "Child (\(child.relFather.label.lowercased()))") {
                        unlinking = Unlink(title: "Remove \(child.person.name) from this family?",
                                           message: "\(child.person.name) stays in the tree but is no longer a child of this couple.") {
                            try $0.unlinkChild(familyID: family.id, childID: child.person.id)
                        }
                    }
                }
                addRow("Add Child…", .child(of: d.id, familyID: family.id))
            }
        }
        if d.spouses.isEmpty {
            InspectorSection("Spouse and children") {
                addRow("Add Spouse…", .spouse(of: d.id))
                addRow("Add Child…", .child(of: d.id, familyID: 0))
            }
        }

        if !d.siblings.isEmpty {
            InspectorSection("Brothers and sisters") {
                ForEach(d.siblings) { relative($0, $0.sex == .male ? "Brother" : $0.sex == .female ? "Sister" : "Sibling") }
            }
        }

        InspectorSection("Notes") { NoteEditor(personID: d.id, saved: d.note).id(d.id) }
    }

    private func parentRole(_ role: String, _ kind: ChildRelationship) -> String { kind == .birth ? role : "\(role) (\(kind.label.lowercased()))" }

    private func removeParents(_ d: PersonDetail, _ family: ParentFamilyLink) {
        unlinking = Unlink(title: "Remove \(d.summary.name) from these parents?", message: "Everyone stays in the tree. Only the link between them is removed.") {
            try $0.unlinkChild(familyID: family.familyID, childID: d.id)
        }
    }

    private func relative(_ person: PersonSummary, _ role: String, remove: (() -> Void)? = nil) -> some View {
        Button { state.selectPerson(person.id) } label: { PersonRow(person: person, detail: role) }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Show \(person.name)") { state.selectPerson(person.id) }
                if let remove { Divider(); Button("Remove Family Link…", role: .destructive, action: remove) }
            }
    }

    private func addRow(_ title: String, _ context: AddRelativeContext) -> some View {
        Button(title) { state.addRelativeSheet = context }.buttonStyle(.borderless)
    }

    // MARK: Facts

    @ViewBuilder private func facts(_ d: PersonDetail) -> some View {
        // Marriages belong to the couple's record but are part of this person's life.
        let shared = d.spouses.flatMap { family in family.facts.map { (fact: $0, with: family.spouse?.name) } }
        let all = (d.facts.map { (fact: $0, with: String?.none) } + shared).enumerated()
            .sorted { ($0.element.fact.sortDate, $0.offset) < ($1.element.fact.sortDate, $1.offset) }.map(\.element)
        if all.isEmpty {
            Text("Births, homes, jobs, marriages and deaths go here.").foregroundStyle(.secondary)
        } else {
            VStack(spacing: 0) {
                ForEach(all, id: \.fact.id) { item in
                    factRow(item.fact, with: item.with)
                    if item.fact.id != all.last?.fact.id { Divider() }
                }
            }
        }
    }

    private func factRow(_ fact: FactRecord, with spouse: String?) -> some View {
        Button { state.editingFact = fact } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(fact.typeName).fontWeight(.medium)
                    if let shared = fact.shared { Text(shared.role).foregroundStyle(.secondary) }
                    Spacer()
                    Text(fact.dateText).monospacedDigit().foregroundStyle(.secondary)
                }
                let detail = [spouse.map { "with \($0)" } ?? "", fact.description, fact.place].filter { !$0.isEmpty }.joined(separator: " · ")
                HStack(alignment: .firstTextBaseline) {
                    if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    Label(fact.citationCount == 0 ? "No source" : fact.citationCount == 1 ? "1 source" : "\(fact.citationCount) sources",
                          systemImage: fact.citationCount == 0 ? "questionmark.circle" : "checkmark.seal")
                        .font(.caption).foregroundStyle(fact.citationCount == 0 ? DzindeTheme.inkTertiary : DzindeTheme.rootAccent)
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Edit this fact and its sources")
    }

    // MARK: Evidence

    @ViewBuilder private func evidence(_ d: PersonDetail) -> some View {
        InspectorSection("Photos and documents", action: ("Add…", { state.presentAddMediaPanel(linkTo: d.id) })) {
            if d.media.isEmpty {
                hint("Add a portrait, a certificate or a letter.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
                    ForEach(d.media) { item in
                        Button { state.revealID = item.id; state.selectedSection = .media } label: {
                            VStack(spacing: 4) {
                                MediaThumbnail(item: item).frame(height: 74)
                                Text(item.caption.isEmpty ? item.mediaFile : item.caption).font(.caption).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .help(item.isPrimary ? "Portrait" : "Show in Media")
                        .contextMenu {
                            if item.mediaType == .image {
                                Button("Use as Portrait") { state.perform { try $0.linkMedia(mediaID: item.id, ownerType: .person, ownerID: d.id, isPrimary: true) } }
                            }
                        }
                    }
                }
            }
        }
        InspectorSection("Sources about this person", action: ("Cite…", { citing = true })) {
            if d.citations.isEmpty { hint("Sources for one event, such as a birth, are listed with that fact.") }
            CitationList(citations: d.citations)
        }
        InspectorSection("Tags", action: ("Edit…", { showTags = true })) {
            if d.tags.isEmpty { hint("Tags group people your way, such as Emigrants or To check.") }
            ForEach(d.tags) { tag in
                Label { Text(tag.name) } icon: { Image(systemName: "tag.fill").foregroundStyle(DzindeTheme.hexColor(tag.colorHex)) }
            }
        }
        .popover(isPresented: $showTags, arrowEdge: .leading) { TagPicker(personID: d.id, assigned: Set(d.tags.map(\.id))) }
        if !d.reusableNotes.isEmpty {
            InspectorSection("Shared notes") {
                ForEach(d.reusableNotes) { note in
                    Button { state.revealID = note.id; state.selectedSection = .notesTags } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title).lineLimit(1)
                            Text(note.body).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if !d.tasks.isEmpty {
            InspectorSection("Tasks") {
                ForEach(d.tasks) { task in
                    HStack(alignment: .firstTextBaseline) { TaskCheckbox(task: task); Text(task.name) }
                }
            }
        }
    }

    private func hint(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary) }

    // MARK: More

    @ViewBuilder private func more(_ d: PersonDetail) -> some View {
        InspectorSection("Names", action: ("Add…", {
            editingName = .additional(for: d.id, given: d.summary.given)
        })) {
            ForEach(d.names) { name in
                Button { editingName = name } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text([name.prefix, name.given, name.surname, name.suffix].filter { !$0.isEmpty }.joined(separator: " "))
                            Text(name.isPrimary ? "Main name" : name.nameType.label).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "pencil").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Edit this name")
            }
        }
        InspectorSection("Record") {
            Picker("Sex", selection: edit(d.summary.sex) { try $0.updatePerson(d.id, sex: $1) }) { ForEach(Sex.allCases) { Text($0.label).tag($0) } }
            Picker("Certainty", selection: edit(d.proof) { try $0.updatePerson(d.id, proof: $1) }) { ForEach(ProofLevel.allCases) { Text($0.label).tag($0) } }
            Toggle("Living", isOn: edit(d.summary.living) { try $0.updatePerson(d.id, living: $1) })
            Toggle("Private: leave out of exports", isOn: edit(d.summary.isPrivate) { try $0.updatePerson(d.id, isPrivate: $1) })
        }
        if !d.associations.isEmpty {
            InspectorSection("Friends and associates") {
                ForEach(d.associations) { link in
                    if let other = link.otherPerson { relative(other, link.theirRole.isEmpty ? link.typeName : link.theirRole) }
                }
            }
        }
        InspectorSection("Search the web") {
            hint("Opens your browser with this person's name and dates.")
            ForEach(state.settings.webSearchProviders) { site in
                if let url = searchURL(site, d.summary) { Link(site.name, destination: url).foregroundStyle(DzindeTheme.rootAccent) }
            }
        }
    }

    private func edit<T>(_ value: T, _ save: @escaping (GenealogyDatabase, T) throws -> Void) -> Binding<T> {
        Binding(get: { value }, set: { new in state.perform { try save($0, new) } })
    }

    private func searchURL(_ site: WebSearchProvider, _ p: PersonSummary) -> URL? {
        // urlQueryAllowed keeps & and =, which would cut a name such as "Smith & Son" short.
        let safe = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+?#/"))
        func value(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }
        let filled = [("{given}", value(p.given)), ("{surname}", value(p.surname)), ("{birthyear}", p.birthYear > 0 ? "\(p.birthYear)" : ""), ("{deathyear}", p.deathYear > 0 ? "\(p.deathYear)" : "")]
            .reduce(site.url) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        guard let url = URL(string: filled), ["http", "https"].contains(url.scheme?.lowercased()) else { return nil } // the list comes from the tree file
        return url
    }
}

// MARK: - Inspector parts

private struct InspectorSection<Content: View>: View {
    let title: String
    var action: (title: String, run: () -> Void)?
    @ViewBuilder let content: Content

    init(_ title: String, action: (String, () -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.action = action.map { ($0.0, $0.1) }
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if let action { Button(action.title, action: action.run).controlSize(.small).accessibilityLabel("\(action.title) \(title)") }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct NoteEditor: View {
    @Environment(AppState.self) private var state
    let personID: Int
    let saved: String
    @State private var text: String

    init(personID: Int, saved: String) {
        self.personID = personID
        self.saved = saved
        _text = State(initialValue: saved)
    }

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 96)
            .padding(6)
            .background(DzindeTheme.canvas, in: RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topLeading) {
                if text.isEmpty { Text("Memories, questions, anything that isn't a fact").foregroundStyle(.secondary).padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false) }
            }
            .accessibilityLabel("Notes")
            .autosave(text, saved: saved) { value in state.perform { try $0.updatePerson(personID, note: value) } }
    }
}

private struct CitationList: View {
    @Environment(AppState.self) private var state
    let citations: [CitationRecord]
    var changed: () -> Void = {}

    var body: some View {
        ForEach(citations) { c in
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.sourceName)
                    if c.footnotePlain != c.sourceName { Text(c.footnotePlain).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                Spacer()
                Button("Remove Citation", systemImage: "minus.circle") { if state.perform(nil, { try $0.unlinkCitation(linkID: c.linkID) }) { changed() } }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Remove this citation. The source itself stays.")
            }
        }
    }
}

private struct TagPicker: View {
    @Environment(AppState.self) private var state
    let personID: Int
    let assigned: Set<Int>
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach((try? state.db?.allTags()) ?? []) { tag in
                Toggle(isOn: Binding(get: { assigned.contains(tag.id) }, set: { on in
                    state.perform { on ? try $0.assignTag(tag.id, to: .person, ownerID: personID) : try $0.removeTag(tag.id, from: .person, ownerID: personID) }
                })) {
                    Label { Text(tag.name) } icon: { Image(systemName: "tag.fill").foregroundStyle(DzindeTheme.hexColor(tag.colorHex)) }
                }
            }
            HStack {
                TextField("New tag", text: $newName).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if state.perform(nil, { try $0.assignTag($0.createTag(name: name, colorHex: "#266D4E"), to: .person, ownerID: personID) }) { newName = "" }
    }
}

// MARK: - Sheets

/// A titled form with Cancel and a default button, laid out like other Mac sheets.
private struct SheetForm<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let confirm: String
    var isReady = true
    /// Returns whether the sheet can close.
    let action: () -> Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title3.weight(.semibold)).padding(.horizontal, 20).padding(.top, 18)
            Form { content }.formStyle(.grouped).scrollContentBackground(.hidden)
            Divider() // long forms scroll under the buttons
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirm) { if action() { dismiss() } }.keyboardShortcut(.defaultAction).disabled(!isReady)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 500)
        .frame(maxHeight: 660)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Free-text date with a line showing how it was understood.
private struct DateField: View {
    @Environment(AppState.self) private var state
    let title: String
    var event = "" // spoken before the title, since "Date" alone could be the birth or the death
    @Binding var text: String

    var body: some View {
        TextField(title, text: $text, prompt: Text("14 Mar 1808, about 1850, 1840–1845"))
            .accessibilityLabel(event.isEmpty ? title : "\(event) \(title)")
        let read = RMDate.format(RMDate.encode(text), style: state.settings.dateFormat)
        if !text.isEmpty && !read.isEmpty && read != text { Text("Saved as \(read)").font(.callout).foregroundStyle(.secondary) }
    }
}

/// Offers places already in the tree, so one town doesn't end up spelled three ways.
private struct PlaceField: View {
    @Environment(AppState.self) private var state
    let title: String
    var event = ""
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @State private var names: [String] = []

    var body: some View {
        TextField(title, text: $text, prompt: Text("Town, county, country")).focused($isFocused)
            .accessibilityLabel(event.isEmpty ? title : "\(event) \(title)")
            .onAppear { names = ((try? state.db?.allPlaces()) ?? []).map(\.name) }
        if isFocused, text.count > 1, !names.contains(text) {
            ForEach(names.filter { $0.localizedStandardContains(text) }.prefix(4), id: \.self) { name in
                Button(name) { text = name }.buttonStyle(.borderless)
            }
        }
    }
}

public struct AddPersonSheet: View {
    @Environment(AppState.self) private var state
    let context: AddRelativeContext

    @State private var useExisting = false
    @State private var existingID = 0
    @State private var given = ""
    @State private var surname = ""
    @State private var sex: Sex = .unknown
    @State private var birthDate = ""
    @State private var birthPlace = ""
    @State private var deathDate = ""
    @State private var deathPlace = ""
    @State private var living = false
    @State private var marriageDate = ""
    @State private var marriagePlace = ""
    /// For a child: the couples they could belong to, and the one chosen. 0 is "not known", nil is not chosen yet.
    @State private var families: [FamilyDetail] = []
    @State private var familyID: Int?
    @State private var suggestedSurname = ""

    private var relativeID: Int? {
        switch context {
        case .individual: nil
        case .father(let id), .mother(let id), .spouse(let id), .child(let id, _): id
        }
    }
    private var isSpouse: Bool { if case .spouse = context { true } else { false } }

    public var body: some View {
        SheetForm(title: title, confirm: useExisting ? "Link" : "Add",
                  isReady: (!isChild || familyID != nil) && (useExisting ? existingID > 0 : !(given + surname).trimmingCharacters(in: .whitespaces).isEmpty), action: save) {
            if relativeID != nil {
                Section {
                    Picker("Person", selection: $useExisting) {
                        Text("New").tag(false)
                        Text("Already in This Tree").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if useExisting { LabeledContent("Who") { PersonPicker(prompt: "Choose…", personID: $existingID) } }
                    if !families.isEmpty {
                        Picker("Other parent", selection: $familyID) {
                            if familyID == nil { Text("Choose…").tag(Int?.none) }
                            ForEach(families) { Text($0.spouse?.name ?? "").tag(Int?.some($0.id)) }
                            Divider()
                            Text("Not known").tag(Int?.some(0))
                        }
                    }
                }
            }
            if !useExisting {
                Section {
                    TextField("Given names", text: $given)
                    TextField("Surname", text: $surname, prompt: Text("Surname at birth"))
                    Picker("Sex", selection: $sex) { ForEach(Sex.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                }
                Section("Birth") { DateField(title: "Date", event: "Birth", text: $birthDate); PlaceField(title: "Place", event: "Birth", text: $birthPlace) }
                Section("Death") {
                    Toggle("Still living", isOn: $living)
                    if !living { DateField(title: "Date", event: "Death", text: $deathDate); PlaceField(title: "Place", event: "Death", text: $deathPlace) }
                }
            }
            if isSpouse {
                Section("Marriage") { DateField(title: "Date", event: "Marriage", text: $marriageDate); PlaceField(title: "Place", event: "Marriage", text: $marriagePlace) }
            }
        }
        .onAppear(perform: prefill)
        .onChange(of: familyID) { suggestSurname() }
    }

    private var isChild: Bool { if case .child = context { true } else { false } }

    /// A child takes their father's surname unless you've typed another.
    private func suggestSurname() {
        guard isChild, surname == suggestedSurname, let id = relativeID, let parent = try? state.db?.personSummary(id) else { return }
        suggestedSurname = families.first { $0.id == familyID }?.father?.surname ?? (parent.sex == .female ? "" : parent.surname)
        surname = suggestedSurname
    }

    private var title: String {
        let name = relativeID.flatMap { id in state.peopleIndex.first { $0.id == id }?.name } ?? ""
        return switch context {
        case .individual: "Add a Person"
        case .father: "Add \(name)’s Father"
        case .mother: "Add \(name)’s Mother"
        case .spouse: "Add \(name)’s Spouse or Partner"
        case .child: "Add \(name)’s Child"
        }
    }

    private func prefill() {
        guard let id = relativeID, let relative = try? state.db?.personSummary(id) else { return }
        switch context {
        case .father: sex = .male; surname = relative.surname
        case .mother: sex = .female
        case .spouse: sex = relative.sex == .male ? .female : relative.sex == .female ? .male : .unknown
        case .child(_, let family):
            families = ((try? state.db?.spouseFamilies(for: id)) ?? []).filter { $0.spouse != nil }
            familyID = families.contains { $0.id == family } ? family : family > 0 || families.isEmpty ? 0 : families.count == 1 ? families[0].id : nil
            suggestSurname()
        case .individual: break
        }
    }

    private func save() -> Bool {
        var personID = existingID
        let name = "\(given) \(surname)".trimmingCharacters(in: .whitespaces)
        let saved = state.perform(useExisting ? "Linked." : "Added \(name).") { db in
            try db.connection.transaction { // a refused link must not leave a stray person behind
                if !useExisting {
                    personID = try db.addPerson(given: given.trimmingCharacters(in: .whitespaces), surname: surname.trimmingCharacters(in: .whitespaces), sex: sex,
                                                birthDate: birthDate, birthPlace: birthPlace, deathDate: living ? "" : deathDate, deathPlace: living ? "" : deathPlace, living: living)
                }
                switch context {
                case .individual: break
                case .father(let id): try db.linkParent(of: id, parentID: personID, asFather: true)
                case .mother(let id): try db.linkParent(of: id, parentID: personID, asFather: false)
                case .child(let id, _): try db.addChildToPerson(parentID: id, childID: personID, familyID: familyID ?? 0)
                case .spouse(let id):
                    let family = try db.linkSpouse(personID: id, spouseID: personID)
                    if !(marriageDate + marriagePlace).isEmpty {
                        try db.addFact(ownerType: .family, ownerID: family, factTypeID: 300, date: marriageDate, place: marriagePlace)
                    }
                }
            }
        }
        // Adding a relative keeps your place in the tree; a new person on their own is shown.
        if saved, relativeID == nil { state.selectPerson(personID) }
        return saved
    }
}

/// Adds a fact, or edits one together with its sources.
struct FactSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let personID: Int
    let fact: FactRecord?

    /// A person's own fact, or one shared by a couple such as a marriage.
    private struct Owner: Hashable { let isFamily: Bool; let id: Int; let name: String }

    @State private var owners: [Owner] = []
    @State private var owner: Owner?
    @State private var types: [FactTypeRecord] = []
    @State private var typeID = 0
    @State private var date = ""
    @State private var place = ""
    @State private var placeDetails = ""
    @State private var details = ""
    @State private var note = ""
    @State private var proof: ProofLevel = .none
    @State private var isPrivate = false
    @State private var citations: [CitationRecord] = []
    @State private var citing = false
    @State private var confirmDelete = false

    private var isFamily: Bool { fact.map { $0.ownerType == OwnerType.family.rawValue } ?? owner?.isFamily ?? false }
    private var type: FactTypeRecord? { types.first { $0.id == typeID } }

    var body: some View {
        SheetForm(title: fact == nil ? "Add a Fact" : "Edit \(fact!.typeName)", confirm: fact == nil ? "Add" : "Save", isReady: typeID > 0, action: save) {
            Section {
                if fact == nil, owners.count > 1 {
                    Picker("About", selection: $owner) { ForEach(owners, id: \.self) { Text($0.name).tag(Owner?.some($0)) } }
                }
                Picker("Fact", selection: $typeID) {
                    ForEach(types.filter { ($0.ownerType == 1) == isFamily }) { Text($0.name).tag($0.id) }
                }
                if type?.useValue == true || !details.isEmpty { TextField("Description", text: $details) }
                if type?.useDate != false || !date.isEmpty { DateField(title: "Date", text: $date) }
                if type?.usePlace != false || !place.isEmpty {
                    PlaceField(title: "Place", text: $place)
                    TextField("Place details", text: $placeDetails, prompt: Text("Church, cemetery, street address"))
                }
            }
            Section {
                TextField("Note", text: $note, axis: .vertical).lineLimit(2...6)
                Picker("Certainty", selection: $proof) { ForEach(ProofLevel.allCases) { Text($0.label).tag($0) } }
                Toggle("Private: leave out of exports", isOn: $isPrivate)
            }
            if let fact {
                Section("Sources") {
                    CitationList(citations: citations, changed: loadCitations)
                    Button("Cite a Source…") { citing = true }
                }
                Section {
                    Button("Delete Fact…", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("Delete this \(fact.typeName.lowercased()) fact?", isPresented: $confirmDelete) {
                            Button("Delete", role: .destructive) { if state.perform("Deleted.", { try $0.deleteFact(fact.id) }) { dismiss() } }
                        }
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: owner) { typeID = isFamily ? 300 : 26 }
        .sheet(isPresented: $citing, onDismiss: loadCitations) { CitationSheet(ownerType: .event, ownerID: fact?.id ?? 0) }
    }

    private func load() {
        types = ((try? state.db?.factTypes()) ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let fact {
            typeID = fact.typeID; date = fact.dateText; place = fact.place; placeDetails = fact.placeDetails
            details = fact.description; note = fact.note; proof = fact.proof; isPrivate = fact.isPrivate
            loadCitations()
        } else if let d = try? state.db?.personDetail(personID) {
            owners = [Owner(isFamily: false, id: personID, name: d.summary.name)]
                + d.spouses.map { Owner(isFamily: true, id: $0.id, name: "\(d.summary.name) and \($0.spouse?.name ?? "unknown partner")") }
            owner = owners.first
            typeID = 26 // Occupation
        }
    }

    private func loadCitations() {
        if let fact { citations = (try? state.db?.citationsFor(ownerType: .event, ownerID: fact.id)) ?? [] }
    }

    private func save() -> Bool {
        state.perform(fact == nil ? "Fact added." : nil) { db in
            if let fact {
                try db.updateFact(fact.id, factTypeID: typeID, date: date, place: place, placeDetails: placeDetails, description: details, note: note, isPrivate: isPrivate, proof: proof)
            } else {
                try db.addFact(ownerType: isFamily ? .family : .person, ownerID: owner?.id ?? personID, factTypeID: typeID, date: date, place: place,
                               placeDetails: placeDetails, description: details, note: note, isPrivate: isPrivate, proof: proof)
            }
        }
    }
}

private struct NameSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State var name: PersonNameRecord

    var body: some View {
        SheetForm(title: name.id == 0 ? "Add Another Name" : "Edit Name", confirm: name.id == 0 ? "Add" : "Save",
                  isReady: !(name.given + name.surname).trimmingCharacters(in: .whitespaces).isEmpty, action: save) {
            Section {
                TextField("Given names", text: $name.given)
                TextField("Surname", text: $name.surname)
                TextField("Title", text: $name.prefix, prompt: Text("Dr, Rev"))
                TextField("Suffix", text: $name.suffix, prompt: Text("Jr, III"))
                TextField("Nickname", text: $name.nickname)
            }
            Section {
                if !name.isPrimary { Picker("Kind", selection: $name.nameType) { ForEach(NameKind.allCases.filter { $0 != .standard }) { Text($0.label).tag($0) } } }
                DateField(title: "Used from", text: $name.dateText)
                Toggle("Main name", isOn: $name.isPrimary).disabled(name.isPrimary && name.id > 0 && isOnlyMain)
                if name.id > 0, !isOnlyMain {
                    Button("Delete Name", role: .destructive) { if state.perform(nil, { try $0.deleteName(name.id) }) { dismiss() } }
                }
            }
        }
    }

    /// The saved main name can't be switched off or deleted here: make another name the main one instead.
    private var isOnlyMain: Bool { state.selectedPersonDetail?.names.first { $0.id == name.id }?.isPrimary ?? false }

    private func save() -> Bool {
        state.perform { db in
            try db.saveName(nameID: name.id == 0 ? nil : name.id, ownerID: name.ownerID, given: name.given.trimmingCharacters(in: .whitespaces),
                            surname: name.surname.trimmingCharacters(in: .whitespaces), prefix: name.prefix, suffix: name.suffix, nickname: name.nickname,
                            nameType: name.nameType, dateText: name.dateText, isPrimary: name.isPrimary, isPrivate: name.isPrivate, proof: name.proof, note: name.note)
        }
    }
}

struct CitationSheet: View {
    @Environment(AppState.self) private var state
    let ownerType: OwnerType
    let ownerID: Int

    @State private var sources: [SourceRecord] = []
    @State private var sourceID = 0
    @State private var newTitle = ""
    @State private var values: [String: String] = [:]
    @State private var comments = ""

    private var fields: [SourceFieldDefinition] {
        ((try? state.db?.templateFields(sources.first { $0.id == sourceID }?.templateID ?? 0)) ?? []).filter(\.isCitationField)
    }

    var body: some View {
        SheetForm(title: "Cite a Source", confirm: "Cite", isReady: sourceID > 0 || !newTitle.trimmingCharacters(in: .whitespaces).isEmpty, action: save) {
            Section {
                Picker("Source", selection: $sourceID) {
                    Text("New Source").tag(0)
                    if !sources.isEmpty { Divider() }
                    ForEach(sources) { Text($0.name).tag($0.id) }
                }
                if sourceID == 0 { TextField("Title", text: $newTitle, prompt: Text("1880 U.S. Census, Franklin County, Ohio")) }
            }
            Section("Where in the source") {
                ForEach(fields, id: \.name) { f in
                    TextField(f.label, text: Binding(get: { values[f.name] ?? "" }, set: { values[f.name] = $0 }), prompt: Text(f.hint))
                }
                TextField("Comments", text: $comments, axis: .vertical).lineLimit(2...5)
            }
        }
        .onAppear {
            sources = (try? state.db?.allSources()) ?? []
            sourceID = sources.first?.id ?? 0
        }
    }

    private func save() -> Bool {
        let filled = values.filter { pair in !pair.value.isEmpty && fields.contains { $0.name == pair.key } }
        return state.perform("Source cited.") { db in
            try db.connection.transaction {
                let id = sourceID > 0 ? sourceID : try db.saveSource(name: newTitle.trimmingCharacters(in: .whitespaces))
                try db.addCitation(sourceID: id, ownerType: ownerType, ownerID: ownerID,
                                   citationName: fields.compactMap { filled[$0.name] }.joined(separator: ", "), fields: filled, comments: comments)
            }
        }
    }
}

/// The record of edits that a future sync will read.
public struct ChangeLogSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change Log").font(.title3.weight(.semibold))
            Text("Every edit to this tree is recorded in the file. Nothing leaves this Mac; syncing with other devices will use this log when it arrives.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List((try? state.db?.recentSyncChanges(limit: 200)) ?? []) { entry in
                HStack {
                    Text(entry.summary)
                    Spacer()
                    Text(entry.timestamp, format: .dateTime.day().month().hour().minute()).font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Copy as JSON") {
                    do {
                        guard let json = try state.db?.exportSyncDeltaJSON() else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(json, forType: .string)
                        state.notify("Copied.")
                    } catch { state.notify(error.localizedDescription, isError: true) }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 460)
    }
}
