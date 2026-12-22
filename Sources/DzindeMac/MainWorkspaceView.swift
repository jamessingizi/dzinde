import SwiftUI
import AppKit
import DzindeCore

public struct MainWorkspaceView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if state.db == nil {
                WelcomeLauncherView()
            } else {
                workspaceShell
            }

            if state.showCommandPalette {
                CommandPaletteOverlay()
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .zIndex(50)
            }

            if let busy = state.busyMessage {
                ProgressView(busy)
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black.opacity(0.12))
                    .zIndex(60)
            }

            if let toast = state.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: state.toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(state.toastIsError ? DzindeTheme.crimson : DzindeTheme.rootAccent)
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DzindeTheme.inkPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DzindeTheme.hairline, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.14), radius: 14, x: 0, y: 6)
                .padding(20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(80)
            }
        }
        .tint(DzindeTheme.rootAccent)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.showCommandPalette)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.toastMessage)
        .sheet(item: Bindable(state).addRelativeSheet) { context in
            AddPersonSheet(context: context)
        }
        .sheet(isPresented: Bindable(state).showSyncSheet) {
            ChangeLogSheet()
        }
        .sheet(item: Bindable(state).editingFact) { fact in
            FactSheet(personID: state.selectedPersonID, fact: fact)
        }
        .sheet(isPresented: Binding(
            get: { state.addingFactForPersonID != nil },
            set: { if !$0 { state.addingFactForPersonID = nil } }
        )) {
            if let pid = state.addingFactForPersonID {
                FactSheet(personID: pid, fact: nil)
            }
        }
    }

    @ViewBuilder
    private var workspaceShell: some View {
        @Bindable var s = state
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 205, ideal: 224, max: 260)
        } detail: {
            // Not `.inspector`: it slides shut when a section has no inspector, and moving on before that ends crashes AppKit
            // ("no common ancestor", macOS 27). A plain split pane just comes and goes.
            HSplitView {
                detailContent
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    .background(DzindeTheme.canvas)
                    .layoutPriority(1)
                if state.inspectorVisible && state.selectedSection.showsPersonInspector {
                    PersonInspectorView()
                        .frame(minWidth: 310, maxWidth: 376, maxHeight: .infinity)
                }
            }
        }
        .navigationTitle(windowTitle)
        .navigationSubtitle(((state.db?.fileName ?? "") as NSString).deletingPathExtension)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("Back", systemImage: "chevron.left") { state.goBack() }
                    .disabled(!state.canGoBack).help("Previous person (⌘[)")
                Button("Forward", systemImage: "chevron.right") { state.goForward() }
                    .disabled(!state.canGoForward).help("Next person (⌘])")
            }

            if state.selectedSection == .tree {
                ToolbarItem(placement: .principal) {
                    Picker("Tree View", selection: $s.treeMode) {
                        ForEach(TreeViewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if !state.selectedSection.hasSearchField {
                    Button("Find", systemImage: "magnifyingglass") { state.showCommandPalette = true }
                        .help("Find a person or command (⌘K)")
                }

                if state.selectedSection.showsPersonInspector {
                    Menu("Add", systemImage: "plus") {
                        Button("Person…") { state.addRelativeSheet = .individual }
                        if state.selectedPersonID > 0 {
                            Section("For \(state.selectedPersonDetail?.summary.name ?? "Selected Person")") {
                                Button("Father…") { state.addRelativeSheet = .father(of: state.selectedPersonID) }
                                Button("Mother…") { state.addRelativeSheet = .mother(of: state.selectedPersonID) }
                                Button("Spouse…") { state.addRelativeSheet = .spouse(of: state.selectedPersonID) }
                                Button("Child…") { state.addRelativeSheet = .child(of: state.selectedPersonID, familyID: 0) }
                                Button("Fact…") { state.addingFactForPersonID = state.selectedPersonID }
                            }
                        }
                    }
                    .help("Add a person, relative or fact")

                    Button("Inspector", systemImage: "sidebar.right") { state.inspectorVisible.toggle() }
                        .help("Show or hide details of the selected person (⌥⌘I)")
                }
            }
        }
    }

    private var windowTitle: String {
        if state.selectedSection == .tree, let name = state.selectedPersonDetail?.summary.name, !name.isEmpty {
            return name
        }
        return state.selectedSection.rawValue
    }

    private var sidebar: some View {
        @Bindable var s = state
        return List(selection: $s.selectedSection) {
            Section("Family") {
                sidebarRow(.home)
                sidebarRow(.tree)
                sidebarRow(.people, count: state.dashboard?.stats.people)
                sidebarRow(.timeline)
                sidebarRow(.places)
            }
            Section("Records") {
                sidebarRow(.sources)
                sidebarRow(.media)
                sidebarRow(.notesTags)
                sidebarRow(.tasks, count: state.dashboard?.stats.openTasks)
            }
            Section("Work") {
                sidebarRow(.search)
                sidebarRow(.tools)
                sidebarRow(.publish)
            }
        }
        .listStyle(.sidebar)
        .onChange(of: state.selectedSection) { state.commitPendingEdit() }
    }

    private func sidebarRow(_ section: SidebarSection, count: Int? = nil) -> some View {
        Label(section.rawValue, systemImage: section.symbol).badge(count ?? 0).tag(section)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch state.selectedSection {
        case .home:
            HomeDashboardView()
        case .tree:
            TreeWorkspaceView()
        case .people:
            PeopleDirectoryView()
        case .timeline:
            LifespanTimelineView()
        case .places:
            PlacesAndMapView()
        case .sources:
            SourcesArchiveView()
        case .media:
            MediaGalleryView()
        case .notesTags:
            NotesAndTagsView()
        case .tasks:
            TasksWorkspaceView()
        case .search:
            SearchStudioView()
        case .tools:
            ToolsWorkbenchView()
        case .publish:
            ReportsPublishView()
        }
    }
}

// MARK: - Welcome Launcher (When no file is open)

public struct WelcomeLauncherView: View {
    @Environment(AppState.self) private var state

    public init() {}

    public var body: some View {
        let recents = state.recentFiles.filter(\.exists)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 16) {
                    appEmblem
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dzinde").font(DzindeTheme.editorialTitle(34))
                        Text("“Main root” in Shona").foregroundStyle(.secondary)
                    }
                }
                Text("Build your family tree, keep the evidence behind every fact, and bring in work from RootsMagic or Gramps. It all stays on this Mac.")
                    .font(.title3).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 10) {
                    welcomeActionRow(icon: "leaf", title: "Start a New Tree…", subtitle: "Begin with yourself, a parent or a grandparent", isPrimary: true) { state.presentNewFilePanel() }
                    welcomeActionRow(icon: "square.and.arrow.down", title: "Import from Another App…", subtitle: "A GEDCOM (.ged) or Gramps (.gramps, .gpkg) file", isPrimary: false) { state.presentImportPanel() }
                    welcomeActionRow(icon: "folder", title: "Open a Tree…", subtitle: "A Dzinde or RootsMagic file, or a RootsMagic backup", isPrimary: false) { state.presentOpenPanel() }
                    welcomeActionRow(icon: "tree", title: "Look Around a Sample Tree", subtitle: "Six generations of the Hartwell family", isPrimary: false) { state.openSampleHartwell() }
                }
            }
            .frame(width: 460)
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DzindeTheme.canvas)

            if !recents.isEmpty {
                Divider()
                List {
                    Section("Recent") {
                        ForEach(recents) { item in
                            Button { state.openDatabase(at: item.path) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text((item.name as NSString).deletingPathExtension).lineLimit(1)
                                    Text((item.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } }
                        }
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 300)
            }
        }
    }

    private var appEmblem: some View {
        Group {
            if let url = appResource("icon", "png"),
               let img = NSImage(contentsOf: url) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(DzindeTheme.rootAccent)
                    Image(systemName: "tree")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 3)
    }

    private func welcomeActionRow(icon: String, title: String, subtitle: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isPrimary ? DzindeTheme.rootAccentInk : DzindeTheme.rootAccent)
                    .frame(width: 36, height: 36)
                    .background(
                        isPrimary ? DzindeTheme.rootAccent : DzindeTheme.rootAccentSoft,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DzindeTheme.inkPrimary)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(DzindeTheme.inkSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DzindeTheme.inkTertiary)
            }
            .padding(12)
            .background(DzindeTheme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isPrimary ? DzindeTheme.rootAccent.opacity(0.45) : DzindeTheme.hairline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.03), radius: 4, x: 0, y: 1)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Command & Person Jump Palette (⌘K)

public struct CommandPaletteOverlay: View {
    @Environment(AppState.self) private var state
    @State private var query: String = ""
    @FocusState private var isFocused: Bool

    private struct PaletteCommand: Identifiable {
        var id: String { title }
        let title: String
        let symbol: String
        var shortcut = ""
        let run: @MainActor () -> Void
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { state.showCommandPalette = false }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(DzindeTheme.rootAccent)
                    TextField("Person or command", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .focused($isFocused)
                        .onSubmit { runFirstMatch() }
                    Button {
                        state.showCommandPalette = false
                    } label: {
                        Text("Esc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DzindeTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        let peopleMatches = matchingPeople
                        if !peopleMatches.isEmpty {
                            Text("People")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DzindeTheme.inkTertiary)
                                .padding(.horizontal, 12)
                                .padding(.top, 8)
                            ForEach(peopleMatches) { person in
                                Button {
                                    state.selectPerson(person.id, openTree: true)
                                    state.showCommandPalette = false
                                } label: {
                                    HStack(spacing: 10) {
                                        PersonAvatar(person: person, size: 26)
                                        Text(person.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(DzindeTheme.inkPrimary)
                                        Spacer()
                                        Text(person.lifespanText)
                                            .font(.system(size: 11.5).monospacedDigit())
                                            .foregroundStyle(DzindeTheme.inkSecondary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        let cmdMatches = matchingCommands
                        if !cmdMatches.isEmpty {
                            Text("Commands")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DzindeTheme.inkTertiary)
                                .padding(.horizontal, 12)
                                .padding(.top, 10)
                            ForEach(cmdMatches) { cmd in
                                Button {
                                    state.showCommandPalette = false
                                    cmd.run()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: cmd.symbol)
                                            .foregroundStyle(DzindeTheme.rootAccent)
                                            .frame(width: 22)
                                        Text(cmd.title)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(DzindeTheme.inkPrimary)
                                        Spacer()
                                        if !cmd.shortcut.isEmpty {
                                            Text(cmd.shortcut)
                                                .font(.system(size: 11, design: .rounded))
                                                .foregroundStyle(DzindeTheme.inkTertiary)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.bottom, 10)
                }
                .frame(maxHeight: 380)
            }
            .frame(width: 560)
            .background(DzindeTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DzindeTheme.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 28, x: 0, y: 12)
            .onExitCommand { state.showCommandPalette = false }
            .onAppear { isFocused = true }
        }
    }

    private var matchingPeople: [PersonSummary] {
        Array(state.people(matching: query).prefix(query.isEmpty ? 5 : 8))
    }

    private var allCommands: [PaletteCommand] {
        var list = [PaletteCommand(title: "Add Person…", symbol: "person.badge.plus", shortcut: "⇧⌘N") { state.addRelativeSheet = .individual }]
        list += TreeViewMode.allCases.enumerated().map { index, mode in
            PaletteCommand(title: mode.rawValue, symbol: mode.symbol, shortcut: "⌘\(index + 1)") { state.selectedSection = .tree; state.treeMode = mode }
        }
        list += SidebarSection.allCases.filter { $0 != .tree }.map { section in
            PaletteCommand(title: section.rawValue, symbol: section.symbol) { state.selectedSection = section }
        }
        list += [
            PaletteCommand(title: "Import…", symbol: "square.and.arrow.down", shortcut: "⇧⌘I") { state.presentImportPanel() },
            PaletteCommand(title: "Export GEDCOM…", symbol: "square.and.arrow.up") { state.presentExportGEDCOMPanel() },
            PaletteCommand(title: "Export Gramps…", symbol: "square.and.arrow.up") { state.presentExportGrampsPanel(withMedia: false) },
            PaletteCommand(title: "Back Up…", symbol: "externaldrive") { state.presentBackupPanel() }
        ]
        return list
    }

    private var matchingCommands: [PaletteCommand] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return allCommands }
        return allCommands.filter { $0.title.lowercased().contains(q) }
    }

    private func runFirstMatch() {
        if let p = matchingPeople.first {
            state.selectPerson(p.id, openTree: true)
            state.showCommandPalette = false
        } else if let c = matchingCommands.first {
            state.showCommandPalette = false
            c.run()
        }
    }
}
