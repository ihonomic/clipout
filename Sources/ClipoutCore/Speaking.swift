import Foundation

/// Speaking freely: the AI sets a task (a situation to answer to) and how
/// long you get; afterwards it rates what was recognized of your answer.
public enum Speaking {
    // MARK: Task

    /// `seconds`: the time set in Settings; nil lets the AI decide.
    public static func taskPrompt(learn: String, level: String, seconds: Int?) -> String {
        let time = seconds.map { "Der Lerner hat \($0) Sekunden. Gib bei \"sekunden\" \($0) an." }
            ?? "Entscheide, wie viele Sekunden (zwischen 45 und 300) ein Lerner auf diesem Niveau für eine gute Antwort braucht."
        return """
        Du erfindest Sprechaufgaben auf \(learn) für einen Lerner (Niveau \(level)). Der Lerner antwortet frei und mündlich, mit einem Timer.
        - Erfinde jedes Mal eine neue, realistische Situation aus Alltag oder Beruf, in der jemand dem Lerner eine Frage stellt oder etwas von ihm will.
        - So sieht eine Aufgabe aus (nur die Form, nicht das Thema übernehmen): „Die Personalabteilung fragt dich, warum du heute nicht bei der Arbeit bist. Antworte und erkläre die Situation.“
        - Sprich den Lerner mit „du“ an. Höchstens drei kurze Sätze. Natürliches \(learn) auf \(level)-Niveau.
        - \(time)
        Antworte nur mit JSON: {"aufgabe": "…", "sekunden": 120}
        """
    }

    /// Where a task can take place. One is picked by chance for each task:
    /// the AI alone keeps coming back to the same scene.
    public static let areas = [
        "Arbeit: Chef oder Chefin", "Arbeit: Kollege oder Kollegin", "Arbeit: Kunde am Telefon",
        "Arztpraxis", "Apotheke", "Behörde (Bürgeramt, Ausländerbehörde)", "Vermieter oder Hausverwaltung",
        "Restaurant oder Café", "Reklamation im Geschäft", "Bahn oder Flughafen (Verspätung, Ausfall)",
        "Kita oder Schule der Kinder", "Bank", "Freunde (Einladung, Absage, Pläne)", "Familie",
        "Werkstatt oder Handwerker", "Hotel oder Urlaub", "Vorstellungsgespräch", "Fitnessstudio oder Verein",
        "Paket oder Lieferung", "Nachbarn", "Sprachkurs oder Uni", "Telefonanbieter oder Internet",
    ]

    /// `area`: where it takes place; `avoid`: recent tasks not to repeat.
    public static func taskUser(area: String, avoid: [String]) -> String {
        var text = "Erfinde jetzt eine neue Aufgabe aus diesem Bereich: \(area)."
        if !avoid.isEmpty {
            text += "\nDiese Aufgaben hatte der Lerner schon. Erfinde etwas ganz anderes (andere Personen, anderes Problem):\n"
                + avoid.map { "- \($0)" }.joined(separator: "\n")
        }
        return text
    }

    /// The task and its time from the AI's reply; nil if there is no task.
    public static func parseTask(_ reply: String, fallbackSeconds: Int) -> (task: String, seconds: Int)? {
        guard let object = json(reply),
              let task = (object["aufgabe"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !task.isEmpty else { return nil }
        let seconds = (object["sekunden"] as? NSNumber)?.intValue
            ?? Int(object["sekunden"] as? String ?? "") ?? fallbackSeconds
        return (task, min(max(seconds, 30), 600))
    }

    /// What the rating is told when you spoke freely, without a task.
    public static let freeTask = "Freies Sprechen ohne Thema: Der Lerner spricht über etwas, das er selbst wählt. Bewerte nur die Sprache, nicht das Thema."

    // MARK: Going on

    /// The person from the task reacts to your answer and asks on.
    public static func followUpPrompt(learn: String, level: String, seconds: Int?) -> String {
        let time = seconds.map { "Der Lerner hat \($0) Sekunden. Gib bei \"sekunden\" \($0) an." }
            ?? "Entscheide, wie viele Sekunden (zwischen 45 und 300) ein Lerner auf diesem Niveau für eine gute Antwort braucht."
        return """
        Du übst mit einem Lerner (Niveau \(level)) freies Sprechen auf \(learn). Du spielst die Person aus der Situation und führst das Gespräch weiter.
        - Reagiere in deiner Rolle auf den Inhalt seiner letzten Antwort (nicht auf seine Fehler) und stell eine Nachfrage oder bring eine neue Wendung, auf die er antworten muss.
        - Sprich den Lerner mit „du“ an. Höchstens drei kurze Sätze. Natürliches \(learn) auf \(level)-Niveau.
        - Seine Antworten kommen aus einer Spracherkennung: falsch erkannte Wörter überliest du.
        - \(time)
        Antworte nur mit JSON: {"aufgabe": "…", "sekunden": 120}
        """
    }

    /// The situation and each round so far: what was asked, what was answered.
    public static func followUpUser(task: String, rounds: [(asked: String, answered: String)]) -> String {
        let talk = rounds.map { "Du: \($0.asked)\nLerner: \($0.answered)" }.joined(separator: "\n")
        return "Situation: \(task)\n\nGespräch bisher:\n\(talk)\n\nFühr das Gespräch jetzt weiter."
    }

    // MARK: Rating

    public static func ratingPrompt(learn: String) -> String {
        """
        Du bewertest die mündliche Antwort eines Lerners auf \(learn). Du bekommst die Aufgabe und den Text, den eine automatische Spracherkennung aus seiner Aufnahme gemacht hat (die Satzzeichen setzt die Erkennung, nicht der Lerner).
        - "niveau": das GER-Niveau, das die Antwort zeigt: A1, A2, B1, B2, C1 oder C2 (Grammatik, Wortschatz, Satzbau, Zusammenhang).
        - "prozent": 0 bis 100, wie korrekt und natürlich die Antwort ist; 100 heißt: so würde es ein Muttersprachler sagen.
        - Eine sehr kurze oder leere Antwort bekommt wenig Prozent.
        Antworte nur mit JSON: {"prozent": 49, "niveau": "B1"}
        """
    }

    /// `situation`: the first task, when the answer is to a later question.
    public static func ratingUser(task: String, transcript: String, situation: String? = nil) -> String {
        let head = situation.map { "Situation: \($0)\n\n" } ?? ""
        return head + "Aufgabe: \(task)\n\nErkannte Antwort des Lerners:\n\(transcript)"
    }

    public static let levels = ["A1", "A2", "B1", "B2", "C1", "C2"]

    public static func parseRating(_ reply: String) -> (percent: Int, level: String)? {
        guard let object = json(reply) else { return nil }
        let percent = (object["prozent"] as? NSNumber)?.intValue ?? Int(object["prozent"] as? String ?? "")
        let level = (object["niveau"] as? String)?.trimmingCharacters(in: .whitespaces).uppercased()
        guard let percent, let level, levels.contains(level) else { return nil }
        return (min(max(percent, 0), 100), level)
    }

    // MARK: Transcript

    /// The recognized answer as sentences, one per line.
    public static func sentences(_ transcript: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in transcript {
            current.append(character)
            if ".!?".contains(character) {
                let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty, sentence.contains(where: \.isLetter) { result.append(sentence) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.contains(where: \.isLetter) { result.append(rest) }
        return result
    }

    /// The JSON object in a reply, also when the model wraps it in text.
    private static func json(_ reply: String) -> [String: Any]? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
