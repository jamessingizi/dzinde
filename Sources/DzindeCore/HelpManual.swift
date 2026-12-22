import Foundation

/// One block of a help topic. Text keeps its inline Markdown (bold, code, `help:` links) for the view to render.
public enum HelpBlock: Hashable, Sendable {
    case heading(String)
    case paragraph(String)
    case bullet(String, level: Int)
    case numbered(Int, String)
    case note(String)
    case table([[String]])
}

public struct HelpTopic: Identifiable, Hashable, Sendable {
    /// The title as a slug, which `help:` links use: "Adding the first person" is `help:adding-the-first-person`.
    public let id: String
    public let chapter: String
    public let title: String
    public let blocks: [HelpBlock]
    /// Every word, folded and space-separated, with a leading space so " word" finds word starts.
    let searchText: String
}

/// The user guide: `# Chapter`, then `## Topic`, then Markdown blocks. It reads well on GitHub too.
public enum HelpManual {
    public static func parse(_ markdown: String) -> [HelpTopic] {
        var topics: [HelpTopic] = []
        var chapter = "", title: String?, blocks: [HelpBlock] = [], table: [[String]] = []
        func flushTable() { if !table.isEmpty { blocks.append(.table(table)); table = [] } }
        func flushTopic() {
            flushTable()
            guard let title else { return }
            let words = ([chapter, title] + blocks.flatMap(texts)).map(plain).joined(separator: " ")
            topics.append(HelpTopic(id: slug(title), chapter: chapter, title: title, blocks: blocks, searchText: " " + self.words(words).joined(separator: " ")))
            blocks = []
        }
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " }.count
            if line.hasPrefix("|") {
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { table.append(cells) } // skips the | --- | row
                continue
            }
            flushTable()
            if line.hasPrefix("### ") { blocks.append(.heading(String(line.dropFirst(4)))) }
            else if line.hasPrefix("## ") { flushTopic(); title = String(line.dropFirst(3)) }
            else if line.hasPrefix("# ") { flushTopic(); title = nil; chapter = String(line.dropFirst(2)) }
            else if line.hasPrefix("- ") { blocks.append(.bullet(String(line.dropFirst(2)), level: indent / 2)) }
            else if line.hasPrefix("> ") { blocks.append(.note(String(line.dropFirst(2)))) }
            else if let dot = line.firstIndex(of: "."), let n = Int(line[..<dot]), line[dot...].hasPrefix(". ") {
                blocks.append(.numbered(n, String(line[line.index(dot, offsetBy: 2)...])))
            } else if !line.isEmpty { blocks.append(.paragraph(line)) }
        }
        flushTopic()
        return topics
    }

    /// Topics where every query word starts a word ("back" finds "backup", "up" doesn't find "group"),
    /// those with all the words in their title first.
    public static func search(_ query: String, in topics: [HelpTopic]) -> [HelpTopic] {
        let starts = words(query).map { " " + $0 }
        guard !starts.isEmpty else { return topics }
        let found = topics.filter { t in starts.allSatisfy { t.searchText.contains($0) } }
        let inTitle = found.filter { t in starts.allSatisfy { (" " + words(t.title).joined(separator: " ")).contains($0) } }
        return inTitle + found.filter { !inTitle.contains($0) }
    }

    /// Every `help:` link target, to check that none points at a missing topic.
    public static func links(in topics: [HelpTopic]) -> [String] {
        topics.flatMap { $0.blocks.flatMap(texts) }.flatMap { text in
            text.matches(of: /\]\(help:([a-z0-9-]+)\)/).map { String($0.1) }
        }
    }

    public static func slug(_ title: String) -> String {
        words(title).joined(separator: "-")
    }

    /// Lowercased words without accents or punctuation: "Don't panic, Zoë" is ["don", "t", "panic", "zoe"].
    public static func words(_ s: String) -> [String] {
        fold(s).split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    private static func texts(_ block: HelpBlock) -> [String] {
        switch block {
        case .heading(let s), .paragraph(let s), .bullet(let s, _), .numbered(_, let s), .note(let s): [s]
        case .table(let rows): rows.flatMap { $0 }
        }
    }

    /// Markdown as the reader sees it: link text without its target, no ** or backticks.
    private static func plain(_ s: String) -> String {
        s.replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.1) }.replacing(/[*`]/, with: "")
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
