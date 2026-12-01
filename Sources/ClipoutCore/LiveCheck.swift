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
        - korrekt: true, wenn ein Muttersprachler es genau so sagen würde. Ein kleiner Anfangsbuchstabe am Satzanfang und ein fehlender Punkt, Ausrufe- oder Fragezeichen am Ende sind keine Fehler: Solche Sätze sind korrekt. Dann: satz = der Satz unverändert, text = "", tipp = "", tags = [].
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

    /// A practice attempt counts when it is the corrected sentence: spacing
    /// and the mark at the very end aside; capitals, umlauts and commas count.
    public static func matches(_ attempt: String, _ sentence: String) -> Bool {
        func core(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespaces)
                .replacing(#/[.!?…]+\s*$/#, with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        return same(core(attempt), core(sentence))
    }

    /// Equal apart from spacing, the first letter's case and the mark at
    /// the end: not worth a correction (or a practice).
    public static func onlyTrifles(_ a: String, _ b: String) -> Bool {
        func core(_ s: String) -> String {
            let text = s.trimmingCharacters(in: .whitespaces)
                .replacing(#/[.!?…]+\s*$/#, with: "")
                .trimmingCharacters(in: .whitespaces)
            return text.prefix(1).lowercased() + text.dropFirst()
        }
        return same(core(a), core(b))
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
