import Foundation

/// What the live writing editor learned about one line.
public enum LineCheck: Codable, Equatable, Sendable {
    /// Already right: a green tick.
    case correct
    /// The corrected sentence; `row` is the Anki card, nil when the AI
    /// marked no gap (then there is nothing to send).
    case corrected(sentence: String, row: CorrectionRow?)
}

/// How exactly a sentence must match: for the AI's check and for practice.
public enum Strictness: String, CaseIterable, Sendable {
    /// Only the words count (letters, numbers, umlauts); punctuation,
    /// capitals and accents on foreign letters don't.
    case relaxed
    /// Also capitals (except the first letter) and every accent.
    case normal
    /// Everything: punctuation and the first letter too. Spacing, the kind
    /// of dash or quote and emoji still don't count.
    case strict
}

/// The live writing editor checks each line on its own: the instructions for
/// the AI (Claude Code or Ollama) and reading its JSON reply. The rules are
/// those of `CorrectionPrompt`, for one sentence at a time.
public enum LiveCheck {
    public static let categories = ["Wortstellung", "Kasus", "Modalverb", "Passiv", "Reflexiv", "FalscherFreund",
                                    "Wortschatz", "Ausdruck", "TrennbaresVerb", "Rechtschreibung", "Verbform"]

    /// `learn`: the language you write in; `mine`: the one the hints explain in;
    /// `level`: of the native-speaker version; `gaps`: at most this many per sentence.
    /// `spoken`: the line is what speech recognition made of what you said.
    public static func systemPrompt(learn: String, mine: String, level: String = "B2",
                                    strictness: Strictness = .relaxed, gaps: Int = 2, spoken: Bool = false) -> String {
        let gaps = min(max(gaps, 1), 3)
        let numbers = (1...gaps).map { "c\($0)" }.joined(separator: ", ")
        let which = gaps == 1 ? "der wichtigste Unterschied" : "die \(gaps) wichtigsten Unterschiede"
        let counts: String
        switch strictness {
        case .relaxed:
            counts = "Satzzeichen (Kommas, Punkte, Fragezeichen …) und Groß- und Kleinschreibung zählen nicht: Unterscheidet sich der Satz nur darin, ist er korrekt."
        case .normal:
            counts = "Satzzeichen zählen nicht, Groß- und Kleinschreibung (außer am Satzanfang) und Akzente zählen."
        case .strict:
            counts = "Alles zählt: auch Satzzeichen (vor allem Kommas) und Groß- und Kleinschreibung."
        }
        return """
        Du bist Sprachlehrer für \(learn). Ein Lerner (Niveau B1) denkt oft in seiner Muttersprache und übersetzt wörtlich. Du schreibst seinen Satz so, wie ein Muttersprachler denselben Gedanken im Alltag wirklich sagen würde: idiomatisch, natürlich, \(level)-Niveau, gleiche Bedeutung. Nicht nur Fehler korrigieren: Wörtlich übersetzte oder steife Formulierungen ersetzt du durch die Ausdrücke, die Muttersprachler benutzen (z. B. „Das ist mir zu kleinlich.“ statt „Die Korrektur achtet zu sehr auf Kleinigkeiten.“).
        Antworte nur mit JSON, ohne Codeblock und ohne weiteren Text:
        {"korrekt": false, "satz": "...", "text": "...", "tipp": "...", "tags": ["..."]}
        - korrekt: true, wenn ein Muttersprachler es genau so sagen würde. \(counts) Dann: satz = der Satz unverändert, text = "", tipp = "", tags = [].
        - satz: der Satz, wie ein Muttersprachler ihn sagen würde.
        - text: genau derselbe korrigierte Satz, aber \(which) zum Satz des Lerners (Fehler oder Stellen, die ein Muttersprachler anders sagt) als Lücke {{c1::korrekte Form::Bedeutung auf \(mine) · Grammatikregel}}. Höchstens \(gaps) Lücke\(gaps == 1 ? "" : "n") (\(numbers)), höchstens 3 Wörter pro Lücke. Keine Lücke für Artikel, Adjektivendungen, Deklination, Groß- und Kleinschreibung, Tippfehler oder Umlaute: die korrigierst du nur im Satz. Bei Wortstellungsfehlern nennt der Hinweis die Wörter der Lücke in der Grundform, alphabetisch. Der Hinweis nach :: verrät die Antwort nicht.
        - tipp: nur für Lücken, deren Hinweis nicht reicht: "(1) … (2) …", eine einfache, klare Begründung in ganzen Sätzen auf \(learn), auch warum ein Muttersprachler es so sagt. Sonst "".
        - tags: je Lücke eine Fehlerart, in der Reihenfolge der Lücken (c1, c2, …), auch wenn sich eine wiederholt, aus dieser Liste: \(categories.joined(separator: " "))\(spoken ? spokenNote : "")
        """
    }

    /// Spoken lines: what the recognition misheard is not the learner's mistake.
    static let spokenNote = """

        Der Satz wurde gesprochen und von einer automatischen Spracherkennung aufgeschrieben.
        - Wörter, die die Erkennung offensichtlich falsch gehört hat (gleich oder ähnlich klingend, z. B. „Partie“ statt „Party“, „geschenkt“ statt „gebracht“, wenn es nicht passt), sind keine Fehler des Lerners: Im Satz ersetzt du sie durch das gemeinte Wort, aber ohne Lücke und ohne Tipp.
        - Ist der Satz bis auf solche Erkennungsfehler richtig, ist er korrekt.
        - Satzzeichen und Groß- und Kleinschreibung setzt die Erkennung: Sie zählen nie.
        - Endungen, die man beim Sprechen kaum hört (-e/-en, -em, -es: „mache/machen“, „wollte/wollten“, „nächste/nächstes“), und Zahlen als Ziffern („10:00“ statt „zehn“) sind Sache der Erkennung: Im Satz richtig schreiben, aber nie als Fehler zählen.
        Es ist gesprochene Sprache, kein geschriebener Text. Sei nicht pingelig:
        - Füllwörter, Wiederholungen und Neuanfänge („ja so“, „also“, „äh“, „und dann“, ein Satz, der mit „und“ beginnt) sind normal beim Sprechen: Lass sie im Satz stehen oder lass sie weg, aber nie als Fehler.
        - Was Muttersprachler im Gespräch so sagen, ist korrekt, auch wenn man es anders schreiben würde: Perfekt statt Präteritum („gestern hat es eine Party gegeben“), „hab“, „'s“, „nen“.
        - Korrigiere nur echte Fehler, die ein Muttersprachler beim Zuhören bemerken würde (Verbform, Wortstellung, Kasus, falsches Wort). Formuliere den Satz nicht schöner oder idiomatischer um, wenn er so verständlich und richtig ist.
        - Lücken nur für diese echten Fehler.
        """

    /// The line to check, after the lines before it (context only).
    public static func userPrompt(line: String, before: [String]) -> String {
        let context = before.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.suffix(3)
        let head = context.isEmpty ? "" : "Vorher geschrieben (nur zum Verständnis, nicht korrigieren):\n"
            + context.joined(separator: "\n") + "\n\n"
        return head + "Korrigiere diesen Satz:\n" + line
    }

    private struct Reply: Decodable {
        var korrekt: Bool?
        var satz: String?
        var text: String?
        var tipp: String?
        var tags: [String]?
    }

    private static func decode(_ reply: String) -> Reply? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: Data(reply[start...end].utf8))
    }

    /// Reads the AI's reply; nil if it holds no usable JSON. Models wrap the
    /// JSON in a code block now and then, so the text between the first {
    /// and the last } is read.
    public static func parse(_ reply: String, original: String, date: String,
                             strictness: Strictness = .relaxed, maxGaps: Int = 3) -> LineCheck? {
        guard let answer = decode(reply) else { return nil }
        let original = original.trimmingCharacters(in: .whitespaces)
        // Small models sometimes leave gap markup in the plain sentence.
        let sentence = Corrections.plain(answer.satz ?? "").trimmingCharacters(in: .whitespaces)
        if answer.korrekt == true || sentence.isEmpty || onlyTrifles(sentence, original, strictness) {
            return .correct
        }

        var row: CorrectionRow?
        let text = (answer.text ?? "").trimmingCharacters(in: .whitespaces)
        if !Corrections.gaps(in: text).isEmpty, same(Corrections.plain(text), sentence) {
            let tip = (answer.tipp ?? "").trimmingCharacters(in: .whitespaces)
            let tags = (answer.tags ?? []).filter(categories.contains)
            row = CorrectionRow(text: text,
                                backExtra: "Original: \(original)" + (tip.isEmpty ? "" : "<br>Tipp: \(tip)"),
                                sentence: sentence, tags: tags + [date])
            // More gaps than wanted: the extra ones stay corrected, without a card.
            let extra = Set(Corrections.gaps(in: text).map(\.number).filter { $0 > maxGaps })
            row = row?.withoutGaps(extra)
        }
        return .corrected(sentence: sentence, row: row)
    }

    /// A practice attempt counts when it matches the corrected sentence
    /// as exactly as `strictness` asks.
    /// `spoken`: the attempt is what speech recognition heard; see `spokenKey`.
    public static func matches(_ attempt: String, _ sentence: String, _ strictness: Strictness = .relaxed,
                               spoken: Bool = false) -> Bool {
        guard spoken else { return onlyTrifles(attempt, sentence, strictness) }
        let a = spokenWords(attempt), b = spokenWords(sentence)
        if alignsSpoken(a, b) { return true }
        // Not picky: close enough as a whole (about 4 letters in 5 right) counts.
        let x = Array(a.map(spokenKey).joined()), y = Array(b.map(spokenKey).joined())
        return editDistance(x, y) <= max(2, y.count / 5)
    }

    /// The words as heard, before `spokenKey`.
    private static func spokenWords(_ s: String) -> [String] {
        let s = s.replacing(#/(\d{1,2}):00\b/#) { String($0.1) }
        return tokens(s, .relaxed).map(\.key)
    }

    /// Word by word, but recognition may split a compound or join words:
    /// "Daten Volumen" for "Datenvolumen" counts (up to 3 words as one).
    static func alignsSpoken(_ a: [String], _ b: [String]) -> Bool {
        var memo: [Int: Bool] = [:]
        func from(_ i: Int, _ j: Int) -> Bool {
            if i == a.count || j == b.count { return i == a.count && j == b.count }
            let index = i * (b.count + 1) + j
            if let known = memo[index] { return known }
            var found = false
            search: for n in 1...3 where i + n <= a.count {
                for m in 1...3 where j + m <= b.count && (n == 1 || m == 1) {
                    let x = spokenKey(a[i..<i + n].joined()), y = spokenKey(b[j..<j + m].joined())
                    if soundsAlike(x, y), from(i + n, j + m) { found = true; break search }
                }
            }
            memo[index] = found
            return found
        }
        return from(0, 0)
    }

    /// Spoken words the recognition may have heard slightly wrong: a long
    /// word (5 letters or more) one letter off still counts ("klinge" for
    /// "klingel"). Short words must match: "dir" for "dich" is a mistake.
    static func soundsAlike(_ x: String, _ y: String) -> Bool {
        if x == y { return true }
        // Long compounds are heard wrong more easily: two letters off ("Datavolumen").
        let allowed = min(x.count, y.count) >= 10 ? 2 : 1
        guard min(x.count, y.count) >= 5, abs(x.count - y.count) <= allowed else { return false }
        return editDistance(Array(x), Array(y)) <= allowed
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var previous = row[0]
            row[0] = i
            for j in 1...max(b.count, 1) where !b.isEmpty {
                let current = row[j]
                row[j] = a[i - 1] == b[j - 1] ? previous : min(previous, row[j], row[j - 1]) + 1
                previous = current
            }
        }
        return row[b.count]
    }

    /// Equal apart from what `strictness` lets pass: not worth a correction
    /// (or a practice). Relaxed: words, endings and umlauts still count.
    public static func onlyTrifles(_ a: String, _ b: String, _ strictness: Strictness = .relaxed) -> Bool {
        tokens(a, strictness).map(\.key) == tokens(b, strictness).map(\.key)
    }

    /// The words only: letters and numbers in lower case. Everything else
    /// (punctuation, hyphens and dashes, quotes, symbols like € % &, emoji)
    /// is left out; the apostrophe in "geht's" stays.
    static func words(_ s: String) -> String {
        let kept = s.lowercased().map { character -> Character in
            character == "'" || character.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.contains)
                ? character : " "
        }
        return String(kept).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The sentence as compared: each token as written (for hints) and
    /// the form that must match.
    static func tokens(_ s: String, _ strictness: Strictness, spoken: Bool = false) -> [(shown: String, key: String)] {
        if spoken {
            // "10:00 Uhr" is said "zehn Uhr".
            let s = s.replacing(#/(\d{1,2}):00\b/#) { String($0.1) }
            return tokens(s, .relaxed).map { ($0.shown, spokenKey($0.key)) }
        }
        if strictness == .strict {
            // Space before , . ! ? ; : doesn't make a token of its own.
            let joined = s.replacing(#/\s+([,.!?;:])/#) { String($0.1) }
            return joined.split(whereSeparator: \.isWhitespace).compactMap { piece in
                let key = strictForm(String(piece))
                return key.isEmpty ? nil : (String(piece), key)
            }
        }
        var result: [(shown: String, key: String)] = []
        for piece in s.split(whereSeparator: \.isWhitespace) {
            // Words inside the piece: "KI-Modell" is "KI" and "Modell".
            let parts = String(piece.map { c -> Character in
                c == "'" || c.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.contains) ? c : " "
            }).split(separator: " ").map(String.init)
            for word in parts {
                let key: String
                if strictness == .relaxed {
                    key = foldForeign(word.lowercased())
                } else {
                    // The first letter of the sentence doesn't count.
                    key = result.isEmpty ? word.prefix(1).lowercased() + word.dropFirst() : word
                }
                result.append((word, key))
            }
        }
        return result
    }

    /// What speech recognition can't tell apart: a number as digits or as a
    /// word, and endings you hardly hear (mache/machen, wollte/wollten,
    /// nächste/nächstes, eine/einem).
    static func spokenKey(_ key: String) -> String {
        if let number = numbers[key] { return number }
        if key.count > 3, key.dropLast().hasSuffix("e"), let last = key.last, "nms".contains(last) {
            return String(key.dropLast())
        }
        return key
    }

    private static let numbers: [String: String] = [
        "null": "0", "eins": "1", "zwei": "2", "drei": "3", "vier": "4", "fünf": "5", "sechs": "6",
        "sieben": "7", "acht": "8", "neun": "9", "zehn": "10", "elf": "11", "zwölf": "12",
        "dreizehn": "13", "vierzehn": "14", "fünfzehn": "15", "sechzehn": "16", "siebzehn": "17",
        "achtzehn": "18", "neunzehn": "19", "zwanzig": "20", "dreißig": "30", "hundert": "100",
    ]

    /// A token for the strict comparison: one kind of dash and quote,
    /// emoji and pictographs left out.
    private static func strictForm(_ piece: String) -> String {
        var out = ""
        for c in piece {
            if "‐‑‒–—−".contains(c) { out.append("-") }
            else if "„“”«»\"".contains(c) { out.append("\"") }
            else if "‚‘’`".contains(c) { out.append("'") }
            else if c.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.properties.generalCategory == .otherSymbol }) { continue }
            else { out.append(c) }
        }
        return out
    }

    /// Accents on letters German doesn't have are dropped (Sánchez =
    /// Sanchez); ä, ö, ü and ß stay.
    private static func foldForeign(_ s: String) -> String {
        s.map { "äöüÄÖÜß".contains($0) ? String($0) : String($0).folding(options: .diacriticInsensitive, locale: nil) }
            .joined()
    }

    /// What a practice try got wrong, word by word: words of the sentence
    /// that are missing, words that are too many, and words written
    /// differently (shown as they are in the sentence).
    public struct Difference: Equatable, Sendable {
        public var missing: [String] = []
        public var extra: [String] = []
        public var changed: [(wrote: String, should: String)] = []

        public static func == (a: Difference, b: Difference) -> Bool {
            a.missing == b.missing && a.extra == b.extra
                && a.changed.map { [$0.wrote, $0.should] } == b.changed.map { [$0.wrote, $0.should] }
        }
    }

    public static func difference(_ attempt: String, _ sentence: String,
                                  _ strictness: Strictness = .relaxed, spoken: Bool = false) -> Difference {
        let a = tokens(attempt, strictness, spoken: spoken), b = tokens(sentence, strictness, spoken: spoken)
        func equal(_ x: String, _ y: String) -> Bool { spoken ? soundsAlike(x, y) : x == y }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = equal(a[i].key, b[j].key) ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        // Walk the alignment; a run of extra words next to a run of missing
        // ones is one word (or phrase) written differently.
        var result = Difference()
        var extraRun: [String] = [], missingRun: [String] = []
        func flush() {
            if !extraRun.isEmpty, !missingRun.isEmpty {
                result.changed.append((extraRun.joined(separator: " "), missingRun.joined(separator: " ")))
            } else {
                if !extraRun.isEmpty { result.extra.append(extraRun.joined(separator: " ")) }
                if !missingRun.isEmpty { result.missing.append(missingRun.joined(separator: " ")) }
            }
            extraRun = []; missingRun = []
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, equal(a[i].key, b[j].key) {
                flush(); i += 1; j += 1
            } else if j < b.count, i == a.count || table[i][j + 1] >= table[i + 1][j] {
                missingRun.append(b[j].shown); j += 1
            } else {
                extraRun.append(a[i].shown); i += 1
            }
        }
        flush()
        return result
    }

    /// Equal apart from spacing and accents on letters German doesn't have
    /// (Sánchez = Sanchez); ä, ö, ü and ß still count.
    static func same(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            let spaced = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return spaced.map { "äöüÄÖÜß".contains($0) ? String($0) : String($0).folding(options: .diacriticInsensitive, locale: nil) }
                .joined()
        }
        return norm(a) == norm(b)
    }
}
