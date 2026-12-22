import SwiftUI
import AppKit
import DzindeCore

// MARK: - Autosave

/// Mac editors save as you go. Typing is saved when you move to another record, section or file.
private struct AutosaveModifier<Draft: Equatable>: ViewModifier {
    @Environment(AppState.self) private var state
    let draft: Draft
    let saved: Draft
    let save: (Draft) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: draft) { _, new in
                // The closure keeps `new`, not the @State, which is gone once the view is removed.
                state.setPendingEdit(new == saved ? nil : { save(new) })
            }
            .onDisappear { state.commitPendingEdit() }
    }
}

extension View {
    func autosave<Draft: Equatable>(_ draft: Draft, saved: Draft, save: @escaping (Draft) -> Void) -> some View {
        modifier(AutosaveModifier(draft: draft, saved: saved, save: save))
    }

    /// Standard look of the record editors beside a list.
    func recordForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(DzindeTheme.canvas)
    }
}

// MARK: - List with detail

/// A record list beside its editor: the layout shared by sources, notes, tags, tasks and places.
struct ListDetailLayout<ListPane: View, Detail: View>: View {
    @ViewBuilder let list: ListPane
    @ViewBuilder let detail: Detail

    var body: some View {
        HSplitView {
            list
                .scrollContentBackground(.hidden)
                .background(DzindeTheme.surface) // the system list colour picks up the wallpaper and clashes with ours
                .frame(minWidth: 220, idealWidth: 280, maxWidth: 340, maxHeight: .infinity)
            detail
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                .background(DzindeTheme.canvas)
        }
    }
}

// MARK: - Background loading

/// Loads slow results off the main thread and reloads when `id` changes.
struct LoadedView<Value: Sendable, Content: View>: View {
    @Environment(AppState.self) private var state
    let id: AnyHashable
    let message: String
    let load: @Sendable (GenealogyDatabase) throws -> Value
    @ViewBuilder let content: (Value) -> Content

    @State private var result: Result<Value, Error>?

    var body: some View {
        Group {
            switch result {
            case .success(let value): content(value)
            case .failure(let error):
                ContentUnavailableView("Couldn't finish", systemImage: "exclamationmark.triangle", description: Text(error.localizedDescription))
            case nil:
                ProgressView(message).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: id) {
            guard let db = state.db else { return }
            let load = load
            let loaded = await Task.detached(priority: .userInitiated) { Result { try load(db) } }.value
            if !Task.isCancelled { result = loaded }
        }
    }
}

// MARK: - Choosing a person

struct PersonRow: View {
    let person: PersonSummary
    var detail: String?

    var body: some View {
        HStack(spacing: 10) {
            PersonAvatar(person: person, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(person.name.isEmpty ? "(Unnamed)" : person.name).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(person.lifespanText).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Button that names the chosen person and opens a searchable list to change them.
struct PersonPicker: View {
    @Environment(AppState.self) private var state
    let prompt: String
    @Binding var personID: Int
    @State private var isPresented = false
    @State private var query = ""

    var body: some View {
        Button {
            query = ""
            isPresented = true
        } label: {
            if let person = state.peopleIndex.first(where: { $0.id == personID }) {
                Text("\(person.name) \(Text(person.lifespanText).foregroundStyle(.secondary))").lineLimit(1)
            } else {
                Text(prompt).foregroundStyle(.secondary)
            }
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                TextField("Name or birth year", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding(10)
                    .onSubmit { if let first = state.people(matching: query).first { choose(first.id) } }
                Divider()
                // ponytail: shows the first 200 matches; typing narrows it, so no paging.
                List(state.people(matching: query).prefix(200)) { person in
                    Button { choose(person.id) } label: { PersonRow(person: person) }.buttonStyle(.plain)
                }
                .overlay {
                    if state.people(matching: query).isEmpty { ContentUnavailableView.search(text: query) }
                }
            }
            .frame(width: 340, height: 340)
        }
    }

    private func choose(_ id: Int) {
        personID = id
        isPresented = false
    }
}

extension AppState {
    /// Every word must match the name, a birth or death year, or the record number.
    func people(matching query: String) -> [PersonSummary] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return peopleIndex }
        return peopleIndex.filter { p in
            words.allSatisfy { w in
                p.name.localizedStandardContains(w) || "\(p.birthYear)" == w || "\(p.deathYear)" == w || "\(p.id)" == w
            }
        }
    }
}

extension Color {
    var hexString: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#266D4E" }
        func part(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", part(c.redComponent), part(c.greenComponent), part(c.blueComponent))
    }
}
