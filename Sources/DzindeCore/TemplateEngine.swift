import Foundation

public enum TemplateEngine {
    private indirect enum Node {
        case literal(String)
        case field(String, String)
        case group([Node])
        case conditional(cond: [Node], thenNodes: [Node], elseNodes: [Node])
        case plural(varName: String, singular: [Node], plural: [Node])
    }

    private static let htmlTagRegex = try! NSRegularExpression(
        pattern: #"^</?(?:i|b|u|sup|sub|br|em|strong)\s*/?>"#,
        options: [.caseInsensitive]
    )

    private static func parse(_ chars: [Character], from start: Int, stop: Set<Character>) -> ([Node], Int) {
        var nodes: [Node] = []
        var buf = ""
        var i = start
        let n = chars.count

        func flush() {
            if !buf.isEmpty {
                nodes.append(.literal(buf))
                buf = ""
            }
        }

        while i < n {
            let c = chars[i]
            if stop.contains(c) { break }
            if c == "<" {
                let tail = String(chars[i...])
                let ns = tail as NSString
                if let m = htmlTagRegex.firstMatch(in: tail, range: NSRange(location: 0, length: ns.length)), m.range.location == 0 {
                    let matched = ns.substring(with: m.range)
                    buf += matched
                    i += matched.count
                    continue
                }
                flush()
                if i + 1 < n && chars[i + 1] == "?" {
                    let (cond, next1) = parse(chars, from: i + 2, stop: ["|", ">"])
                    var thenN: [Node] = []
                    var elseN: [Node] = []
                    var cur = next1
                    if cur < n && chars[cur] == "|" {
                        let (t, next2) = parse(chars, from: cur + 1, stop: ["|", ">"])
                        thenN = t
                        cur = next2
                        if cur < n && chars[cur] == "|" {
                            let (e, next3) = parse(chars, from: cur + 1, stop: [">"])
                            elseN = e
                            cur = next3
                        }
                    }
                    nodes.append(.conditional(cond: cond, thenNodes: thenN, elseNodes: elseN))
                    i = min(cur + 1, n)
                    continue
                } else if i + 1 < n && chars[i + 1] == "#" {
                    var end = i + 2
                    while end < n && chars[end] != "#" { end += 1 }
                    let varName = end < n ? String(chars[(i + 2)..<end]) : ""
                    let (one, next1) = parse(chars, from: min(end + 1, n), stop: ["|", ">"])
                    var many: [Node] = []
                    var cur = next1
                    if cur < n && chars[cur] == "|" {
                        let (m, next2) = parse(chars, from: cur + 1, stop: [">"])
                        many = m
                        cur = next2
                    }
                    nodes.append(.plural(varName: varName, singular: one, plural: many))
                    i = min(cur + 1, n)
                    continue
                } else {
                    let (inner, next1) = parse(chars, from: i + 1, stop: [">"])
                    nodes.append(.group(inner))
                    i = min(next1 + 1, n)
                    continue
                }
            }
            if c == "[" {
                var end = i + 1
                while end < n && chars[end] != "]" { end += 1 }
                if end >= n {
                    buf.append(c)
                    i += 1
                    continue
                }
                flush()
                let inside = String(chars[(i + 1)..<end])
                if let colon = inside.firstIndex(of: ":") {
                    let name = inside[..<colon].trimmingCharacters(in: .whitespaces)
                    let mod = inside[inside.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    nodes.append(.field(name, mod))
                } else {
                    nodes.append(.field(inside.trimmingCharacters(in: .whitespaces), ""))
                }
                i = end + 1
                continue
            }
            buf.append(c)
            i += 1
        }
        flush()
        return (nodes, i)
    }

    private static func evaluate(_ nodes: [Node], resolve: (String, String) -> String) -> (String, Bool) {
        var out = ""
        var ok = true
        for node in nodes {
            switch node {
            case .literal(let s):
                out += s
            case .field(let name, let mod):
                let v = resolve(name, mod)
                if v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { ok = false }
                out += v
            case .group(let inner):
                let (t, gOk) = evaluate(inner, resolve: resolve)
                if gOk { out += t }
            case .conditional(let cond, let thenN, let elseN):
                let (cText, cOk) = evaluate(cond, resolve: resolve)
                let branch = (cOk && !cText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? thenN : elseN
                let (t, _) = evaluate(branch, resolve: resolve)
                out += t
            case .plural(let varName, let singular, let plural):
                let flag = !resolve("#" + varName, "").isEmpty
                let (t, _) = evaluate(flag ? plural : singular, resolve: resolve)
                out += t
            }
        }
        return (out, ok)
    }

    public static func render(_ template: String, resolve: (String, String) -> String) -> String {
        let (nodes, _) = parse(Array(template), from: 0, stop: [])
        var (text, _) = evaluate(nodes, resolve: resolve)
        text = text.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+([.,;:])"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #",\s*,"#, with: ",", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\.\.+"#, with: ".", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func article(for word: String) -> String {
        guard let first = word.first else { return "" }
        return ("aeiouAEIOU".contains(first) ? "an " : "a ") + word
    }

    public static func applyTextModifier(_ raw: String, modifier: String) -> String {
        guard !raw.isEmpty else { return "" }
        var v = raw
        let mod = modifier.lowercased()
        if let range = v.range(of: "||") {
            let long = String(v[..<range.lowerBound])
            let short = String(v[range.upperBound...])
            v = (mod == "abbrev" || mod == "short") ? short : long
        }
        switch mod {
        case "a": return article(for: v)
        case "caps", "upper": return v.uppercased()
        case "lower": return v.lowercased()
        case "cap": return v.prefix(1).uppercased() + v.dropFirst()
        default: return v
        }
    }

    public static func nameValue(_ raw: String, modifier: String = "") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let given: String
        let surname: String
        let suffix: String
        if let firstSlash = trimmed.firstIndex(of: "/"),
           let secondSlash = trimmed[trimmed.index(after: firstSlash)...].firstIndex(of: "/") {
            given = trimmed[..<firstSlash].trimmingCharacters(in: .whitespaces)
            surname = trimmed[trimmed.index(after: firstSlash)..<secondSlash].trimmingCharacters(in: .whitespaces)
            suffix = trimmed[trimmed.index(after: secondSlash)...].trimmingCharacters(in: .whitespaces)
        } else {
            let parts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            surname = parts.last ?? ""
            given = parts.dropLast().joined(separator: " ")
            suffix = ""
        }
        switch modifier.lowercased() {
        case "surname": return surname
        case "given": return given
        case "reverse":
            let base = [surname, given].filter { !$0.isEmpty }.joined(separator: ", ")
            return suffix.isEmpty ? base : "\(base), \(suffix)"
        case "init", "initials":
            let inits = given.split(whereSeparator: \.isWhitespace).compactMap { $0.first.map { "\($0)." } }.joined(separator: " ")
            return [inits, surname].filter { !$0.isEmpty }.joined(separator: " ")
        default:
            return [given, surname, suffix].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    public static func stripHTML(_ s: String) -> String {
        s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }

    public static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
