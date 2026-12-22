import SwiftUI
import AppKit
import DzindeCore

/// The guide's topics, read once from the bundled Manual.md.
let helpTopics: [HelpTopic] = {
    guard let url = appResource("Manual", "md"), let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    return HelpManual.parse(text)
}()

/// Which topic the Help window shows. Help › Dzinde Help, in-guide links and the Help menu's search all go through here.
@MainActor @Observable final class HelpCenter {
    static let shared = HelpCenter()
    var selection: String? = helpTopics.first?.id
    var query = ""
    @ObservationIgnored private var openWindow: OpenWindowAction?
    @ObservationIgnored private let menuSearch = HelpMenuSearch()

    /// Called once the main window is up: Help-menu results need a way to open the Help window.
    func install(_ openWindow: OpenWindowAction) {
        guard self.openWindow == nil else { return }
        self.openWindow = openWindow
        NSApp.registerUserInterfaceItemSearchHandler(menuSearch)
    }

    /// Guide links use `dzinde-help:topic-id`, which Info.plist registers for Dzinde. `help:` would open
    /// Apple's Tips whenever a link is opened through macOS rather than here, as VoiceOver does.
    nonisolated static func topic(in url: URL) -> String? {
        guard url.scheme == "dzinde-help" else { return nil }
        let id = String(url.absoluteString.dropFirst("dzinde-help:".count))
        return helpTopics.contains { $0.id == id } ? id : nil
    }

    func show(topic: String? = nil, searching: String? = nil) {
        if let searching { query = searching }
        if let topic { selection = topic }
        openWindow?(id: "help")
    }
}

/// Puts guide topics into the search results of the Help menu, beside the menu commands macOS already finds.
/// AppKit may call `searchForItems` on any thread, so this only reads the immutable topic list.
final class HelpMenuSearch: NSObject, NSUserInterfaceItemSearching, Sendable {
    func searchForItems(withSearch searchString: String, resultLimit: Int, matchedItemHandler handleMatchedItems: @escaping ([Any]) -> Void) {
        handleMatchedItems(HelpManual.search(searchString, in: helpTopics).prefix(resultLimit).map(\.id))
    }

    func localizedTitles(forItem item: Any) -> [String] {
        helpTopics.first { $0.id == item as? String }.map { [$0.title] } ?? []
    }

    func performAction(forItem item: Any) {
        let id = item as? String
        Task { @MainActor in HelpCenter.shared.show(topic: id) }
    }

    func showAllHelpTopics(forSearch searchString: String) {
        Task { @MainActor in HelpCenter.shared.show(searching: searchString) }
    }
}

struct HelpMenuItems: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Dzinde Help") { openWindow(id: "help") }.keyboardShortcut("?")
    }
}

/// Lets the Help menu's search open the Help window. Goes on the main window.
struct InstallsHelp: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear { HelpCenter.shared.install(openWindow) }
    }
}

struct HelpView: View {
    @Bindable private var center = HelpCenter.shared

    var body: some View {
        let found = HelpManual.search(center.query, in: helpTopics)
        NavigationSplitView {
            List(selection: $center.selection) {
                ForEach(chapters(of: found), id: \.self) { chapter in
                    Section(chapter) {
                        ForEach(found.filter { $0.chapter == chapter }) { Text($0.title).tag($0.id) }
                    }
                }
            }
            .overlay {
                if found.isEmpty { ContentUnavailableView.search(text: center.query) }
            }
            .searchable(text: $center.query, placement: .sidebar, prompt: "Search the guide")
            .onSubmit(of: .search) { if let first = found.first { center.selection = first.id } }
            .navigationSplitViewColumnWidth(min: 240, ideal: 290)
        } detail: {
            if let topic = helpTopics.first(where: { $0.id == center.selection }) {
                HelpTopicView(topic: topic, query: center.query)
                    .id(topic.id) // a new topic starts at the top
            } else {
                ContentUnavailableView("Choose a topic", systemImage: "book.closed")
            }
        }
        .navigationTitle("Dzinde Help")
        .onChange(of: center.query) { // show the best match as you type
            if let best = found.first, !center.query.isEmpty { center.selection = best.id }
        }
        .frame(minWidth: 760, minHeight: 480)
        .environment(\.openURL, OpenURLAction { url in
            guard let topic = HelpCenter.topic(in: url) else { return .systemAction }
            center.selection = topic
            return .handled
        })
    }

    private func chapters(of topics: [HelpTopic]) -> [String] {
        topics.map(\.chapter).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

private struct HelpTopicView: View {
    let topic: HelpTopic
    let query: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(topic.chapter).font(.callout).foregroundStyle(.secondary)
                Text(styled(topic.title)).font(DzindeTheme.editorialTitle(28)).padding(.bottom, 6)
                ForEach(Array(topic.blocks.enumerated()), id: \.offset) { _, block in view(for: block) }
            }
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: 620, alignment: .leading) // about 70 characters a line
            .padding(.horizontal, 40)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(DzindeTheme.rootAccent)
    }

    @ViewBuilder private func view(for block: HelpBlock) -> some View {
        switch block {
        case .heading(let s):
            Text(styled(s)).font(.title3.weight(.semibold)).padding(.top, 10)
        case .paragraph(let s):
            Text(styled(s))
        case .bullet(let s, let level):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(level == 0 ? "•" : "◦").foregroundStyle(.secondary)
                Text(styled(s))
            }
            .padding(.leading, CGFloat(level) * 20)
        case .numbered(let n, let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(n).").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing)
                Text(styled(s))
            }
        case .note(let s):
            Label { Text(styled(s)) } icon: { Image(systemName: "info.circle").foregroundStyle(DzindeTheme.rootAccent) }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DzindeTheme.rootAccentSoft, in: RoundedRectangle(cornerRadius: 8))
        case .table(let rows):
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(styled(cell)).fontWeight(index == 0 ? .semibold : nil)
                        }
                    }
                    if index < rows.count - 1 { Divider() }
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Inline Markdown, with the starts of words being searched for marked, as the search matches them.
    private func styled(_ markdown: String) -> AttributedString {
        let markdown = markdown.replacingOccurrences(of: "](help:", with: "](dzinde-help:")
        var text = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown)
        for word in HelpManual.words(query) {
            var rest = text.startIndex..<text.endIndex
            while let found = text[rest].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                let before = found.lowerBound == text.startIndex ? nil : text.characters[text.characters.index(before: found.lowerBound)]
                if !(before?.isLetter ?? false || before?.isNumber ?? false) {
                    text[found].backgroundColor = DzindeTheme.ochre.opacity(0.28)
                }
                rest = found.upperBound..<text.endIndex
            }
        }
        return text
    }
}
