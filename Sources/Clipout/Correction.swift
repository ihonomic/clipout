import AppKit
import ClipoutCore
import SwiftUI

/// The writing-correction side of the main window: an AI corrects your text
/// and returns one line per sentence (see `CorrectionPrompt`); pasted here,
/// every correction becomes a card where you type the right form.
@MainActor
final class CorrectionModel: ObservableObject {
    @Published var input = "" {
        didSet {
            (rows, problems) = Corrections.parse(input)
            off = [:]
        }
    }
    /// As pasted, for the preview.
    @Published private(set) var rows: [CorrectionRow] = []
    /// Gaps you switched off, by row: they stay corrected but get no card.
    @Published private(set) var off: [Int: Set<Int>] = [:]
    @Published private(set) var problems: [Corrections.Problem] = []
    /// While sending: "Audio 3 of 12…".
    @Published private(set) var progress: String?
    @Published private(set) var result: String?

    /// What is sent: without the switched-off gaps; a sentence with none
    /// left is not sent at all.
    var rowsToSend: [CorrectionRow] {
        rows.enumerated().map { $1.withoutGaps(off[$0] ?? []) }.filter { $0.cardCount > 0 }
    }
    var cardCount: Int { rowsToSend.map(\.cardCount).reduce(0, +) }

    func toggle(row: Int, gap: Int) {
        off[row, default: []].formSymmetricDifference([gap])
    }

    func send(with controller: AppController) async {
        let rows = rowsToSend
        guard !rows.isEmpty, progress == nil else { return }
        result = nil
        let notes = await correctionNotes(for: rows, controller: controller) { [weak self] i, n in
            self?.progress = L("Audio %d von %d…", i, n)
        }
        progress = L("Wird an Anki gesendet…")
        let outcomes = await controller.anki.send(notes)
        progress = nil
        var sent = 0, duplicates = 0, queued = 0
        // Counted per sentence: the gap notes are every other one.
        for outcome in outcomes.enumerated().filter({ $0.offset.isMultiple(of: 2) }).map(\.element) {
            switch outcome {
            case .sent: sent += 1
            case .duplicate: duplicates += 1
            case .queued: queued += 1
            }
        }
        result = L("%d gesendet · %d gab es schon · %d in der Warteschlange", sent, duplicates, queued)
        if queued == 0 { input = "" }
    }
}

/// The notes for corrected sentences: a gap note and a whole-sentence note
/// each, with audio when it is switched on. Shared by the text correction
/// and the writing editor, so both make the same cards.
@MainActor
func correctionNotes(for rows: [CorrectionRow], controller: AppController,
                     progress: ((Int, Int) -> Void)? = nil) async -> [(note: AnkiNote, media: [String])] {
    let deck = Prefs.correctionDeck
    var notes: [(note: AnkiNote, media: [String])] = []
    for (i, row) in rows.enumerated() {
        var audio: String?
        if Prefs.makeAudio {
            progress?(i + 1, rows.count)
            let name = "clipout-\(UUID().uuidString.lowercased()).\(Prefs.audioExtension)"
            if await controller.speech.makeAudio(row.sentence, language: Prefs.sourceLang,
                                                 to: Paths.media.appendingPathComponent(name)) {
                audio = name
            }
        }
        // Both kinds of card, gaps and whole sentence; Settings decides
        // which one is active, the other is suspended after sending.
        let gapNote = Corrections.note(for: row, deck: deck, audioFile: audio)
        notes.append((gapNote, audio.map { [$0] } ?? []))
        notes.append((Corrections.sentenceNote(from: gapNote), audio.map { [$0] } ?? []))
    }
    return notes
}

/// The instructions to give the AI together with your text. They follow the
/// columns `Corrections.parse` reads.
enum CorrectionPrompt {
    static var text: String {
        let learn = L10n.languageName(Prefs.sourceLang)
        let mine = L10n.languageName(Prefs.targetLang)
        let today = Date().formatted(.iso8601.year().month().day())
        if L10n.language == "de" {
            return """
            Korrigiere meinen Text unten (Sprache: \(learn)). Ich denke oft auf Englisch und übersetze wörtlich. Schreib deshalb jeden Satz so, wie ein Muttersprachler denselben Gedanken im Alltag wirklich sagen würde: idiomatisch, natürlich, B2-Niveau, gleiche Bedeutung. Nicht nur Fehler korrigieren: Wörtlich übersetzte oder steife Formulierungen ersetzt du durch die Ausdrücke, die Muttersprachler benutzen. Gib danach jede Korrektur als Anki-Zeile aus, tabulatorgetrennt, ohne Kopfzeile, in einem Codeblock.

            Spalte 1 (Text): der Satz in der Muttersprachler-Version. Jeder wichtige Unterschied zu meinem Satz – ein Fehler oder eine Stelle, die ein Muttersprachler anders sagt – ist eine Cloze: {{c1::korrekte Form::Bedeutung auf \(mine) · Grammatikregel}}. Die Cloze ist so klein wie möglich, höchstens 3 Wörter: nur die Wörter, die falsch waren oder ihren Platz geändert haben; was schon richtig war, bleibt sichtbar. Ist der Fehler größer, kommt nur sein Kern in die Lücke (das Verb, die Präposition), der Rest steht korrigiert im Satz. Bei Wortstellungsfehlern nennt der Hinweis zusätzlich die Wörter der Lücke in der Grundform, alphabetisch: {{c1::Was heißt::what does … mean · heißen, was · W-Frage: Verb an Position 2}}.
            Spalte 2 (Back Extra): Original: <mein Originalsatz><br>Tipp: (1) <Erklärung zu c1> (3) <Erklärung zu c3> – auf \(learn). Einfache, klare Begründung in ganzen Sätzen, auch warum ein Muttersprachler es so sagt, nur für Lücken, bei denen der Hinweis in der Cloze nicht reicht; die Nummer ist die der Lücke. Braucht keine Lücke einen Tipp, entfällt „<br>Tipp: …“.
            Spalte 3 (Satz): dieselbe Muttersprachler-Version ohne Cloze-Markierungen.
            Spalte 4 (Tags): Fehlerkategorien aus dieser Liste, mit Leerzeichen getrennt: Wortstellung Kasus Modalverb Passiv Reflexiv FalscherFreund Wortschatz Ausdruck TrennbaresVerb Rechtschreibung Verbform – plus das heutige Datum: \(today).

            Regeln:
            - Höchstens 2 Clozes pro Satz: nur die Unterschiede, bei denen ich am meisten lerne (Grammatik, Wortschatz, Ausdruck, muttersprachliche Wendungen). Alle anderen Fehler korrigierst du im Satz, aber ohne Cloze.
            - Nie eine Cloze für Kleinigkeiten: Groß- und Kleinschreibung, Tippfehler, ein vergessenes kleines Wort wie „und“.
            - Ausnahme: Artikel (der/die/das, ein/eine), Adjektivendungen, Deklination und Umlaute (ä, ö, ü) korrigierst du im Satz, aber ohne Cloze.
            - Ein Satz = eine Zeile. Mehrere Korrekturen im selben Satz = c1, c2, c3 in derselben Zeile.
            - Prüfe deine Korrekturen vor der Antwort noch einmal auf Rechtschreibung.

            Mein Text:

            """
        }
        return """
        Correct my text below (language: \(learn)). I often think in my mother tongue and translate word for word. So write every sentence the way a native speaker would really say the same thought in everyday life: idiomatic, natural, B2 level, same meaning. Don't just fix mistakes: replace literal translations and stiff phrasing with the expressions native speakers use. Then output every correction as an Anki line, tab-separated, without a header row, in a code block.

        Column 1 (Text): the sentence in its native-speaker version. Every important difference from my sentence – a mistake or a spot a native speaker would say differently – is a cloze: {{c1::correct form::meaning in \(mine) · grammar rule}}. The cloze is as small as possible, 3 words at most: only the words that were wrong or moved; what was already right stays visible. If the mistake is bigger, only its core goes into the gap (the verb, the preposition); the rest stands corrected in the sentence. For word-order mistakes the hint also lists the words of the gap in their base form, alphabetically: {{c1::Was heißt::what does … mean · heißen, was · W-question: verb in position 2}}.
        Column 2 (Back Extra): Original: <my original sentence><br>Tip: (1) <explanation for c1> (3) <explanation for c3> – in \(learn). A simple, clear reason in full sentences, including why a native speaker says it that way, only for gaps whose cloze hint isn't enough; the number is the gap's. If no gap needs a tip, leave out "<br>Tip: …".
        Column 3 (Sentence): the same native-speaker version without cloze markup.
        Column 4 (Tags): error categories from this list, separated by spaces: WordOrder Case ModalVerb Passive Reflexive FalseFriend Vocabulary Expression SeparableVerb Spelling VerbForm – plus today's date: \(today).

        Rules:
        - At most 2 clozes per sentence: only the differences I learn the most from (grammar, vocabulary, expressions, native phrasing). Correct all other mistakes in the sentence, but without a cloze.
        - Never a cloze for small things: capitalization, typos, a forgotten small word like "und".
        - Exception: articles, adjective endings, declension and umlauts (ä, ö, ü) are corrected in the sentence, but without a cloze.
        - One sentence = one line. Several corrections in the same sentence = c1, c2, c3 in the same line.
        - Check your corrections for spelling once more before answering.

        My text:

        """
    }
}

/// Main window: the three functions as tabs. Copy (what you copy or select),
/// Text correction (an AI's corrections of your text) and Writing (the live
/// editor that checks each line).
struct MainView: View {
    @ObservedObject var controller: AppController
    @AppStorage(L10n.key) private var appLanguage = L10n.language
    @AppStorage(Prefs.mainTabKey) private var tab = "copy"

    enum Tab: String, CaseIterable {
        case copy, correction, writing

        var title: String {
            switch self {
            case .copy: return L("Kopieren")
            case .correction: return L("Textkorrektur")
            case .writing: return L("Schreiben")
            }
        }
        var icon: String {
            switch self {
            case .copy: return "doc.on.doc"
            case .correction: return "text.badge.checkmark"
            case .writing: return "sparkles"
            }
        }
        var color: Color {
            switch self {
            case .copy: return .blue
            case .correction: return .orange
            case .writing: return .purple
            }
        }
        var subtitle: String {
            switch self {
            case .copy: return L("Was du kopierst oder markierst, mit „+ Anki“ als Karte.")
            case .correction: return L("Jede Korrektur deines Textes wird eine Karte, bei der du die richtige Form eintippst.")
            case .writing: return L("Schreib Zeile für Zeile: Beim Verlassen einer Zeile prüft die KI sie sofort.")
            }
        }
    }

    private var current: Tab { Tab(rawValue: tab) ?? .copy }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(Tab.allCases, id: \.self) { item in
                    TabButton(tab: item, selected: item == current) {
                        withAnimation(.spring(duration: 0.4)) { tab = item.rawValue }
                    }
                }
                Spacer()
                Text(current.subtitle)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).multilineTextAlignment(.trailing)
                    .frame(maxWidth: 380, alignment: .trailing)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            Group {
                switch current {
                case .copy:
                    MenuView(controller: controller, embedded: true)
                case .correction:
                    CorrectionView(controller: controller, model: controller.corrections, anki: controller.anki)
                case .writing:
                    WritingView(controller: controller, model: controller.writing)
                }
            }
            .id(current)
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 520)
        .id(appLanguage)
    }
}

/// A tab in its own colour; the chosen one is filled.
private struct TabButton: View {
    let tab: MainView.Tab
    let selected: Bool
    let action: () -> Void
    @Namespace private var space

    var body: some View {
        Button(action: action) {
            Label(tab.title, systemImage: tab.icon)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(tab.color))
                .background {
                    Capsule()
                        .fill(selected ? AnyShapeStyle(tab.color.gradient) : AnyShapeStyle(tab.color.opacity(0.12)))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .shadow(color: selected ? tab.color.opacity(0.35) : .clear, radius: 6, y: 2)
        .scaleEffect(selected ? 1.0 : 0.97)
    }
}

struct PanelTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title3.weight(.semibold))
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct CorrectionView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var model: CorrectionModel
    @ObservedObject var anki: AnkiService

    @AppStorage(Prefs.correctionDeckKey) private var deck = ""
    @AppStorage(Prefs.makeAudioKey) private var makeAudio = true
    @AppStorage(Prefs.sourceLangKey) private var sourceLang = "de"
    @ObservedObject private var copied = Flag()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("1. Prompt kopieren, deinen Text darunter einfügen und einer KI geben.\n2. Die Antwort der KI (den Codeblock) hier einfügen.\n3. Prüfen und an Anki senden."))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(CorrectionPrompt.text, forType: .string)
                    copied.flash()
                } label: {
                    Label(L("Prompt kopieren"), systemImage: "doc.on.doc")
                }
                if copied.on {
                    Text(L("✓ Kopiert")).foregroundStyle(.green).font(.callout)
                }
                Spacer()
                if !model.input.isEmpty {
                    Button(L("Leeren")) { model.input = "" }.controlSize(.small)
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.input)
                    .font(.system(size: 11, design: .monospaced))
                    .scrollContentBackground(.hidden)
                if model.input.isEmpty {
                    Text(L("Antwort der KI hier einfügen (⌘V)…"))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .allowsHitTesting(false)
                }
            }
            .padding(6)
            .frame(height: 130)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))

            if !model.problems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(model.problems.prefix(4), id: \.line) { p in
                        Text(L("Zeile %d: %@", p.line, reason(p.reason)))
                    }
                    if model.problems.count > 4 {
                        Text(L("… und %d weitere", model.problems.count - 4))
                    }
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }

            if model.rows.isEmpty {
                Spacer()
            } else {
                Text(L("%d Sätze · %d Karten", model.rowsToSend.count,
                       Prefs.correctionMode == "sentence" ? model.rowsToSend.count : model.cardCount))
                    .font(.headline)
                Text(L("Klick auf eine Lücke: keine Karte dafür (noch mal klicken: wieder an)."))
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(model.rows.enumerated()), id: \.offset) { index, row in
                            CorrectionRowView(row: row, off: model.off[index] ?? []) { gap in
                                model.toggle(row: index, gap: gap)
                            }
                            Divider()
                        }
                    }
                }
            }

            Divider()
            HStack(spacing: 10) {
                TextField(L("Deck"), text: $deck, prompt: Text(Prefs.defaultCorrectionDeck))
                    .frame(maxWidth: 220)
                    .help(L("Deck für die Korrekturkarten"))
                Toggle(L("Audio"), isOn: $makeAudio)
                Spacer()
                if let progress = model.progress {
                    ProgressView().controlSize(.small)
                    Text(progress).font(.caption).foregroundStyle(.secondary)
                } else if let result = model.result {
                    Text(result).font(.caption).foregroundStyle(.secondary)
                }
                Button(L("An Anki senden")) {
                    Task { await model.send(with: controller) }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(model.rowsToSend.isEmpty || model.progress != nil)
            }
            if !anki.isUp, !model.rows.isEmpty {
                Text(L("Anki ist nicht geöffnet: Die Karten warten in der Warteschlange, bis Anki läuft."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .id(sourceLang)
    }

    private func reason(_ reason: Corrections.Reason) -> String {
        switch reason {
        case .missingColumns: return L("keine Tabulatoren – füge den Codeblock der KI unverändert ein")
        case .noGap: return L("keine Lücke {{c1::…}}")
        case .brokenGap: return L("Lücke nicht geschlossen ({{ ohne }})")
        }
    }
}

/// A short-lived "copied" mark. An object because @State's macro plugin is
/// missing from the Command Line Tools.
@MainActor
final class Flag: ObservableObject {
    @Published private(set) var on = false

    func flash() {
        on = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            on = false
        }
    }
}

/// One sentence in the preview: the gaps in color with their hints, then
/// the back (original and tip) and the tags.
struct CorrectionRowView: View {
    let row: CorrectionRow
    /// Switched-off gap numbers: shown struck through.
    var off: Set<Int> = []
    var toggle: (Int) -> Void = { _ in }

    private var cardCount: Int { row.withoutGaps(off).cardCount }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                // Each gap is a link: clicking it switches its card off or on.
                Text(sentence).font(.system(size: 13))
                    .environment(\.openURL, OpenURLAction { url in
                        if url.scheme == "clipout-gap", let n = Int(url.host() ?? "") { toggle(n) }
                        return .handled
                    })
                Spacer(minLength: 6)
                Text(cardCount == 1 ? L("1 Karte") : L("%d Karten", cardCount))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !row.backExtra.isEmpty {
                Text(back).font(.caption)
            }
            if !row.tags.isEmpty {
                Text(row.tags.joined(separator: " · ")).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sentence: AttributedString {
        var result = AttributedString()
        var rest = row.text[...]
        while let match = rest.firstMatch(of: #/\{\{c(\d+)::(.*?)(?:::(.*?))?\}\}/#) {
            result += AttributedString(String(rest[..<match.range.lowerBound]))
            let number = Int(match.1) ?? 1
            let isOff = off.contains(number)
            var gap = AttributedString(String(match.2))
            gap.foregroundColor = isOff ? .secondary : .accentColor
            gap.font = .system(size: 13, weight: isOff ? .regular : .semibold)
            gap.strikethroughStyle = isOff ? .single : nil
            gap.link = URL(string: "clipout-gap://\(number)")
            result += gap
            if let hint = match.3, !isOff {
                var h = AttributedString(" [\(hint)]")
                h.foregroundColor = .secondary
                h.font = .system(size: 11)
                result += h
            }
            rest = rest[match.range.upperBound...]
        }
        result += AttributedString(String(rest))
        return result
    }

    /// "Original: …<br>Tipp: …" as on the card's back: the words the
    /// correction changed in red, the tip in green, the rest grey.
    private var back: AttributedString {
        let plain = row.backExtra
            .replacing(#/(?i)<br\s*\/?>/#, with: "\n")
            .replacing(#/<[^>]+>/#, with: "")
        var result = AttributedString()
        var inTip = false
        for (index, line) in plain.components(separatedBy: "\n").enumerated() {
            if index > 0 { result += AttributedString("\n") }
            if line.firstMatch(of: #/(?i)^\s*(tipp?|tip):/#) != nil { inTip = true }
            if inTip {
                var tip = AttributedString(line)
                tip.foregroundColor = .green
                result += tip
            } else if let label = line.firstMatch(of: #/^\s*Original:\s*/#) {
                var head = AttributedString(String(line[..<label.range.upperBound]))
                head.foregroundColor = .secondary
                result += head
                let words = Corrections.markedOriginal(String(line[label.range.upperBound...]), fixed: row.sentence)
                for (k, w) in words.enumerated() {
                    var piece = AttributedString((k > 0 ? " " : "") + w.word)
                    piece.foregroundColor = w.wrong ? .red : .secondary
                    result += piece
                }
            } else {
                var rest = AttributedString(line)
                rest.foregroundColor = .secondary
                result += rest
            }
        }
        return result
    }
}
