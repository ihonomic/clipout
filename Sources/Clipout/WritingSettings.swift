import ClipoutCore
import SwiftUI

/// The writing editor's settings, as sections of the main settings. Each
/// one takes effect at the next line checked, practised or answered.
struct WritingSettingsSections: View {
    /// Which tab of the settings: Schreiben or Sprechen.
    enum Part { case writing, speaking }
    let part: Part

    @AppStorage(Prefs.writingStrictnessKey) private var strictness = "relaxed"
    @AppStorage(Prefs.writingLevelKey) private var level = "B2"
    @AppStorage(Prefs.writingClaudeModelKey) private var claudeModel = "opus"
    @AppStorage(Prefs.writingCheckOnKey) private var checkOn = "leave"
    @AppStorage(Prefs.writingPracticeKey) private var practice = "required"
    @AppStorage(Prefs.writingPracticeStrictnessKey) private var practiceStrictness = "relaxed"
    @AppStorage(Prefs.writingHintAfterKey) private var hintAfter = 2
    @AppStorage(Prefs.writingHideKey) private var hide = true
    @AppStorage(Prefs.writingGapsKey) private var gaps = 2
    @AppStorage(Prefs.talkLevelKey) private var talkLevel = "B1"
    @AppStorage(Prefs.talkAddressKey) private var address = "scene"
    @AppStorage(Prefs.writingEngineKey) private var engine = "claude"
    @AppStorage(Prefs.writingReadAloudKey) private var readAloud = "corrections"
    @AppStorage(Prefs.talkReadAloudKey) private var talkReadAloud = true
    @AppStorage(Prefs.summaryLevelKey) private var summaryLevel = "B1"
    @AppStorage(Prefs.summaryReadAloudKey) private var summaryReadAloud = true
    @AppStorage(Prefs.speakingSecondsKey) private var speakingSeconds = 0
    @AppStorage(Prefs.speakingAcceptAfterKey) private var acceptAfter = 5
    @AppStorage(Prefs.speakingAutoContinueKey) private var autoContinue = false
    @AppStorage(Prefs.speakingRecognizerKey) private var recognizer = "apple"

    var body: some View {
        if part == .writing { writing } else { speaking }
    }

    @ViewBuilder
    private var writing: some View {
        Section(L("Prüfen")) {
            Picker(L("Strenge"), selection: $strictness) { strictnessOptions }
            note(strictnessNote(strictness))
            Picker(L("Zielniveau"), selection: $level) {
                ForEach(["B1", "B2", "C1"], id: \.self) { Text($0).tag($0) }
            }
            Picker(L("Claude-Modell"), selection: $claudeModel) {
                Text(L("Opus (genau)")).tag("opus")
                Text("Sonnet").tag("sonnet")
                Text(L("Haiku (schnell)")).tag("haiku")
            }
            .disabled(engine != "claude")
            Picker(L("Prüfen"), selection: $checkOn) {
                Text(L("beim Verlassen der Zeile")).tag("leave")
                Text(L("nur mit ⌘↩")).tag("key")
            }
            Picker(L("Vorlesen"), selection: $readAloud) {
                Text(L("nur Korrekturen")).tag("corrections")
                Text(L("alle geprüften Zeilen")).tag("all")
                Text(L("aus")).tag("off")
            }
        }
        Section(L("Üben")) {
            Picker(L("Wiederholung"), selection: $practice) {
                Text(L("Pflicht")).tag("required")
                Text(L("optional")).tag("optional")
                Text(L("aus")).tag("off")
            }
            Group {
                Picker(L("Strenge"), selection: $practiceStrictness) { strictnessOptions }
                note(strictnessNote(practiceStrictness))
                Picker(L("Hinweis ab"), selection: $hintAfter) {
                    Text(L("1. Fehlversuch")).tag(1)
                    Text(L("2. Fehlversuch")).tag(2)
                    Text(L("3. Fehlversuch")).tag(3)
                    Text(L("nie")).tag(0)
                }
                Toggle(L("Korrektur beim Tippen verdecken"), isOn: $hide)
            }
            .disabled(practice == "off")
        }
        Section("Anki") {
            Picker(L("Lücken pro Satz"), selection: $gaps) {
                ForEach(1...3, id: \.self) { Text("\($0)").tag($0) }
            }
        }
        Section(L("Gespräch")) {
            Picker(L("Niveau der KI"), selection: $talkLevel) {
                ForEach(["A2", "B1", "B2"], id: \.self) { Text($0).tag($0) }
            }
            Picker(L("Anrede"), selection: $address) {
                Text(L("passend zur Szene")).tag("scene")
                Text(L("du")).tag("du")
                Text(L("Sie")).tag("sie")
            }
            Toggle(L("Antworten der KI vorlesen"), isOn: $talkReadAloud)
            note(L("Die Antwort erscheint Wort für Wort, im Takt der Stimme. Ohne Vorlesen erscheint sie nur Wort für Wort."))
            note(L("Die Stimme stellst du unter „Allgemein“ → „Stimme“ ein."))
            note(L("Piper liest Satz für Satz vor. Das Audio entsteht nur im Arbeitsspeicher und wird nicht gespeichert."))
        }
        Section(L("Zusammenfassen")) {
            Picker(L("Niveau des Textes"), selection: $summaryLevel) {
                ForEach(["A2", "B1", "B2"], id: \.self) { Text($0).tag($0) }
            }
            Toggle(L("Text vorlesen"), isOn: $summaryReadAloud)
            note(L("Deine Zusammenfassung wird nur auf Grammatik geprüft, nicht auf den Inhalt."))
        }
    }

    @ViewBuilder
    private var speaking: some View {
        Section(L("Sprechen")) {
            Picker(L("Sprechzeit"), selection: $speakingSeconds) {
                Text(L("KI entscheidet")).tag(0)
                Text(L("1 Minute")).tag(60)
                Text(L("2 Minuten")).tag(120)
                Text(L("3 Minuten")).tag(180)
                Text(L("5 Minuten")).tag(300)
            }
            Picker(L("„Übernehmen“ beim Nachsprechen"), selection: $acceptAfter) {
                Text(L("nach 1 Versuch")).tag(1)
                Text(L("nach 3 Versuchen")).tag(3)
                Text(L("nach 5 Versuchen")).tag(5)
                Text(L("nach 10 Versuchen")).tag(10)
                Text(L("nie")).tag(0)
            }
            Picker(L("Spracherkennung"), selection: $recognizer) {
                Text(L("Apple (eingebaut)")).tag("apple")
                Text("Cohere Transcribe 2").tag("cohere2")
                Text("Cohere Transcribe 2 Nano").tag("cohereNano")
            }
            if let cohere = CohereSpeech.chosen(recognizer) {
                CohereStatus(cohere: cohere)
                note(L("Cohere erkennt genauer als Apple und läuft wie Apple offline. Cohere 2 ist am genauesten, Nano ist kleiner und etwas ungenauer. Für Sprachen ohne Cohere (z. B. Russisch) nimmt Clipout weiter Apple."))
            }
            Toggle(L("Gespräch automatisch weiterführen"), isOn: $autoContinue)
            note(L("Sind alle Sätze deiner Antwort geprüft und geübt, reagiert die Person nach 2 Sekunden von selbst – ohne „Gespräch geht weiter“."))
            note(L("Bei „Neue Aufgabe“ wählst du die Szene: zufällig, aus der Liste oder eine eigene. Die Aufgabe wird vorgelesen."))
            note(L("Die Spracherkennung läuft offline auf diesem Mac. Die KI bewertet den erkannten Text (Grammatik, Wortschatz, Zusammenhang), nicht die Aussprache."))
            note(L("Nachsprechen ist locker: Es reicht, wenn der Satz ungefähr stimmt. Fehler der Spracherkennung (getrennte Wörter, Endungen, Zahlen) zählen nicht. Mit „Übernehmen“ gilt der Satz als geübt."))
            note(L("Deine Aufnahmen bleiben auf diesem Mac und werden mit der Aufgabe gelöscht."))
            note(L("Wiederholung, „Hinweis ab“ und Claude-Modell stellst du unter „Schreiben“ ein."))
        }
    }

    @ViewBuilder
    private var strictnessOptions: some View {
        Text(L("locker")).tag(Strictness.relaxed.rawValue)
        Text(L("normal")).tag(Strictness.normal.rawValue)
        Text(L("streng")).tag(Strictness.strict.rawValue)
    }

    private func strictnessNote(_ value: String) -> String {
        switch Strictness(rawValue: value) ?? .relaxed {
        case .relaxed: return L("Nur die Wörter zählen (mit Umlauten). Satzzeichen, Groß- und Kleinschreibung und Akzente nicht.")
        case .normal: return L("Auch Groß- und Kleinschreibung (außer am Satzanfang) und Akzente zählen.")
        case .strict: return L("Alles zählt, auch Kommas und Satzzeichen.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// Download state of a Cohere model, with the button to fetch or delete it.
private struct CohereStatus: View {
    @ObservedObject var cohere: CohereSpeech

    var body: some View {
        switch cohere.state {
        case .missing:
            HStack {
                Text(L("Modell noch nicht geladen (%@)", cohere.size))
                Spacer()
                Button(L("Laden")) { cohere.startDownload() }
            }
        case .downloading(let fraction):
            ProgressView(value: fraction) {
                Text(L("Lädt … %d %%", Int(fraction * 100)))
            }
        case .ready:
            HStack {
                Label(L("Modell geladen"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Spacer()
                Button(L("Löschen"), role: .destructive) { cohere.remove() }
            }
        case .failed(let message):
            HStack {
                Text(L("Download fehlgeschlagen: %@", message)).foregroundStyle(.red)
                Spacer()
                Button(L("Erneut versuchen")) { cohere.startDownload() }
            }
        }
    }
}
