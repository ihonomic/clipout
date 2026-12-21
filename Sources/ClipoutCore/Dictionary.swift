import Foundation

/// A word and its meanings, for the back of the card.
public struct WordExplanation: Codable, Equatable, Sendable {
    /// The word as it appeared in the sentence.
    public var word: String
    /// The dictionary form, when it differs ("Abstimmungen" → "Abstimmung").
    public var lemma: String?
    /// Wiktionary's meanings of the bare word.
    public var definitions: [String]
    /// The AI's explanation in the sentence's sense, with the parts that
    /// belong to it: "sich mit etwas abfinden = to accept something you don't
    /// really like".
    public var phrase: String?

    public init(word: String, lemma: String? = nil, definitions: [String], phrase: String? = nil) {
        self.word = word
        self.lemma = lemma
        self.definitions = definitions
        self.phrase = phrase
    }

    /// "<b>abfinden</b>: sich mit etwas abfinden = …" with Wiktionary's
    /// meanings small below; without the AI's line, "<b>Abstimmungen
    /// (Abstimmung)</b>: vote; co-ordination", as card HTML.
    public var html: String {
        let head = lemma.map { "\(HTML.escape(word)) (\(HTML.escape($0)))" } ?? HTML.escape(word)
        let dictionary = definitions.map(HTML.escape).joined(separator: "; ")
        guard let phrase else { return "<b>\(head)</b>: " + dictionary }
        return "<b>\(head)</b>: " + HTML.escape(phrase)
            + (dictionary.isEmpty ? "" : "<br><small>Wiktionary: \(dictionary)</small>")
    }
}

/// Asks the AI what a word means in its sentence, as one line a learner
/// remembers: "sich mit etwas abfinden = to accept something you don't really like".
public enum WordInContext {
    /// `simple`: the meaning in easy words of the language being learned
    /// ("etwas verlegen = etwas irgendwohin legen und dann nicht mehr wissen,
    /// wo es ist") instead of in your own.
    public static func systemPrompt(learn: String, mine: String, simple: Bool = false) -> String {
        let meaning = simple
            ? """
            - <Bedeutung>: in einfachem \(learn) mit leichten Alltagswörtern (Niveau A2–B1), so wie man es einem Freund \
            erklärt, passend zur Bedeutung im Satz. Nicht in eine andere Sprache übersetzen, kein Synonym, das schwerer ist \
            als das Wort selbst. Keine Liste von Wörterbuchbedeutungen, keine Anführungszeichen.
            Beispiel: etwas verlegen = etwas irgendwohin legen und dann nicht mehr wissen, wo es ist
            """
            : """
            - <Bedeutung>: kurz und einfach auf \(mine), so wie man es einem Freund erklärt, passend zur Bedeutung im Satz. \
            Keine Liste von Wörterbuchbedeutungen, keine Anführungszeichen.
            Beispiel: sich mit etwas abfinden = to accept something you don't really like
            """
        return """
        Du erklärst jemandem, der \(learn) lernt, ein Wort aus einem Satz.
        Antworte mit genau einer Zeile in dieser Form, sonst nichts:
        <Ausdruck> = <Bedeutung>
        - <Ausdruck>: die Grundform, so wie das Wort in diesem Satz gebraucht wird, mit allem, was fest dazugehört: \
        reflexives Pronomen, Präposition mit „etwas“ oder „jemandem“, abgetrennte Vorsilbe; bei Nomen mit Artikel. \
        Beispiele: „sich mit etwas abfinden“, „auf jemanden warten“, „die Niederlage“.

        """ + meaning
    }

    public static func userPrompt(word: String, sentence: String) -> String {
        "Satz: \(sentence)\nWort: \(word)"
    }

    /// The first line of the reply, without quotes, bullets or markdown; nil when empty.
    public static func parse(_ reply: String) -> String? {
        let line = reply.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("```") }
        guard var line else { return nil }
        line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: #"^([-*•]\s*)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"„“”'« »").union(.whitespaces))
        return line.isEmpty ? nil : line
    }
}

/// Translating the card's sentence with an AI (Claude): Apple's on-device
/// translation often misses the sense ("die geschwollen daherreden" → "who are swollen").
public enum SentenceTranslation {
    public static func systemPrompt(from learn: String, to mine: String) -> String {
        """
        Du übersetzt einen Satz von \(learn) nach \(mine) für eine Lernkarte.
        - Übersetze sinngemäß und natürlich, so wie ein Muttersprachler es sagen würde, nicht Wort für Wort. \
        Redewendungen und Umgangssprache gibst du mit der passenden Wendung wieder.
        - Ist der Satz unvollständig (ein Ausschnitt), übersetze ihn genauso unvollständig.
        - Antworte nur mit der Übersetzung: keine Erklärung, keine Anführungszeichen, keine Alternativen.
        """
    }

    /// The reply as one line, without code fences, markdown or surrounding quotes; nil when empty.
    public static func parse(_ reply: String) -> String? {
        let text = reply.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
            .joined(separator: " ")
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"„“”«»").union(.whitespaces))
        return text.isEmpty ? nil : text
    }
}

/// Reads the English Wiktionary REST API
/// (en.wiktionary.org/api/rest_v1/page/definition/<word>).
public enum Wiktionary {
    public struct Parsed: Equatable {
        public var definitions: [String]
        /// Set when the entry is only an inflected form ("plural of Abstimmung").
        public var lemma: String?
    }

    private struct Entry: Decodable {
        struct Definition: Decodable {
            let definition: String
        }
        let partOfSpeech: String?
        let definitions: [Definition]
    }

    public static func url(for word: String) -> URL? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        guard let path = word.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://en.wiktionary.org/api/rest_v1/page/definition/\(path)")
    }

    /// Meanings in `language` (e.g. "de"). Inflected forms carry no meaning of
    /// their own, only a link to the lemma, which the caller then looks up.
    public static func parse(_ data: Data, language: String, limit: Int = 3) -> Parsed? {
        guard let all = try? JSONDecoder().decode([String: [Entry]].self, from: data),
              let entries = all[language] else { return nil }
        var definitions: [String] = []
        var lemma: String?
        for entry in entries {
            for item in entry.definitions {
                let raw = item.definition
                if raw.contains("form-of-definition") {
                    if lemma == nil { lemma = lemmaLink(in: raw) }
                    continue
                }
                let text = plainText(raw)
                if !text.isEmpty && !definitions.contains(text) {
                    definitions.append(text)
                }
            }
        }
        if definitions.isEmpty && lemma == nil { return nil }
        return Parsed(definitions: Array(definitions.prefix(limit)), lemma: lemma)
    }

    static func lemmaLink(in html: String) -> String? {
        let pattern = #"form-of-definition-link.*?<a [^>]*title="([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else { return nil }
        return decodeEntities(String(html[range]))
    }

    static func plainText(_ html: String) -> String {
        // Wiktionary puts <style> blocks (TemplateStyles) inside some
        // definitions; without this their CSS ended up in the explanation.
        let noStyles = html.replacingOccurrences(of: "(?is)<(style|script)\\b[^>]*>.*?</\\1\\s*>", with: "",
                                                 options: .regularExpression)
        let noTags = noStyles.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeEntities(noTags)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
