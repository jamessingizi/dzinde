import Foundation

public enum RMDate {
    public static let emptySort: Int64 = 9223372036854775807

    public static let months = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    private static let monthAbbr: [String: Int] = {
        var d: [String: Int] = [:]
        for (i, m) in months.enumerated() {
            d[String(m.prefix(3)).lowercased()] = i + 1
        }
        d["sept"] = 9
        return d
    }()

    public static let qualifiers: [Character: (display: String, inputs: [String])] = [
        "A": ("abt", ["abt", "about", "around", "approx"]),
        "C": ("ca", ["circa", "circ", "ca", "c"]),
        "E": ("est", ["est", "estimated", "estimate"]),
        "L": ("calc", ["calc", "cal", "calculated", "calculate"]),
        "?": ("maybe", ["maybe"]),
        "P": ("perhaps", ["perhaps", "prhps"]),
        "Y": ("apparently", ["apparently", "apparent", "appar"]),
        "K": ("likely", ["likely", "lkly"]),
        "O": ("possibly", ["possibly", "possible", "poss"]),
        "R": ("probably", ["probably", "probable", "prob"]),
        "T": ("certainly", ["certainly", "certain", "cert"]),
    ]

    private static let qualWords: [String: Character] = {
        var d: [String: Character] = [:]
        for (code, info) in qualifiers {
            for w in info.inputs { d[w] = code }
        }
        return d
    }()

    public static let modifiers: [Character: (display: String, inputs: [String])] = [
        "B": ("bef", ["bef", "before", "by"]),
        "A": ("aft", ["aft", "after"]),
        "F": ("from", ["from"]),
        "T": ("to", ["to", "through", "thru"]),
        "I": ("since", ["since"]),
        "U": ("until", ["until", "untl", "till"]),
    ]

    private static let modWords: [String: Character] = {
        var d: [String: Character] = [:]
        for (code, info) in modifiers {
            for w in info.inputs { d[w] = code }
        }
        return d
    }()

    public struct Part: Sendable, Equatable {
        public var year: Int = 0
        public var month: Int = 0
        public var day: Int = 0
        public var bc: Bool = false
        public var doubleDate: Bool = false
        public var qual: Character = "."

        public init(year: Int = 0, month: Int = 0, day: Int = 0, bc: Bool = false, doubleDate: Bool = false, qual: Character = ".") {
            self.year = year
            self.month = month
            self.day = day
            self.bc = bc
            self.doubleDate = doubleDate
            self.qual = qual
        }

        public var isEmpty: Bool { year == 0 && month == 0 && day == 0 }
    }

    public struct GDate: Sendable, Equatable {
        public var kind: Character? = nil // nil empty, "D" date, "T" text
        public var mod: Character = "."
        public var p1: Part = Part()
        public var p2: Part = Part()
        public var text: String = ""

        public init(kind: Character? = nil, mod: Character = ".", p1: Part = Part(), p2: Part = Part(), text: String = "") {
            self.kind = kind
            self.mod = mod
            self.p1 = p1
            self.p2 = p2
            self.text = text
        }

        public var isRange: Bool { mod == "R" || mod == "S" || mod == "O" }
    }

    private static func isValid(_ p: Part) -> Bool {
        p.month <= 12 && p.day <= 31 && !(p.day > 0 && p.month == 0)
    }

    public static func isEncoded(_ s: String) -> Bool {
        guard s.count == 24 else { return false }
        let chars = Array(s)
        guard chars[0] == "D" else { return false }
        let validMod = chars[1] == "." || (chars[1].isASCII && chars[1].isUppercase)
        guard validMod, chars[2] == "+" || chars[2] == "-", chars[13] == "+" || chars[13] == "-" else { return false }
        for i in 3...10 { if !chars[i].isNumber { return false } }
        for i in 14...21 { if !chars[i].isNumber { return false } }
        return (chars[11] == "." || chars[11] == "/") && (chars[22] == "." || chars[22] == "/")
    }

    private static func parsePart(_ raw: String) -> Part? {
        var p = Part()
        var words = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        while let first = words.first {
            let trimmed = first.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if let q = qualWords[trimmed] {
                p.qual = q
                words.removeFirst()
            } else {
                break
            }
        }
        if let last = words.last, ["bc", "b.c.", "bce"].contains(last) {
            p.bc = true
            words.removeLast()
        }
        if let last = words.last, ["ad", "a.d.", "ce"].contains(last) {
            words.removeLast()
        }
        if let first = words.first, first.count == 2, first.first == "q", let qn = first.last?.wholeNumberValue, (1...4).contains(qn) {
            p.qual = first.last!
            p.month = (qn - 1) * 3 + 1
            words.removeFirst()
        }
        let cleaned = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if cleaned.isEmpty { return nil }

        // ISO YYYY-MM(-DD)
        if let m = matchFull(cleaned, #"^(\d{3,4})-(\d{1,2})(?:-(\d{1,2}))?$"#) {
            p.year = Int(m[1]) ?? 0
            p.month = Int(m[2]) ?? 0
            p.day = m.count > 3 ? (Int(m[3]) ?? 0) : 0
            return isValid(p) ? p : nil
        }
        // D/M/YYYY or D.M.YYYY
        if let m = matchFull(cleaned, #"^(\d{1,2})[/.](\d{1,2})[/.](\d{3,4})$"#) {
            p.day = Int(m[1]) ?? 0
            p.month = Int(m[2]) ?? 0
            p.year = Int(m[3]) ?? 0
            return isValid(p) ? p : nil
        }

        for rawTok in cleaned.split(whereSeparator: { $0.isWhitespace }) {
            let tok = String(rawTok).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if tok.allSatisfy(\.isLetter) {
                let m4 = monthAbbr[String(tok.prefix(4))]
                let m3 = monthAbbr[String(tok.prefix(3))]
                if let mm = m4 ?? m3 {
                    if p.month != 0 && !"1234".contains(p.qual) { return nil }
                    p.month = mm
                    continue
                }
                return nil
            }
            if let md = matchFull(tok, #"^(\d{1,4})(?:/(\d{1,2}))?$"#) {
                let n = Int(md[1]) ?? 0
                let hasDouble = md.count > 2 && !md[2].isEmpty
                if hasDouble || n > 31 || md[1].count >= 3 || (p.day > 0 && p.year == 0) {
                    if p.year != 0 { return nil }
                    p.year = n
                    p.doubleDate = hasDouble
                } else if p.day == 0 && p.year == 0 {
                    p.day = n
                } else {
                    return nil
                }
            } else if let ord = matchFull(tok, #"^(\d{1,2})(?:st|nd|rd|th)$"#), p.day == 0 {
                p.day = Int(ord[1]) ?? 0
            } else {
                return nil
            }
        }
        if p.day > 0 && p.year == 0 && p.month == 0 {
            p.year = p.day
            p.day = 0
        }
        return isValid(p) ? p : nil
    }

    public static func parse(_ raw: String?) -> GDate {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "." { return GDate() }
        if isEncoded(s) { return decode(s) }
        let low = s.lowercased()
        let rangePatterns: [(String, Character)] = [
            (#"^(?:bet|betw|between)\.?\s+(.+?)\s+(?:and|&)\s+(.+)$"#, "R"),
            (#"^from\s+(.+?)\s+(?:to|until|thru|through)\s+(.+)$"#, "S"),
            (#"^(.+?)\s+(?:-|to)\s+(.+)$"#, "S"),
            (#"^(.+?)\s+or\s+(.+)$"#, "O"),
        ]
        for (pat, mod) in rangePatterns {
            if let m = matchFull(low, pat), m.count >= 3,
               let a = parsePart(m[1]), let b = parsePart(m[2]) {
                return GDate(kind: "D", mod: mod, p1: a, p2: b)
            }
        }

        var g = GDate(kind: "D")
        let rest: String
        if let spaceIdx = s.firstIndex(of: " ") {
            let head = String(s[..<spaceIdx]).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let tail = String(s[s.index(after: spaceIdx)...]).trimmingCharacters(in: .whitespaces)
            if let mod = modWords[head], !tail.isEmpty {
                g.mod = mod
                rest = tail
            } else {
                rest = s
            }
        } else {
            rest = s
        }

        guard let part = parsePart(rest) else {
            return GDate(kind: "T", text: s)
        }
        g.p1 = part
        return g
    }

    private static func encodePart(_ p: Part) -> String {
        let sign = p.bc ? "-" : "+"
        let dbl = p.doubleDate ? "/" : "."
        return String(format: "%@%04d%02d%02d%@%@", sign, p.year, p.month, p.day, dbl, String(p.qual))
    }

    public static func encode(_ g: GDate) -> String {
        guard let k = g.kind else { return "." }
        if k == "T" { return "T" + g.text }
        let p2 = g.isRange ? g.p2 : Part()
        return "D" + String(g.mod) + encodePart(g.p1) + encodePart(p2)
    }

    public static func encode(_ text: String) -> String {
        encode(parse(text))
    }

    private static func decodePart(_ chars: ArraySlice<Character>) -> Part {
        let a = Array(chars)
        let bc = a[0] == "-"
        let y = Int(String(a[1...4])) ?? 0
        let m = Int(String(a[5...6])) ?? 0
        let d = Int(String(a[7...8])) ?? 0
        let dbl = a[9] == "/"
        let q = a[10]
        return Part(year: y, month: m, day: d, bc: bc, doubleDate: dbl, qual: q)
    }

    public static func decode(_ raw: String?) -> GDate {
        let s = raw ?? ""
        if s.isEmpty || s == "." { return GDate() }
        if isEncoded(s) {
            let chars = Array(s)
            return GDate(kind: "D", mod: chars[1], p1: decodePart(chars[2..<13]), p2: decodePart(chars[13..<24]))
        }
        if s.first == "T" {
            return GDate(kind: "T", text: String(s.dropFirst()))
        }
        return parse(s)
    }

    public static func sortDate(_ g: GDate) -> Int64 {
        guard g.kind == "D", !g.p1.isEmpty else { return emptySort }
        let p = g.p1
        let y = Int64(p.bc ? -p.year : p.year)
        var key: Int64 = ((y + 10000) << 49) | (Int64(p.month) << 45) | (Int64(p.day) << 39)
        if g.isRange && !g.p2.isEmpty {
            let q = g.p2
            let y2 = Int64(q.bc ? -q.year : q.year)
            key |= ((y2 + 10000) << 20) | (Int64(q.month) << 16) | (Int64(q.day) << 10)
        } else {
            let flag: Int64
            switch g.mod {
            case "B": flag = 4
            case "U": flag = 8
            case "I": flag = 16
            case "A": flag = 20
            default: flag = 12
            }
            key |= (0x3FFF << 20) | flag
        }
        return key
    }

    public static func sortDate(_ encodedOrText: String?) -> Int64 {
        sortDate(decode(encodedOrText))
    }

    private static func monthString(_ m: Int, full: Bool = false, upper: Bool = false) -> String {
        guard (1...12).contains(m) else { return "" }
        let base = full ? months[m - 1] : String(months[m - 1].prefix(3))
        return upper ? base.uppercased() : base
    }

    private static func formatPart(_ p: Part, format fmt: String) -> String {
        guard !p.isEmpty else { return "" }
        var y = p.year > 0 ? String(p.year) : ""
        if p.doubleDate && p.year > 0 {
            y += String(format: "/%02d", (p.year + 1) % 100)
        }
        if p.bc { y += " BC" }
        if "1234".contains(p.qual) {
            return "Q\(p.qual) \(y)"
        }
        let base: String
        switch fmt {
        case "dMy":
            base = [p.day > 0 ? String(p.day) : "", p.month > 0 ? monthString(p.month, full: true) : "", y].filter { !$0.isEmpty }.joined(separator: " ")
        case "dmyU":
            base = [p.day > 0 ? String(p.day) : "", p.month > 0 ? monthString(p.month, upper: true) : "", y].filter { !$0.isEmpty }.joined(separator: " ")
        case "mdy":
            let ms = p.month > 0 ? monthString(p.month) + " " : ""
            let ds = p.day > 0 ? "\(p.day), " : ""
            base = ms + ds + y
        case "Mdy":
            let ms = p.month > 0 ? monthString(p.month, full: true) + " " : ""
            let ds = p.day > 0 ? "\(p.day), " : ""
            base = ms + ds + y
        case "iso":
            base = y + (p.month > 0 ? String(format: "-%02d", p.month) : "") + (p.day > 0 ? String(format: "-%02d", p.day) : "")
        case "dmy.":
            base = (p.day > 0 ? String(format: "%02d.", p.day) : "") + (p.month > 0 ? String(format: "%02d.", p.month) : "") + y
        default: // dmy
            base = [p.day > 0 ? String(p.day) : "", p.month > 0 ? monthString(p.month) : "", y].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if let q = qualifiers[p.qual] {
            return "\(q.display) \(base)"
        }
        return base
    }

    public static func format(_ g: GDate, style: String = "dmy") -> String {
        guard let k = g.kind else { return "" }
        if k == "T" { return g.text }
        let a = formatPart(g.p1, format: style)
        switch g.mod {
        case "R": return "bet \(a) and \(formatPart(g.p2, format: style))"
        case "S": return "from \(a) to \(formatPart(g.p2, format: style))"
        case "O": return "\(a) or \(formatPart(g.p2, format: style))"
        default:
            if let m = modifiers[g.mod] {
                return "\(m.display) \(a)"
            }
            return a
        }
    }

    public static func format(_ raw: String?, style: String = "dmy") -> String {
        format(decode(raw), style: style)
    }

    /// GEDCOM 5.5.1 date value (same mapping as `to_gedcom_date` in dzinde/gedcom.py).
    public static func gedcom(_ raw: String?) -> String {
        let g = decode(raw)
        guard let kind = g.kind else { return "" }
        if kind == "T" { return "(\(g.text))" }
        func part(_ p: Part) -> String {
            let year = p.year > 0 ? String(p.year) + (p.doubleDate ? String(format: "/%02d", (p.year + 1) % 100) : "") : ""
            let base = [p.day > 0 ? String(p.day) : "", monthString(p.month, upper: true), year].filter { !$0.isEmpty }.joined(separator: " ")
            return p.bc ? base + " B.C." : base
        }
        let a = part(g.p1), b = part(g.p2)
        if "1234".contains(g.p1.qual) {
            return "BET \(part(Part(year: g.p1.year, month: g.p1.month))) AND \(part(Part(year: g.p1.year, month: g.p1.month + 2)))"
        }
        switch g.mod {
        case "R", "O": return "BET \(a) AND \(b)"
        case "S": return "FROM \(a) TO \(b)"
        case "B", "U": return "BEF \(a)"
        case "A", "I": return "AFT \(a)"
        case "F": return "FROM \(a)"
        case "T": return "TO \(a)"
        default:
            let qual: [Character: String] = ["A": "ABT ", "C": "ABT ", "E": "EST ", "L": "CAL "]
            return (qual[g.p1.qual] ?? "") + a
        }
    }

    private static let sentenceWords: [String: String] = [
        "abt": "about", "bef": "before", "aft": "after", "bet": "between",
        "est": "estimated", "calc": "calculated", "ca": "circa"
    ]

    public static func sentenceForm(_ raw: String?, style: String = "dmy") -> String {
        let g = decode(raw)
        guard let k = g.kind else { return "" }
        if k == "T" { return g.text }
        let s = format(g, style: style)
        if let sp = s.firstIndex(of: " ") {
            let head = String(s[..<sp])
            let tail = String(s[s.index(after: sp)...])
            if let expanded = sentenceWords[head] {
                return expanded + " " + tail.replacingOccurrences(of: " and abt ", with: " and about ")
            }
        }
        if g.mod == "." && g.p1.qual == "." {
            return (g.p1.day > 0 ? "on " : "in ") + s
        }
        return s
    }

    public static func ymd(_ raw: String?) -> (year: Int, month: Int, day: Int)? {
        let g = decode(raw)
        guard g.kind == "D", g.p1.year != 0 else { return nil }
        return (g.p1.bc ? -g.p1.year : g.p1.year, g.p1.month, g.p1.day)
    }

    public static func year(_ raw: String?) -> Int {
        ymd(raw)?.year ?? 0
    }

    public static func ageBetween(_ d1: String?, _ d2: String?) -> (years: Int, months: Int, days: Int)? {
        guard let a = ymd(d1), let b = ymd(d2) else { return nil }
        var y = b.year - a.year
        var m = (b.month == 0 ? 1 : b.month) - (a.month == 0 ? 1 : a.month)
        var d = (b.day == 0 ? 1 : b.day) - (a.day == 0 ? 1 : a.day)
        if d < 0 { m -= 1; d += 30 }
        if m < 0 { y -= 1; m += 12 }
        return y >= 0 ? (y, m, d) : nil
    }

    public static func ageText(_ d1: String?, _ d2: String?) -> String {
        guard let a = ageBetween(d1, d2) else { return "" }
        if a.years > 0 { return "\(a.years)" }
        if a.months > 0 { return "\(a.months) month" + (a.months > 1 ? "s" : "") }
        return "\(a.days) day" + (a.days != 1 ? "s" : "")
    }

    public static func weekday(year: Int, month: Int, day: Int) -> String? {
        var comps = DateComponents()
        comps.year = year
        comps.month = max(1, month)
        comps.day = max(1, day)
        let cal = Calendar(identifier: .gregorian)
        guard let date = cal.date(from: comps) else { return nil }
        let df = DateFormatter()
        df.calendar = cal
        df.dateFormat = "EEEE"
        return df.string(from: date)
    }

    private static func matchFull(_ text: String, _ pattern: String) -> [String]? {
        guard let rx = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let ns = text as NSString
        guard let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var out: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            out.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return out
    }
}
