import SwiftUI
import AppKit
import DzindeCore

@main
struct DzindeMacApp: App {
    @State private var state = AppState()

    init() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--snapshot-dir"), idx + 1 < args.count {
            let outDir = args[idx + 1]
            MainActor.assumeIsolated {
                SnapshotRunner.run(outputDirectory: outDir, shard: args.firstIndex(of: "--shard").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil })
            }
            exit(0)
        }
    }

    var body: some Scene {
        // One window: every view shares the open tree.
        Window("Dzinde", id: "main") {
            MainWorkspaceView()
                .environment(state)
                .modifier(SharesUndoManager(state: state))
                .modifier(InstallsHelp())
                .frame(minWidth: 1000, minHeight: 640)
                .onOpenURL { url in
                    if let topic = HelpCenter.topic(in: url) { HelpCenter.shared.show(topic: topic) }
                    else if url.isFileURL { state.openFile(url) }
                }
                .onAppear {
                    state.applyAppearance()
                    if let path = CommandLine.arguments.dropFirst().first(where: { $0.hasSuffix(".rmtree") }) {
                        state.openDatabase(at: path)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    state.closeDatabase() // also saves any unsaved typing
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands { menus }

        Window("Dzinde Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 920, height: 640)

        Settings {
            DzindeSettingsView()
                .environment(state)
        }
    }

    @CommandsBuilder private var menus: some Commands {
        let noTree = state.db == nil
        let person = state.selectedPersonID

        CommandGroup(replacing: .newItem) {
            Button("New Tree…") { state.presentNewFilePanel() }.keyboardShortcut("n")
            Button("Open…") { state.presentOpenPanel() }.keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(state.recentFiles) { file in Button(file.name) { state.openDatabase(at: file.path) } }
                Divider()
                Button("Clear Menu") { state.clearRecents() }.disabled(state.recentFiles.isEmpty)
            }
            Button("Open Sample Tree") { state.openSampleHartwell() }
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close Tree") { state.closeDatabase() }.keyboardShortcut("w", modifiers: [.command, .shift]).disabled(noTree)
            Button("Back Up…") { state.presentBackupPanel() }.disabled(noTree)
            Button("Change Log…") { state.showSyncSheet = true }.disabled(noTree)
        }
        CommandGroup(replacing: .importExport) {
            Button("Import…") { state.presentImportPanel() }.keyboardShortcut("i", modifiers: [.command, .shift])
            Menu("Export") {
                Button("GEDCOM…") { state.presentExportGEDCOMPanel() }
                Button("Gramps…") { state.presentExportGrampsPanel(withMedia: false) }
                Button("Gramps with Photos…") { state.presentExportGrampsPanel(withMedia: true) }
            }
            .disabled(noTree)
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { state.printReport?() }.keyboardShortcut("p").disabled(state.printReport == nil)
        }

        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Button(state.inspectorVisible ? "Hide Inspector" : "Show Inspector") { state.inspectorVisible.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(noTree || !state.selectedSection.showsPersonInspector)
            Divider()
            ForEach(Array(TreeViewMode.allCases.enumerated()), id: \.element) { index, mode in
                Button(mode.rawValue) { state.selectedSection = .tree; state.treeMode = mode }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .disabled(noTree)
            }
            Divider()
        }

        CommandMenu("Person") {
            Button("Add Person…") { state.addRelativeSheet = .individual }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(noTree)
            Group {
                Button("Add Father…") { state.addRelativeSheet = .father(of: person) }
                Button("Add Mother…") { state.addRelativeSheet = .mother(of: person) }
                Button("Add Spouse…") { state.addRelativeSheet = .spouse(of: person) }
                Button("Add Child…") { state.addRelativeSheet = .child(of: person, familyID: 0) }
                Button("Add Fact…") { state.addingFactForPersonID = person }.keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button(state.selectedPersonDetail?.summary.bookmark == true ? "Remove Bookmark" : "Bookmark") { state.toggleBookmarkForSelected() }
                    .keyboardShortcut("d")
                Button("Show Relationships from This Person") { state.setSelectedAsRootPerson() }
            }
            .disabled(person == 0)
        }

        CommandMenu("Go") {
            Button("Back") { state.goBack() }.keyboardShortcut("[").disabled(!state.canGoBack)
            Button("Forward") { state.goForward() }.keyboardShortcut("]").disabled(!state.canGoForward)
            Button("Go to Person or Command…") { state.showCommandPalette = true }.keyboardShortcut("k").disabled(noTree)
            Divider()
            ForEach(SidebarSection.allCases) { section in
                Button(section.rawValue) { state.selectedSection = section }.disabled(noTree)
            }
        }

        CommandGroup(replacing: .help) {
            HelpMenuItems()
            Divider()
            Link("Dzinde on GitHub", destination: URL(string: "https://github.com/jamessingizi/dzinde")!)
        }
    }
}

/// Offscreen SwiftUI visual capture utility for verifying Light & Dark Mode macOS rendering.
@MainActor
enum SnapshotRunner {
    /// `shard` is "i/n": n processes can split the screens between them.
    static func run(outputDirectory: String, shard: String?) {
        let parts = (shard ?? "0/1").split(separator: "/").compactMap { Int($0) }, (mine, shards) = parts.count == 2 && parts[1] > 0 ? (parts[0], parts[1]) : (0, 1)
        var count = 0
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let fm = FileManager.default
        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? fm.createDirectory(at: outURL, withIntermediateDirectories: true)

        let state = AppState(remembersRecents: false)
        let folder = fm.temporaryDirectory.appendingPathComponent("dzinde-snapshot-\(UUID().uuidString)")
        let tempDB = folder.appendingPathComponent("Hartwell Family.rmtree")

        func capture<V: View>(_ view: V, fileName: String, dark: Bool, size: CGSize = CGSize(width: 1440, height: 900), onSheet: Bool = false) {
            defer { count += 1 }
            guard count % shards == mine else { return }
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let wrapped = view
                .environment(state)
                .preferredColorScheme(dark ? .dark : .light)
                .frame(width: size.width, height: size.height)
                .background(onSheet ? Color(nsColor: .windowBackgroundColor) : .clear)

            let hosting = NSHostingView(rootView: wrapped)
            hosting.appearance = appearance
            hosting.frame = NSRect(origin: .zero, size: size)

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.appearance = appearance
            window.contentView = hosting
            window.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()

            // Let SwiftUI settle layout passes
            for _ in 0..<12 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                hosting.layoutSubtreeIfNeeded()
            }

            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                fputs("Failed to allocate bitmap rep for \(fileName)\n", stderr)
                return
            }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                let dest = outURL.appendingPathComponent(fileName)
                try? png.write(to: dest)
                print("Captured \(dest.path)")
            }
            window.orderOut(nil)
        }

        capture(MainWorkspaceView(), fileName: "welcome-light.png", dark: false)
        state.openSampleHartwell(at: tempDB)
        for mode in TreeViewMode.allCases {
            state.treeMode = mode
            capture(MainWorkspaceView(), fileName: "tree-\(mode).png", dark: false)
        }
        for section in SidebarSection.allCases {
            state.selectedSection = section
            state.treeMode = .pedigree
            for dark in [false, true] { capture(MainWorkspaceView(), fileName: "\(section)-\(dark ? "dark" : "light").png", dark: dark) }
        }

        state.selectedSection = .tree
        for tab in InspectorTab.allCases { state.inspectorTab = tab; capture(MainWorkspaceView(), fileName: "inspector-\(tab).png", dark: false) }
        let person = state.selectedPersonID, sheet = CGSize(width: 500, height: 700)
        capture(AddPersonSheet(context: .spouse(of: person)), fileName: "sheet-spouse.png", dark: false, size: sheet, onSheet: true)
        capture(FactSheet(personID: person, fact: nil), fileName: "sheet-fact.png", dark: false, size: sheet, onSheet: true)
        capture(FactSheet(personID: person, fact: state.selectedPersonDetail?.facts.first), fileName: "sheet-fact-edit.png", dark: true, size: sheet, onSheet: true)
        capture(CitationSheet(ownerType: .person, ownerID: person), fileName: "sheet-cite.png", dark: false, size: sheet, onSheet: true)
        capture(DzindeSettingsView(), fileName: "settings.png", dark: false, size: CGSize(width: 480, height: 420))

        state.closeDatabase()
        try? fm.removeItem(at: folder)
    }
}

/// Hands the window's undo manager to the app state, which registers tree edits on it.
private struct SharesUndoManager: ViewModifier {
    let state: AppState
    @Environment(\.undoManager) private var undoManager
    func body(content: Content) -> some View {
        content
            .onAppear { state.undoManager = undoManager }
            .onChange(of: undoManager) { _, new in state.undoManager = new }
    }
}
