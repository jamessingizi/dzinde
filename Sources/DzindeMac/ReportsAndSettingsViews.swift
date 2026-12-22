import SwiftUI
import AppKit
import WebKit
import UniformTypeIdentifiers
import DzindeCore

// MARK: - Reports

struct ReportsPublishView: View {
    @Environment(AppState.self) private var state
    @State private var reportID: String? = "individualSummary"
    @State private var generations = 4
    @State private var hideLiving = true
    @State private var hidePrivate = true
    @State private var preview = ReportPreview()

    private static let generationReports: Set<String> = ["narrativeRegister", "ahnentafel", "pedigreeSVG", "fanChartSVG"]
    private static let livingReports = generationReports.union(["individualSummary", "familyGroupSheet", "problemAudit"])

    private var report: ReportDefinition? { ReportGenerator.catalog.first { $0.id == reportID } }

    private var html: Result<String, Error> {
        Result {
            guard let db = state.db, let report, !report.requiresPerson || state.selectedPersonID > 0 else { return "" }
            return try ReportGenerator.render(reportID: report.id, db: db, personID: state.selectedPersonID > 0 ? state.selectedPersonID : nil,
                                              generations: generations, privatizeLiving: hideLiving, excludePrivate: hidePrivate)
        }
    }

    var body: some View {
        ListDetailLayout {
            List(selection: $reportID) {
                ForEach(["Dossiers", "Narratives", "Charts", "Lists", "Analysis"], id: \.self) { category in
                    Section(category == "Dossiers" ? "People and Families" : category) {
                        ForEach(ReportGenerator.catalog.filter { $0.category == category }) { r in
                            Label(r.title, systemImage: r.symbol).tag(r.id).help(r.description).padding(.vertical, 2)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        } detail: {
            VStack(spacing: 0) {
                options
                Divider()
                switch html {
                case .success(let html) where state.selectedPersonID > 0 || report?.requiresPerson == false:
                    ReportWebView(html: html, preview: preview)
                case .success:
                    EmptyStudioState(symbol: "doc.richtext", title: "Nobody to report on",
                                     message: state.peopleIndex.isEmpty ? "Add a person first." : "Choose who this report is about.")
                case .failure(let error):
                    ContentUnavailableView("Couldn't make this report", systemImage: "exclamationmark.triangle", description: Text(error.localizedDescription))
                }
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button("Print…", systemImage: "printer") { preview.printPages() }.help("Print this report (⌘P)")
                Menu {
                    Button("Save as PDF…") { save(as: .pdf) }
                    Button("Save as Web Page…") { save(as: .html) }
                } label: {
                    Label { Text("Save") } icon: { Image(systemName: "square.and.arrow.down").accessibilityLabel("Save") } // the symbol alone is read as "Download"
                }
                .help("Save this report as a PDF or web page")
            }
        }
        .onAppear { state.printReport = { preview.printPages() } }
        .onDisappear { state.printReport = nil }
    }

    private var options: some View {
        ViewThatFits(in: .horizontal) { // one row, or stacked when the window is narrow
            HStack(spacing: 18) { subject; privacy }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 18) { subject }
                privacy
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
    }

    @ViewBuilder private var subject: some View {
        if report?.requiresPerson == true {
            PersonPicker(prompt: "Choose a person…", personID: Binding(get: { state.selectedPersonID }, set: { state.selectPerson($0) }))
        }
        if Self.generationReports.contains(reportID ?? "") {
            Picker("Generations", selection: $generations) { ForEach(2...6, id: \.self) { Text("\($0)").tag($0) } }.fixedSize()
        }
    }

    @ViewBuilder private var privacy: some View {
        if Self.livingReports.contains(reportID ?? "") {
            Toggle("Hide living people's details", isOn: $hideLiving)
        }
        Toggle("Leave out private records", isOn: $hidePrivate)
    }

    private func save(as type: UTType) {
        guard case .success(let html) = html, let report else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = report.title
        panel.directoryURL = state.db.map { URL(fileURLWithPath: $0.path).deletingLastPathComponent() }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if type == .pdf {
            preview.printPages(toPDF: url)
        } else {
            do {
                try html.write(to: url, atomically: true, encoding: .utf8)
                state.notify("Saved \(url.lastPathComponent).")
            } catch {
                state.notify(error.localizedDescription, isError: true)
            }
        }
    }
}

/// Holds the web view so toolbar and menu commands can print what is on screen.
@MainActor
final class ReportPreview {
    weak var webView: WKWebView?

    /// Prints through the system so pages break properly; with a URL it writes a PDF without asking.
    func printPages(toPDF url: URL? = nil) {
        guard let webView, let window = webView.window else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        if let url {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        }
        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = url == nil
        operation.showsProgressPanel = url == nil
        operation.view?.frame = webView.bounds // WebKit prints blank pages without a frame
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}

private struct ReportWebView: NSViewRepresentable {
    let html: String
    let preview: ReportPreview

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false // reports contain imported text
        let view = WKWebView(frame: .zero, configuration: config)
        preview.webView = view
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        preview.webView = view
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        view.loadHTMLString(html, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var shown: String? }
}

// MARK: - Settings

struct DzindeSettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            FileSettings(page: .display).tabItem { Label("Names & Dates", systemImage: "textformat") }
            FileSettings(page: .researcher).tabItem { Label("Researcher", systemImage: "person.crop.circle") }
        }
        .frame(width: 480)
    }
}

private struct GeneralSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Form {
            Picker("Appearance", selection: $state.appearance) {
                Text("Match System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            LabeledContent("New trees are kept in") {
                Button("Show in Finder") { NSWorkspace.shared.open(state.defaultDataDirectory) }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// These travel with the tree file, so they apply to whichever tree is open.
private struct FileSettings: View {
    enum Page { case display, researcher }
    @Environment(AppState.self) private var state
    let page: Page

    var body: some View {
        if state.db == nil {
            ContentUnavailableView("Open a tree first", systemImage: "tree", description: Text("These settings are saved in each tree."))
                .frame(height: 200)
        } else {
            Form {
                switch page {
                case .display: display
                case .researcher: researcher
                }
            }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var display: some View {
        Section {
            Picker("Names", selection: setting(\.nameFormat)) {
                Text("John Smith").tag("given_surname")
                Text("Smith, John").tag("surname_given")
            }
            Toggle("Surnames in capitals", isOn: setting(\.surnameCaps))
            Picker("Dates", selection: setting(\.dateFormat)) {
                Text("12 Jan 1850").tag("dmy")
                Text("12 January 1850").tag("dMy")
                Text("Jan 12, 1850").tag("mdy")
                Text("January 12, 1850").tag("Mdy")
                Text("1850-01-12").tag("iso")
            }
            Toggle("Show record numbers", isOn: setting(\.showIds))
        }
        Section {
            Stepper("Assume deceased after \(state.settings.livingYears) years", value: setting(\.livingYears), in: 80...130, step: 5)
        } footer: {
            Text("Used when Dzinde works out who may still be living and should be kept private.")
        }
    }

    @ViewBuilder private var researcher: some View {
        Section {
            TextField("Name", text: setting(\.preparer.name))
            TextField("Address", text: setting(\.preparer.address), axis: .vertical)
            TextField("Email", text: setting(\.preparer.email))
            TextField("Phone", text: setting(\.preparer.phone))
        } footer: {
            Text("Your name appears on reports and in GEDCOM files you export from this tree.")
        }
    }

    private func setting<T>(_ path: WritableKeyPath<DzindeSettings, T>) -> Binding<T> {
        Binding(get: { state.settings[keyPath: path] }, set: { value in
            var updated = state.settings
            updated[keyPath: path] = value
            state.saveSettings(updated)
        })
    }
}
