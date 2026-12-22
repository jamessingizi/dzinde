import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DzindeCore

/// Inside Dzinde.app resources sit in Contents/Resources; `swift run` keeps them in the package's bundle.
func appResource(_ name: String, _ ext: String) -> URL? {
    Bundle.main.url(forResource: name, withExtension: ext) ?? Bundle.module.url(forResource: name, withExtension: ext)
}

public enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case home = "Home"
    case tree = "Family Tree"
    case people = "People"
    case timeline = "Timeline"
    case places = "Places"
    case sources = "Sources"
    case media = "Media"
    case notesTags = "Notes & Tags"
    case tasks = "Tasks"
    case search = "Search"
    case tools = "Tools"
    case publish = "Reports"

    public var id: String { rawValue }

    /// These have a search field in the toolbar already.
    var hasSearchField: Bool { [.people, .places, .sources, .media, .notesTags, .search].contains(self) }

    /// Sections about people get the trailing person inspector; the others bring their own editor.
    public var showsPersonInspector: Bool {
        switch self {
        case .tree, .people, .timeline: return true
        default: return false
        }
    }

    public var symbol: String {
        switch self {
        case .home: return "house"
        case .tree: return "point.3.connected.trianglepath.dotted"
        case .people: return "person.2"
        case .timeline: return "chart.bar.xaxis"
        case .places: return "map"
        case .sources: return "books.vertical"
        case .media: return "photo.on.rectangle.angled"
        case .notesTags: return "tag"
        case .tasks: return "checklist"
        case .search: return "magnifyingglass"
        case .tools: return "wrench.and.screwdriver"
        case .publish: return "doc.richtext"
        }
    }
}

public enum TreeViewMode: String, CaseIterable, Identifiable, Hashable {
    case pedigree = "Pedigree"
    case family = "Family"
    case fan = "Fan Chart"
    case descendants = "Descendants"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .pedigree: return "arrow.triangle.branch"
        case .family: return "person.3"
        case .fan: return "circle.grid.cross"
        case .descendants: return "list.bullet.indent"
        }
    }
}

public enum InspectorTab: String, CaseIterable, Identifiable {
    case story = "Story"
    case facts = "Facts"
    case evidence = "Evidence"
    case more = "More"

    public var id: String { rawValue }
}

public enum AddRelativeContext: Identifiable {
    case individual
    case father(of: Int)
    case mother(of: Int)
    case spouse(of: Int)
    case child(of: Int, familyID: Int)

    public var id: String {
        switch self {
        case .individual: return "individual"
        case .father(let p): return "father-\(p)"
        case .mother(let p): return "mother-\(p)"
        case .spouse(let p): return "spouse-\(p)"
        case .child(let p, let f): return "child-\(p)-\(f)"
        }
    }

    public var title: String {
        switch self {
        case .individual: return "Add Person"
        case .father: return "Add Father"
        case .mother: return "Add Mother"
        case .spouse: return "Add Spouse or Partner"
        case .child: return "Add Child"
        }
    }
}

public struct RecentFileItem: Identifiable, Codable, Hashable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let lastOpened: Date
    public var exists: Bool { FileManager.default.fileExists(atPath: path) }
}

@Observable
@MainActor
public final class AppState {
    public var db: GenealogyDatabase?
    public var settings: DzindeSettings = DzindeSettings()
    public var selectedSection: SidebarSection = .tree
    public var treeMode: TreeViewMode = .pedigree
    public var pedigreeGenerations: Int = 4
    public var descendantGenerations: Int = 4

    public var selectedPersonID: Int = 0
    public var selectedPersonDetail: PersonDetail?
    public var inspectorVisible: Bool = true
    public var inspectorTab: InspectorTab = .story

    // Navigation history stack
    public var history: [Int] = []
    public var historyIndex: Int = -1
    public var canGoBack: Bool { historyIndex > 0 }
    public var canGoForward: Bool { historyIndex >= 0 && historyIndex < history.count - 1 }

    // Cached datasets refreshed on mutation
    public var revision: Int = 0
    public var peopleIndex: [PersonSummary] = []
    public var dashboard: HomeDashboardData?
    public var pedigreeData: PedigreeData?
    public var descendantTree: DescendantNode?
    public var globalSearchQuery: String = ""

    // Sheets & overlays
    public var showCommandPalette: Bool = false
    public var addRelativeSheet: AddRelativeContext?
    public var showSyncSheet: Bool = false
    public var editingFact: FactRecord?
    public var addingFactForPersonID: Int?
    public var toastMessage: String?
    public var toastIsError: Bool = false
    public var recentFiles: [RecentFileItem] = []

    /// Record a list should select when it appears (set by Search).
    public var revealID: Int?
    /// Shown over the window while a long import runs.
    public var busyMessage: String?
    /// Set by the report preview while something printable is on screen.
    public var printReport: (@MainActor () -> Void)?

    /// "system", "light" or "dark". An app preference, so it doesn't change with the open file.
    public var appearance: String = UserDefaults.standard.string(forKey: "dzinde.appearance") ?? "system" {
        didSet { UserDefaults.standard.set(appearance, forKey: "dzinde.appearance"); applyAppearance() }
    }

    @ObservationIgnored private var pendingEdit: (() -> Void)?
    /// The window's, so Edit › Undo covers typing and tree edits in one history. Set by the main view.
    @ObservationIgnored public weak var undoManager: UndoManager?
    /// How far the database's undo log and change log had got at the last Undo step.
    @ObservationIgnored private var undoMark = 0
    @ObservationIgnored private var changeMark = 0
    @ObservationIgnored private let remembersRecents: Bool
    private let recentsKey = "dzinde.macos.recentFiles"

    public init(remembersRecents: Bool = true) {
        self.remembersRecents = remembersRecents
        if remembersRecents { loadRecents() }
    }

    /// Set on the whole app, not with preferredColorScheme: AppKit draws menu buttons for the app's appearance, so a
    /// light window in a dark app had white text on white. Menus, alerts and file panels follow it too.
    public func applyAppearance() {
        NSApp.appearance = switch appearance {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }

    public var defaultDataDirectory: URL {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Dzinde", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    // MARK: - Toast Feedback

    public func notify(_ message: String, isError: Bool = false) {
        toastMessage = message
        toastIsError = isError
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.2))
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }

    // MARK: - Editing

    /// Runs one edit, then refreshes every view. Failures are always shown, never swallowed.
    @discardableResult
    public func perform(_ success: String? = nil, _ edit: (GenealogyDatabase) throws -> Void) -> Bool {
        guard let db else { return false }
        do {
            try edit(db)
            reloadAll()
            if let success { notify(success) }
            return true
        } catch {
            reloadAll()
            notify(error.localizedDescription, isError: true)
            return false
        }
    }

    /// Editors register unsaved typing here so changing selection, section or file can't lose it.
    public func setPendingEdit(_ save: (() -> Void)?) { pendingEdit = save }

    public func commitPendingEdit() {
        let save = pendingEdit
        pendingEdit = nil
        save?()
    }

    // MARK: - Undo

    /// Everything written since the last step becomes one Undo, named for what changed. Every edit ends in `reloadAll`,
    /// which calls this, so no edit can be missed.
    public func recordUndoStep(named name: String? = nil) {
        guard let db, let end = try? db.undoPosition(), end > undoMark else { return }
        let changes = (try? db.undoName(sinceChange: changeMark)) ?? (name: "", end: changeMark)
        registerRevert((undoMark, end), name: name ?? changes.name)
        (undoMark, changeMark) = (end, changes.end)
    }

    private func registerRevert(_ range: (after: Int, through: Int), name: String) {
        guard let undoManager, let path = db?.path else { return }
        undoManager.registerUndo(withTarget: self) { state in
            guard state.db?.path == path else { return } // another tree is open now
            state.revert(range, name: name)
        }
        undoManager.setActionName(name)
    }

    /// Undo and Redo are the same move: reverse a range. Registering its reversal while undoing makes it the Redo.
    private func revert(_ range: (after: Int, through: Int), name: String) {
        guard let db else { return }
        setPendingEdit(nil) // typing being undone mustn't be saved back over the restored record
        do {
            let reversal = try db.revertEdits(after: range.after, through: range.through)
            (undoMark, changeMark) = (try db.undoPosition(), try db.latestChange())
            registerRevert(reversal, name: name)
        } catch {
            undoManager?.removeAllActions()
            notify("Couldn't undo that. \(error.localizedDescription)", isError: true)
        }
        reloadAll()
    }

    /// For changes that move rows around without editing them, such as compacting the file.
    public func forgetUndoHistory() {
        undoManager?.removeAllActions()
        try? db?.clearUndo()
        (undoMark, changeMark) = ((try? db?.undoPosition()) ?? 0, (try? db?.latestChange()) ?? 0)
    }

    // MARK: - File Lifecycle

    private func loadRecents() {
        guard let data = UserDefaults.standard.data(forKey: recentsKey),
              let decoded = try? JSONDecoder().decode([RecentFileItem].self, from: data) else { return }
        recentFiles = decoded.filter(\.exists)
    }

    private func recordRecent(_ path: String) {
        guard remembersRecents else { return }
        let url = URL(fileURLWithPath: path)
        var list = recentFiles.filter { $0.path != path && $0.exists }
        list.insert(RecentFileItem(path: path, name: url.lastPathComponent, lastOpened: Date()), at: 0)
        recentFiles = Array(list.prefix(10))
        if let data = try? JSONEncoder().encode(recentFiles) {
            UserDefaults.standard.set(data, forKey: recentsKey)
        }
    }

    /// Switches to an already opened tree. The previous one closes only now, so a failed open leaves it usable.
    private func adopt(_ next: GenealogyDatabase, section: SidebarSection, focus: Int? = nil) throws {
        let nextSettings = try next.settings()
        commitPendingEdit()
        db?.close()
        db = next
        settings = nextSettings
        undoManager?.removeAllActions()
        do {
            try next.enableUndo()
            (undoMark, changeMark) = (try next.undoPosition(), try next.latestChange())
        } catch {
            notify("Edit › Undo won't work for this file. \(error.localizedDescription)", isError: true)
        }
        recordRecent(next.path)
        history = []
        historyIndex = -1
        selectedPersonID = 0
        selectedSection = section
        reloadAll(pickDefaultPerson: focus == nil)
        if let focus { selectPerson(focus) }
    }

    public func openDatabase(at path: String, initialSection: SidebarSection = .tree) {
        if let db, GenealogyDatabase.isSameFile(db.path, path) { return }
        do {
            try adopt(try GenealogyDatabase.open(at: path), section: initialSection)
        } catch {
            notify("Couldn't open \(URL(fileURLWithPath: path).lastPathComponent). \(error.localizedDescription)", isError: true)
        }
    }

    /// Finder, Dock and drag-and-drop all arrive here.
    public func openFile(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "ged", "gedcom", "gramps", "gpkg": importArchive(from: url, intoOpenTree: false)
        case "rmbackup": restoreBackup(from: url)
        default: openDatabase(at: url.path)
        }
    }

    public func clearRecents() {
        recentFiles = []
        UserDefaults.standard.removeObject(forKey: recentsKey)
    }

    /// `url` comes from a save panel, which has already asked about replacing. An existing file goes to the Trash.
    public func createNewDatabase(at url: URL) {
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                if let db, GenealogyDatabase.isSameFile(db.path, url.path) {
                    throw DzindeError.invalidOperation("That tree is open now. Choose a different name for the new one.")
                }
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
            try adopt(try GenealogyDatabase.create(at: url.path), section: .home)
        } catch {
            notify(error.localizedDescription, isError: true)
        }
    }

    public func closeDatabase() {
        commitPendingEdit()
        undoManager?.removeAllActions()
        db?.close()
        db = nil
        selectedPersonID = 0
        selectedPersonDetail = nil
        peopleIndex = []
        dashboard = nil
        pedigreeData = nil
        descendantTree = nil
    }

    /// Opens your copy of the sample if there is one, so edits made while exploring are kept.
    public func openSampleHartwell(at destination: URL? = nil, initialSection: SidebarSection = .tree) {
        let target = destination ?? defaultDataDirectory.appendingPathComponent("Hartwell Family Sample.rmtree")
        if FileManager.default.fileExists(atPath: target.path) {
            openDatabase(at: target.path, initialSection: initialSection)
            return
        }
        guard let bundled = appResource("hartwell", "ged") else {
            notify("The sample tree is missing from this copy of Dzinde.", isError: true)
            return
        }
        do {
            let created = try GenealogyDatabase.create(at: target.path)
            _ = try GEDCOMCodec.importFile(at: bundled, into: created)
            let people = try created.allPeople()
            if let thomas = people.first(where: { $0.given.contains("Thomas") && $0.surname == "Hartwell" }) {
                _ = try AnalysisTools.setRelationships(in: created, rootID: thomas.id)
                let immigrant = try created.createTag(name: "Immigrant ancestor", colorHex: "#266D4E", description: "Crossed the Atlantic in the 1830s")
                try created.assignTag(immigrant, to: .person, ownerID: thomas.id)
                try created.saveTask(
                    name: "Find Thomas Hartwell on an 1834 Liverpool passenger list",
                    kind: .researchLog,
                    priority: 2,
                    details: "Check New York arrivals between April and September 1834.",
                    linkToOwner: (.person, thomas.id)
                )
            }
            // Start on someone with both ancestors and children, so the tree has shape in every direction.
            try adopt(created, section: initialSection, focus: people.first(where: { $0.birthYear >= 1860 })?.id ?? people.first?.id)
        } catch {
            notify(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Native macOS File Dialogs

    public func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Family Tree"
        panel.message = "Choose a family tree (.rmtree) or a RootsMagic backup (.rmbackup)."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["rmtree", "rmbackup"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            openFile(url)
        }
    }

    public func presentNewFilePanel() {
        let panel = NSSavePanel()
        panel.title = "Create New Family Tree"
        panel.nameFieldStringValue = "My Family.rmtree"
        panel.directoryURL = defaultDataDirectory
        panel.allowedContentTypes = [UTType(filenameExtension: "rmtree") ?? .data]
        if panel.runModal() == .OK, let url = panel.url {
            createNewDatabase(at: url)
        }
    }

    public func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import"
        panel.message = "Choose a GEDCOM (.ged) or Gramps (.gramps, .gpkg) file."
        panel.prompt = "Import"
        panel.allowedContentTypes = ["ged", "gedcom", "gramps", "gpkg"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard let db else { return importArchive(from: url, intoOpenTree: false) }
        let alert = NSAlert()
        alert.messageText = "Import “\(url.lastPathComponent)” into a new tree?"
        alert.informativeText = "You can also add its people to “\(db.fileName)”. They are added beside the people already there, not merged with them."
        alert.addButton(withTitle: "New Tree")
        alert.addButton(withTitle: "Add to Open Tree")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: importArchive(from: url, intoOpenTree: false)
        case .alertSecondButtonReturn: importArchive(from: url, intoOpenTree: true)
        default: break
        }
    }

    public func importArchive(from url: URL, intoOpenTree: Bool) {
        commitPendingEdit()
        guard busyMessage == nil else { return }
        let openTree = intoOpenTree ? db : nil
        let target = unusedURL(for: url.deletingPathExtension().lastPathComponent)
        busyMessage = "Importing \(url.lastPathComponent)…"
        Task {
            defer { busyMessage = nil }
            do {
                let (tree, report) = try await Task.detached(priority: .userInitiated) { () throws -> (GenealogyDatabase, ImportReport) in
                    let tree = try openTree ?? GenealogyDatabase.create(at: target.path)
                    do {
                        let isGramps = ["gramps", "gpkg"].contains(url.pathExtension.lowercased())
                        return (tree, try isGramps ? GrampsCodec.importFile(at: url, into: tree) : GEDCOMCodec.importFile(at: url, into: tree))
                    } catch {
                        if openTree == nil { // don't leave a half-made file behind
                            tree.close()
                            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: target.path + suffix) }
                        }
                        throw error
                    }
                }.value
                if openTree == nil { try adopt(tree, section: .tree) } else { recordUndoStep(named: "Import"); reloadAll() }
                busyMessage = nil // before the alert below, which waits for a click
                notify("Imported \(report.people) people, \(report.families) families and \(report.events) events.")
                showImportWarnings(report.warnings, fileName: url.lastPathComponent)
            } catch {
                notify("Nothing was imported. \(error.localizedDescription)", isError: true)
            }
        }
    }

    /// A RootsMagic backup becomes a new tree beside the others, as an import does, so it never replaces one.
    public func restoreBackup(from url: URL) {
        commitPendingEdit()
        guard busyMessage == nil else { return }
        let target = unusedURL(for: url.deletingPathExtension().lastPathComponent)
        busyMessage = "Restoring \(url.lastPathComponent)…"
        Task {
            defer { busyMessage = nil }
            do {
                let warnings = try await Task.detached(priority: .userInitiated) { try RMBackup.restore(url, to: target) }.value
                try adopt(try GenealogyDatabase.open(at: target.path), section: .tree)
                busyMessage = nil // before the alert below, which waits for a click
                notify("Restored the backup as \(target.lastPathComponent).")
                showImportWarnings(warnings, fileName: url.lastPathComponent)
            } catch {
                notify("Nothing was restored. \(error.localizedDescription)", isError: true)
            }
        }
    }

    private func showImportWarnings(_ warnings: [String], fileName: String) {
        guard !warnings.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Some details in “\(fileName)” weren't imported"
        alert.informativeText = warnings.prefix(12).joined(separator: "\n")
            + (warnings.count > 12 ? "\n…and \(warnings.count - 12) more." : "")
        alert.runModal()
    }

    /// "Smith.rmtree", or "Smith 2.rmtree" when that name is taken. Imports never replace a tree.
    private func unusedURL(for name: String) -> URL {
        let folder = defaultDataDirectory
        var candidate = folder.appendingPathComponent("\(name).rmtree")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(name) \(n).rmtree")
            n += 1
        }
        return candidate
    }

    /// Asks where to save, then writes the file in the background. `write` returns a sentence to add when something was left out.
    private func export(_ title: String, as fileExtension: String, options: NSView? = nil, write: @escaping @Sendable (GenealogyDatabase, URL) throws -> String?) {
        commitPendingEdit()
        guard let db, busyMessage == nil else { return }
        let panel = NSSavePanel()
        panel.title = title
        panel.prompt = "Export"
        panel.allowedContentTypes = [UTType(filenameExtension: fileExtension) ?? .data]
        panel.nameFieldStringValue = URL(fileURLWithPath: db.path).deletingPathExtension().lastPathComponent + "." + fileExtension
        panel.directoryURL = URL(fileURLWithPath: db.path).deletingLastPathComponent()
        panel.accessoryView = options
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busyMessage = "Exporting \(url.lastPathComponent)…"
        Task {
            defer { busyMessage = nil }
            do {
                let leftOut = try await Task.detached(priority: .userInitiated) { try write(db, url) }.value
                notify(["Exported \(url.lastPathComponent).", leftOut].compactMap { $0 }.joined(separator: " "), isError: leftOut != nil)
            } catch {
                notify("Couldn't export \(url.lastPathComponent). \(error.localizedDescription)", isError: true)
            }
        }
    }

    public func presentExportGEDCOMPanel() {
        let choices = GEDCOMChoices()
        let view = NSHostingView(rootView: GEDCOMChoicesView(choices: choices))
        view.frame.size = view.fittingSize
        export("Export GEDCOM", as: "ged", options: view) { db, url in
            let options = choices.snapshot
            try GEDCOMCodec.export(from: db, options: options).write(to: url, atomically: true, encoding: .utf8)
            return nil
        }
    }

    public func presentExportGrampsPanel(withMedia: Bool) {
        var includingOutside = false
        if withMedia, let db, let files = try? GrampsCodec.outsideFiles(in: db), !files.isEmpty {
            guard let answer = askAboutSharing(files) else { return }
            includingOutside = answer
        }
        export("Export for Gramps", as: withMedia ? "gpkg" : "gramps") { [includingOutside] db, url in
            let result = try GrampsCodec.exportFile(from: db, to: url, includingOutside: includingOutside)
            func sentence(_ names: [String], _ reason: String) -> String? {
                names.isEmpty ? nil : "\(names.count) file\(names.count == 1 ? "" : "s") \(reason): \(names.prefix(3).joined(separator: ", "))\(names.count > 3 ? "…" : ".")"
            }
            let notes = [sentence(result.missing, "couldn't be found"), sentence(result.leftOut, "left out")].compactMap { $0 }
            return notes.isEmpty ? nil : notes.joined(separator: " ")
        }
    }

    /// Lists every file by its real path, because an imported tree can point at files that aren't photos. Nil means cancel.
    private func askAboutSharing(_ files: [String]) -> Bool? {
        let alert = NSAlert()
        alert.messageText = files.count == 1 ? "Include this file in the package?" : "Include these \(files.count) files in the package?"
        alert.informativeText = "They are stored outside this tree's media folder. Anyone you send the package to can open them, so check that you recognise each one."
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 440, height: 130)
        scroll.borderType = .bezelBorder
        let text = scroll.documentView as? NSTextView
        text?.string = files.joined(separator: "\n")
        text?.isEditable = false
        text?.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        text?.setAccessibilityLabel("Files to include")
        alert.accessoryView = scroll
        for title in ["Include", "Leave Out", "Cancel"] { alert.addButton(withTitle: title) }
        alert.buttons[0].keyEquivalent = "" // sharing files shouldn't be one stray Return away
        switch alert.runModal() {
        case .alertFirstButtonReturn: return true
        case .alertSecondButtonReturn: return false
        default: return nil
        }
    }

    public func presentBackupPanel() {
        commitPendingEdit()
        guard let db else { return }
        let panel = NSSavePanel()
        panel.title = "Backup Archive"
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let base = URL(fileURLWithPath: db.path).deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(base)-\(df.string(from: Date())).rmtree"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                _ = try db.backup(to: url)
                notify("Backup saved to \(url.lastPathComponent)")
            } catch {
                notify(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - Selection, Navigation & Reloading

    public func selectPerson(_ personID: Int, pushHistory: Bool = true, openTree: Bool = false) {
        guard personID > 0 else { return }
        commitPendingEdit()
        if pushHistory && selectedPersonID != personID {
            if historyIndex < history.count - 1 {
                history = Array(history.prefix(historyIndex + 1))
            }
            history.append(personID)
            if history.count > 120 { history.removeFirst() }
            historyIndex = history.count - 1
        }
        selectedPersonID = personID
        if openTree { selectedSection = .tree }
        refreshSelectedPersonAndTree()
    }

    public func goBack() {
        guard canGoBack else { return }
        historyIndex -= 1
        selectPerson(history[historyIndex], pushHistory: false)
    }

    public func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        selectPerson(history[historyIndex], pushHistory: false)
    }

    public func reloadAll(pickDefaultPerson: Bool = false) {
        guard let db else { return }
        recordUndoStep()
        do {
            settings = try db.settings()
            peopleIndex = try db.allPeople()
            dashboard = try db.homeDashboardData()
            if pickDefaultPerson || selectedPersonID == 0 || !peopleIndex.contains(where: { $0.id == selectedPersonID }) {
                let target = (settings.rootPersonId > 0 && peopleIndex.contains(where: { $0.id == settings.rootPersonId }))
                    ? settings.rootPersonId
                    : (peopleIndex.first?.id ?? 0)
                if target > 0 {
                    selectedPersonID = target
                    if history.isEmpty { history = [target]; historyIndex = 0 }
                } else {
                    selectedPersonID = 0
                }
            }
            let known = Set(peopleIndex.map(\.id))
            if history.contains(where: { !known.contains($0) }) {
                history.removeAll { !known.contains($0) }
                historyIndex = history.lastIndex(of: selectedPersonID) ?? history.count - 1
            }
            refreshSelectedPersonAndTree()
            revision += 1
        } catch {
            notify(error.localizedDescription, isError: true)
        }
    }

    public func refreshSelectedPersonAndTree() {
        guard let db, selectedPersonID > 0 else {
            selectedPersonDetail = nil
            pedigreeData = nil
            descendantTree = nil
            return
        }
        do {
            selectedPersonDetail = try db.personDetail(selectedPersonID)
            pedigreeData = try db.pedigree(rootID: selectedPersonID, generations: pedigreeGenerations)
            descendantTree = try db.descendants(rootID: selectedPersonID, generations: descendantGenerations)
        } catch {
            selectedPersonDetail = nil
            notify(error.localizedDescription, isError: true)
        }
    }

    public func saveSettings(_ updated: DzindeSettings) {
        guard let db else {
            settings = updated
            return
        }
        do {
            try db.saveSettings(updated)
            let changesDisplay = updated.nameFormat != settings.nameFormat || updated.dateFormat != settings.dateFormat
                || updated.surnameCaps != settings.surnameCaps || updated.activeColorSet != settings.activeColorSet
            settings = updated
            if changesDisplay { reloadAll() }
        } catch {
            notify(error.localizedDescription, isError: true)
        }
    }

    public func toggleBookmarkForSelected() {
        guard let person = selectedPersonDetail?.summary else { return }
        perform { try $0.updatePerson(person.id, bookmark: !person.bookmark) }
    }

    public func setSelectedAsRootPerson() {
        guard let person = selectedPersonDetail?.summary else { return }
        perform("Relationships are now shown from \(person.name).") {
            _ = try AnalysisTools.setRelationships(in: $0, rootID: person.id)
        }
    }
}

/// The choices shown in the GEDCOM save panel.
private final class GEDCOMChoices: ObservableObject, @unchecked Sendable { // written on the main thread while the panel is open, read after it closes
    @Published var version = GEDCOMVersion.v5_5_1
    @Published var hideLiving = true
    @Published var hidePrivate = true
    var snapshot: GEDCOMExportOptions { GEDCOMExportOptions(privatizeLiving: hideLiving, excludePrivate: hidePrivate, version: version) }
}

private struct GEDCOMChoicesView: View {
    @ObservedObject var choices: GEDCOMChoices

    var body: some View {
        Form {
            Picker("Version:", selection: $choices.version) {
                Text("5.5.1 (works with most apps)").tag(GEDCOMVersion.v5_5_1)
                Text("7.0 (newest)").tag(GEDCOMVersion.v7)
            }
            Toggle("Hide living people's details", isOn: $choices.hideLiving)
            Toggle("Leave out private records", isOn: $choices.hidePrivate)
        }
        .padding(16)
        .frame(width: 380)
    }
}
