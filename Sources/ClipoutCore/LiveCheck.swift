import Foundation

/// What the live writing editor learned about one line.
public enum LineCheck: Codable, Equatable, Sendable {
    /// Already right: a green tick.
    case correct
    /// The corrected sentence; `row` is the Anki card, nil when the AI
    /// marked no gap (then there is nothing to send).
    case corrected(sentence: String, row: CorrectionRow?)
}

/// The live writing editor checks each line on its own: the instructions for
/// the AI (Claude Code or Ollama) and reading its JSON reply. The rules are
/// those of `CorrectionPrompt`, for one sentence at a time.
public enum LiveCheck {
    public static let categories = ["Wortstellung", "Kasus", "Modalverb", "Passiv", "Reflexiv", "FalscherFreund",
                                    "Wortschatz", "Ausdruck", "TrennbaresVerb", "Rechtschreibung", "Verbform"]

    /// `learn`: the language you write in; `mine`: the one the hints explain in.
    public static func systemPrompt(learn: String, mine: String) -> String {
        """
        Du bist Sprachlehrer für \(learn). Ein Lerner (Niveau B1) denkt oft in seiner Muttersprache und übersetzt wörtlich. Du schreibst seinen Satz so, wie ein Muttersprachler denselben Gedanken im Alltag wirklich sagen würde: idiomatisch, natürlich, B2-Niveau, gleiche Bedeutung. Nicht nur Fehler korrigieren: Wörtlich übersetzte oder steife Formulierungen ersetzt du durch die Ausdrücke, die Muttersprachler benutzen (z. B. „Das ist mir zu kleinlich.“ statt „Die Korrektur achtet zu sehr auf Kleinigkeiten.“).
        Antworte nur mit JSON, ohne Codeblock und ohne weiteren Text:
        {"korrekt": false, "satz": "...", "text": "...", "tipp": "...", "tags": ["..."]}
        - korrekt: true, wenn ein Muttersprachler es genau so sagen würde. Satzzeichen (Kommas, Punkte, Fragezeichen …) und Groß- und Kleinschreibung zählen nicht: Unterscheidet sich der Satz nur darin, ist er korrekt. Dann: satz = der Satz unverändert, text = "", tipp = "", tags = [].
        - satz: der Satz, wie ein Muttersprachler ihn sagen würde.
        - text: genau derselbe korrigierte Satz, aber die zwei wichtigsten Unterschiede zum Satz des Lerners (Fehler oder Stellen, die ein Muttersprachler anders sagt) als Lücke {{c1::korrekte Form::Bedeutung auf \(mine) · Grammatikregel}}. Höchstens 2 Lücken (c1, c2), höchstens 3 Wörter pro Lücke. Keine Lücke für Artikel, Adjektivendungen, Deklination, Groß- und Kleinschreibung, Tippfehler oder Umlaute: die korrigierst du nur im Satz. Bei Wortstellungsfehlern nennt der Hinweis die Wörter der Lücke in der Grundform, alphabetisch. Der Hinweis nach :: verrät die Antwort nicht.
        - tipp: nur für Lücken, deren Hinweis nicht reicht: "(1) … (2) …", eine einfache, klare Begründung in ganzen Sätzen auf \(learn), auch warum ein Muttersprachler es so sagt. Sonst "".
        - tags: Fehlerarten aus dieser Liste: \(categories.joined(separator: " "))
        """
    }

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
    public static func parse(_ reply: String, original: String, date: String) -> LineCheck? {
        guard let answer = decode(reply) else { return nil }
        let original = original.trimmingCharacters(in: .whitespaces)
        // Small models sometimes leave gap markup in the plain sentence.
        let sentence = Corrections.plain(answer.satz ?? "").trimmingCharacters(in: .whitespaces)
        if answer.korrekt == true || sentence.isEmpty || onlyTrifles(sentence, original) { return .correct }

        var row: CorrectionRow?
        let text = (answer.text ?? "").trimmingCharacters(in: .whitespaces)
        if !Corrections.gaps(in: text).isEmpty, same(Corrections.plain(text), sentence) {
            let tip = (answer.tipp ?? "").trimmingCharacters(in: .whitespaces)
            let tags = (answer.tags ?? []).filter(categories.contains)
            row = CorrectionRow(text: text,
                                backExtra: "Original: \(original)" + (tip.isEmpty ? "" : "<br>Tipp: \(tip)"),
                                sentence: sentence, tags: tags + [date])
        }
        return .corrected(sentence: sentence, row: row)
    }

    /// A practice attempt counts when its words are those of the corrected
    /// sentence: punctuation and capitals aside, umlauts included.
    public static func matches(_ attempt: String, _ sentence: String) -> Bool {
        onlyTrifles(attempt, sentence)
    }

    /// Equal apart from punctuation, capitals and spacing: not worth a
    /// correction (or a practice). Words, endings and umlauts still count.
    public static func onlyTrifles(_ a: String, _ b: String) -> Bool {
        same(words(a), words(b))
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

    public static func difference(_ attempt: String, _ sentence: String) -> Difference {
        // Words as written (for showing) next to their comparable form.
        func split(_ s: String) -> [(shown: String, key: String)] {
            s.split(whereSeparator: \.isWhitespace).compactMap { piece in
                let key = words(String(piece))
                guard !key.isEmpty else { return nil }
                let shown = String(piece).trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                return (shown.isEmpty ? key : shown, key)
            }
        }
        let a = split(attempt), b = split(sentence)
        func equal(_ x: String, _ y: String) -> Bool { same(x, y) }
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
