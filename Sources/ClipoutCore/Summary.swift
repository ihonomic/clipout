import Foundation

/// Summarizing in the writing editor: the AI writes a short text, you read
/// it and summarize it line by line (each line is checked for grammar only).
public enum Summary {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case story, scene, news

        var prompt: String {
            switch self {
            case .story: "eine kurze Geschichte mit einem Anfang, einem Problem und einem Ende"
            case .scene: "eine Alltagsszene (z. B. beim Einkaufen, im Zug, bei der Arbeit), erzählt als kurzer Text"
            case .news: "eine kurze, erfundene Zeitungsnachricht im Stil einer Lokalzeitung"
            }
        }
    }

    public enum Length: String, Codable, CaseIterable, Sendable {
        case short, medium, long

        public var words: Int {
            switch self {
            case .short: 80
            case .medium: 150
            case .long: 250
            }
        }
    }

    /// `level`: how hard the text's language is (A2, B1, B2).
    public static func systemPrompt(kind: Kind, length: Length, learn: String, level: String = "B1") -> String {
        """
        Du schreibst Lesetexte auf \(learn) für einen Lerner (Niveau \(level)). Der Lerner liest den Text und fasst ihn danach in eigenen Worten zusammen.
        - Schreib \(kind.prompt).
        - Etwa \(length.words) Wörter.
        - Einfaches, natürliches \(learn) auf \(level)-Niveau, so wie Muttersprachler schreiben.
        - Der Text braucht klare Hauptpunkte (wer, was, wo, warum), damit man ihn gut zusammenfassen kann.
        - Wähl jedes Mal ein anderes Thema und andere Namen.
        - Antworte nur mit dem Text: ohne Überschrift, ohne Anführungszeichen, ohne Erklärungen.
        """
    }

    public static let userPrompt = "Schreib jetzt den Text."
}
