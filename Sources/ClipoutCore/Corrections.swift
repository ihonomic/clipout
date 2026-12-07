import Foundation

/// One corrected sentence from a writing correction, as an AI returns it:
/// one tab-separated line per sentence, one cloze per correction.
///
///     Text ⇥ Back Extra ⇥ Sentence ⇥ Tags
///     {{c1::In dieser Sendung geht es::…}} um Heiko. ⇥ Original: …<br>Tipp: … ⇥ In dieser … ⇥ Ausdruck 2026-11-22
public struct CorrectionRow: Codable, Equatable, Sendable {
    /// The corrected sentence with {{c1::answer::hint}} gaps.
    public var text: String
    /// Your original sentence and the tip, shown on the back.
    public var backExtra: String
    /// The corrected sentence without gaps: read aloud for the audio.
    public var sentence: String
    public var tags: [String]

    public init(text: String, backExtra: String, sentence: String, tags: [String]) {
        self.text = text
        self.backExtra = backExtra
        self.sentence = sentence
        self.tags = tags
    }

    /// Each cloze number becomes its own card in Anki.
    public var cardCount: Int { Set(Corrections.gaps(in: text).map(\.number)).count }

    /// The row with these gaps switched off: they stay corrected in the
    /// sentence but get no card, and their numbered tips ("(3) …") and
    /// their error categories go too.
    public func withoutGaps(_ off: Set<Int>) -> CorrectionRow {
        guard !off.isEmpty else { return self }
        var row = self
        row.tags = Corrections.droppingTags(off, from: tags, gaps: Corrections.gaps(in: text).map(\.number))
        row.text = text.replacing(Corrections.gapPattern) { m in
            off.contains(Int(m.1) ?? 1) ? String(m.2) : String(m.0)
        }
        row.backExtra = Corrections.droppingTips(off, from: backExtra)
        return row
    }
}

public enum Corrections {
    public struct Gap: Equatable, Sendable {
        public var number: Int
        public var answer: String
        public var hint: String?
    }

    /// A line that couldn't be read, with its number in the pasted text.
    public struct Problem: Equatable, Sendable {
        public var line: Int
        public var reason: Reason
        public var text: String
    }

    public enum Reason: Equatable, Sendable {
        /// Fewer than three tab-separated columns; copying often turns tabs into spaces.
        case missingColumns
        /// No {{c1::…}} in the first column.
        case noGap
        /// {{ and }} don't pair up.
        case brokenGap
    }

    static let gapPattern = #/\{\{c(\d+)::(.*?)(?:::(.*?))?\}\}/#

    public static func gaps(in text: String) -> [Gap] {
        text.matches(of: gapPattern).map { m in
            Gap(number: Int(m.1) ?? 1, answer: String(m.2), hint: m.3.map(String.init))
        }
    }

    /// The sentence with every gap filled in.
    public static func plain(_ text: String) -> String {
        text.replacing(gapPattern) { String($0.2) }
    }

    /// Reads what the AI returned. Lines starting with # (Anki's import
    /// header) and ``` (the code block around the rows) are skipped.
    public static func parse(_ input: String) -> (rows: [CorrectionRow], problems: [Problem]) {
        var rows: [CorrectionRow] = []
        var problems: [Problem] = []
        for (index, raw) in input.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("```") else { continue }
            let columns = raw.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            func problem(_ reason: Reason) { problems.append(Problem(line: index + 1, reason: reason, text: line)) }
            guard columns.count >= 2 else { problem(.missingColumns); continue }
            let text = columns[0]
            guard text.components(separatedBy: "{{").count == text.components(separatedBy: "}}").count else {
                problem(.brokenGap); continue
            }
            guard !gaps(in: text).isEmpty else { problem(.noGap); continue }
            let sentence = columns.count > 2 && !columns[2].isEmpty ? columns[2] : plain(text)
            let tags = columns.count > 3 ? columns[3].split(whereSeparator: \.isWhitespace).map(String.init) : []
            rows.append(CorrectionRow(text: text, backExtra: columns[1], sentence: sentence, tags: tags))
        }
        return (rows, problems)
    }

    /// The note for one row. Anki runs card HTML with JavaScript, so
    /// everything is escaped; only line breaks and bold/italic/underline
    /// from the back stay HTML.
    public static func note(for row: CorrectionRow, deck: String, audioFile: String?) -> AnkiNote {
        AnkiNote(deckName: deck, modelName: CardModels.correction,
                 fields: [
                     "Text": HTML.escape(row.text),
                     "Back Extra": highlightingTip(keepingSimpleTags(HTML.escape(row.backExtra))),
                     "Sentence": HTML.escape(row.sentence),
                     "Audio": audioFile.map { "[sound:\($0)]" } ?? "",
                 ],
                 tags: ["clipout"] + row.tags)
    }

    /// The error categories a correction is tagged with (German and English prompt).
    public static let categories: Set<String> = [
        "Wortstellung", "Kasus", "Modalverb", "Passiv", "Reflexiv", "FalscherFreund", "Wortschatz",
        "Ausdruck", "TrennbaresVerb", "Rechtschreibung", "Verbform",
        "WordOrder", "Case", "ModalVerb", "Passive", "Reflexive", "FalseFriend", "Vocabulary",
        "Expression", "SeparableVerb", "Spelling", "VerbForm",
    ]

    /// Where a new correction card goes when the deck is sorted into
    /// sub-decks "NN Category" (numbered by size, 01 the biggest): the
    /// sub-deck of the note's rarest category, the one with the highest
    /// number. A category without a sub-deck yet gets the next number.
    /// No category from the list (the AI used another): the sub-deck
    /// `other` ("NN Andere"). No sub-decks at all: the deck itself.
    public static func subDeck(tags: [String], parent: String, decks: [String],
                               other: String = "Andere") -> (deck: String, isNew: Bool) {
        var numbered: [String: Int] = [:]
        for deck in decks where deck.hasPrefix(parent + "::") {
            let rest = deck.dropFirst(parent.count + 2)
            guard let match = rest.wholeMatch(of: #/(\d+) ([^:]+)/#), let number = Int(match.1) else { continue }
            numbered[String(match.2)] = number
        }
        guard !numbered.isEmpty else { return (parent, false) }
        let mine = tags.filter(categories.contains)
        if let rarest = mine.compactMap({ tag in numbered[tag].map { (tag, $0) } }).max(by: { $0.1 < $1.1 }) {
            return ("\(parent)::\(String(format: "%02d", rarest.1)) \(rarest.0)", false)
        }
        let name = mine.first ?? other
        if let number = numbered[name] { return ("\(parent)::\(String(format: "%02d", number)) \(name)", false) }
        let next = (numbered.values.max() ?? 0) + 1
        return ("\(parent)::\(String(format: "%02d", next)) \(name)", true)
    }

    /// Your original word by word, each marked when the correction changed
    /// it: the same comparison the card's back makes (longest common
    /// subsequence of words, ignoring case and punctuation).
    public static func markedOriginal(_ original: String, fixed: String) -> [(word: String, wrong: Bool)] {
        func norm(_ w: Substring) -> String { String(w.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains)) }
        let a = original.split(whereSeparator: \.isWhitespace), an = a.map(norm)
        let b = fixed.split(whereSeparator: \.isWhitespace).map(norm)
        let n = a.count, m = b.count
        var L = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                L[i][j] = !an[i].isEmpty && an[i] == b[j] ? L[i + 1][j + 1] + 1 : max(L[i + 1][j], L[i][j + 1])
            }
        }
        var out: [(word: String, wrong: Bool)] = []
        var i = 0, j = 0
        while i < n {
            if j < m, !an[i].isEmpty, an[i] == b[j] { out.append((String(a[i]), false)); i += 1; j += 1 }
            else if j < m, L[i][j + 1] >= L[i + 1][j] { j += 1 }
            else { out.append((String(a[i]), !an[i].isEmpty)); i += 1 }
        }
        return out
    }

    /// The tags without the categories of these gaps. The categories come one
    /// per gap, in the order of the gaps; when their count doesn't match the
    /// gaps, which belongs to which is unknown and all stay. The date and
    /// "clipout" always stay; a category another gap still has stays too.
    static func droppingTags(_ off: Set<Int>, from tags: [String], gaps: [Int]) -> [String] {
        var numbers: [Int] = []
        for n in gaps where !numbers.contains(n) { numbers.append(n) }
        let kept = tags.filter { $0 == "clipout" || $0.wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil }
        let categories = tags.filter { !kept.contains($0) }
        guard categories.count == numbers.count else { return tags }
        var result: [String] = []
        for (n, category) in zip(numbers, categories) where !off.contains(n) && !result.contains(category) {
            result.append(category)
        }
        return result + kept
    }

    /// Removes the numbered tips of these gaps; without any left, the whole
    /// "<br>Tipp: …". Unnumbered tips belong to the sentence and stay.
    static func droppingTips(_ off: Set<Int>, from back: String) -> String {
        guard let label = back.firstMatch(of: #/(?i)(<br\s*\/?>)?\s*\b(tipp?|tip):\s*(?=\(\d+\))/#) else { return back }
        let body = back[label.range.upperBound...]
        let kept = body.matches(of: #/\((\d+)\)\s*(.*?)\s*(?=\(\d+\)|$)/#)
            .filter { !off.contains(Int($0.1) ?? 0) }
            .map { "(\($0.1)) \($0.2)" }
        let head = String(back[..<label.range.lowerBound])
        return kept.isEmpty ? head : head + label.output.0 + kept.joined(separator: " ")
    }

    /// "Original: …<br>Tipp: …" → the tip in a span the card shows in red.
    public static func highlightingTip(_ html: String) -> String {
        guard !html.contains("class=\"tip\""),
              let start = html.firstMatch(of: #/(?i)\b(tipp?|tip):/#)?.range.lowerBound else { return html }
        return html[..<start] + "<span class=\"tip\">" + html[start...] + "</span>"
    }

    private static func keepingSimpleTags(_ escaped: String) -> String {
        escaped.replacing(#/(?i)&lt;(\/?)(br|b|i|u)\s*\/?&gt;/#) { "<\($0.1)\($0.2.lowercased())>" }
    }
}
