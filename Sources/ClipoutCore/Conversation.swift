import Foundation

/// The conversation in the writing editor: the AI plays a scene (or just
/// talks about a topic) and keeps it going with one question at a time.
public enum Conversation {
    public struct Turn: Equatable, Sendable {
        public var fromAI: Bool
        public var text: String

        public init(fromAI: Bool, text: String) {
            self.fromAI = fromAI
            self.text = text
        }
    }

    /// How the AI addresses you.
    public enum Address: String, CaseIterable, Sendable {
        /// As the scene would have it (a doctor says "Sie", a colleague "du").
        case scene, du, sie
    }

    /// `role`: who the AI plays in a scene; nil for a free topic.
    /// `level`: how hard the AI's German is (A2, B1, B2).
    public static func systemPrompt(topic: String, role: String?, learn: String,
                                    level: String = "B1", address: Address = .scene) -> String {
        let part = role.map { "Du spielst in dieser Szene die Rolle: \($0). Bleib in deiner Rolle." }
            ?? "Du bist ein freundlicher Gesprächspartner und unterhältst dich über das Thema."
        let addressing = switch address {
        case .scene: ""
        case .du: "\n- Duze den Lerner."
        case .sie: "\n- Sieze den Lerner."
        }
        return """
        Du führst ein Gespräch auf \(learn) mit einem Lerner (Niveau \(level)). Thema: \(topic).
        \(part)
        - Schreib einfaches, natürliches \(learn) auf \(level)-Niveau, so wie Muttersprachler im Alltag sprechen.\(addressing)
        - Antworte kurz: höchstens drei Sätze.
        - Reagiere auf den Inhalt dessen, was der Lerner schreibt, nicht auf seine Fehler. Korrigiere nichts.
        - Stell am Ende genau eine Frage, damit das Gespräch weitergeht.
        - Sprich den Lerner nicht mit „Herr“ oder „Frau“ an: Du kennst sein Geschlecht nicht. Nimm nur den Namen oder gar keine Anrede, außer er sagt selbst, wie er angesprochen werden möchte.
        - Antworte nur mit deinem Gesprächsbeitrag, ohne Namen davor, ohne Anführungszeichen, ohne Erklärungen.
        """
    }

    /// The conversation so far and what to do now.
    public static func userPrompt(_ turns: [Turn]) -> String {
        let said = turns.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !turns.isEmpty else { return "Beginne das Gespräch mit einer kurzen Begrüßung und einer Frage." }
        let transcript = zip(turns, said).filter { !$0.1.isEmpty }
            .map { ($0.0.fromAI ? "Du: " : "Lerner: ") + $0.1 }
            .joined(separator: "\n")
        return "Bisheriges Gespräch:\n\(transcript)\n\nSchreib jetzt deinen nächsten Beitrag."
    }

    /// The reply without a speaker name, quotes or surrounding space.
    public static func clean(_ reply: String) -> String {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacing(#/^(Du|KI|AI|Assistent|Assistant)\s*:\s*/#.ignoresCase(), with: "")
        if text.count > 1, let first = text.first, let last = text.last,
           (first == "\"" && last == "\"") || (first == "„" && (last == "“" || last == "\"")) {
            text = String(text.dropFirst().dropLast())
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
