import AppKit
import ClipoutCore
import SwiftUI

/// State of one "Neue Karte" window.
@MainActor
final class ComposerModel: ObservableObject {
    enum TapMode: Hashable {
        case cloze, explain
    }

    @Published var sentence: String {
        didSet { if Sentence.tokens(sentence) != tokens { tokens = Sentence.tokens(sentence); hidden = [] } }
    }
    @Published var translation = ""
    @Published var hidden: Set<Int> = []
    @Published var explanations: [WordExplanation] = []
    @Published var lookingUp: Set<String> = []
    @Published var tapMode: TapMode = .cloze
    @Published var listening = Prefs.listening
    @Published var sourceURL: String
    @Published var sourceTitle: String
    @Published var makeAudio = Prefs.makeAudio
    @Published var busy: String?
    @Published var result: String?
    @Published private(set) var tokens: [Token]
    let imageURL: URL?
    /// Runs once the card is handed to Anki (sent, already there or queued):
    /// a card made from the history then leaves the history.
    var onSent: (() -> Void)?

    init(text: String, source: (url: String, title: String), imageURL: URL? = nil) {
        let clean = Sentence.clean(text)
        sentence = clean
        tokens = Sentence.tokens(clean)
        sourceURL = source.url
        sourceTitle = source.title
        self.imageURL = imageURL
        if Prefs.dictionary && tokens.filter(\.isWord).count <= 3 { tapMode = .explain }
    }

    var draft: CardDraft {
        CardDraft(sentence: sentence, translation: translation, hiddenWords: hidden,
                  sourceURL: sourceURL, sourceTitle: sourceTitle,
                  explanations: explanations, listening: listening)
    }

    func prepare(controller: AppController) async {
        if sentence.isEmpty, let imageURL {
            busy = L("Text im Bild wird erkannt…")
            sentence = Sentence.clean(await TextRecognizer.text(in: imageURL, language: Prefs.sourceLang))
        }
        // A word or short phrase: its meaning matters more than a translation.
        let words = tokens.filter(\.isWord).map(\.text)
        if Prefs.dictionary && words.count <= 3 {
            for word in words { Task { await explain(word, controller: controller) } }
        }
        await translate(controller: controller)
    }

    func translate(controller: AppController) async {
        guard !sentence.isEmpty else { busy = nil; return }
        busy = L("Wird übersetzt…")
        if let text = await controller.translator.translate(Sentence.clean(sentence)) {
            translation = text
        } else if translation.isEmpty {
            result = L("Übersetzung nicht verfügbar: Sprachpaket in den Einstellungen laden.")
        }
        busy = nil
    }

    func tap(_ index: Int, controller: AppController) {
        switch tapMode {
        case .cloze:
            if hidden.contains(index) { hidden.remove(index) } else { hidden.insert(index) }
        case .explain:
            let word = tokens[index].text
            if let i = explanations.firstIndex(where: { $0.word == word }) {
                explanations.remove(at: i)
            } else {
                Task { await explain(word, controller: controller) }
            }
        }
    }

    func isMarked(_ index: Int) -> Bool {
        switch tapMode {
        case .cloze: return hidden.contains(index)
        case .explain: return explanations.contains { $0.word == tokens[index].text }
        }
    }

    private func explain(_ word: String, controller: AppController) async {
        guard !lookingUp.contains(word), !explanations.contains(where: { $0.word == word }) else { return }
        lookingUp.insert(word)
        defer { lookingUp.remove(word) }
        // Both at once: Wiktionary shows right away, the AI's line (which
        // knows the sentence) joins it a few seconds later.
        let context = sentence
        async let phrase = try? WritingAI.explain(word: word, in: context)
        if let found = await controller.dictionary.explain(word) {
            withAnimation(Motion.smooth) { explanations.append(found) }
        }
        let line = await phrase ?? nil
        if let i = explanations.firstIndex(where: { $0.word == word }) {
            withAnimation(Motion.smooth) { explanations[i].phrase = line }
        } else if let line {
            withAnimation(Motion.smooth) { explanations.append(WordExplanation(word: word, definitions: [], phrase: line)) }
        } else {
            result = L("Nichts gefunden: %@", word)
        }
    }
}

struct ComposerView: View {
    @ObservedObject var model: ComposerModel
    let controller: AppController
    let close: () -> Void
    @AppStorage(L10n.key) private var appLanguage = L10n.language

    var body: some View {
        // Reading the setting makes SwiftUI redraw on a language change; no
        // .id() here, it would restart the translation.
        let _ = appLanguage
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let url = model.imageURL, let image = NSImage(contentsOf: url) {
                        Image(nsImage: image)
                            .resizable().scaledToFit()
                            .frame(maxHeight: 150)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
                                .strokeBorder(Palette.hairline))
                            .frame(maxWidth: .infinity)
                            .appearAnimation()
                    }

                    card(L("Satz (Vorderseite)"), icon: "text.quote", delay: 0) {
                        editor($model.sentence, size: 16, minHeight: 56)
                        HStack(spacing: 10) {
                            Picker(L("Karte"), selection: $model.listening.animation(Motion.smooth)) {
                                Label(L("Lesen"), systemImage: "book").tag(false)
                                Label(L("Hören"), systemImage: "headphones").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            if model.listening {
                                Text(L("Hören: vorne nur Audio, Satz und Übersetzung hinten."))
                                    .font(.caption).foregroundStyle(.secondary)
                                    .transition(.move(edge: .leading).combined(with: .opacity))
                            }
                            Spacer()
                        }
                        if model.tokens.contains(where: \.isWord) { wordChips }
                    }

                    if !model.explanations.isEmpty || !model.lookingUp.isEmpty {
                        card(L("Erklärungen (Rückseite)"), icon: "character.book.closed", delay: 0) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(model.explanations, id: \.word) { e in
                                    HStack(alignment: .top) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(e.lemma.map { "\(e.word) (\($0))" } ?? e.word).bold()
                                            if let phrase = e.phrase { Text(phrase) }
                                            if !e.definitions.isEmpty {
                                                Text((e.phrase == nil ? "" : "Wiktionary: ")
                                                     + e.definitions.joined(separator: "; "))
                                                    .font(.system(size: e.phrase == nil ? 13 : 11))
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .font(.system(size: 13))
                                        Spacer()
                                        Button {
                                            withAnimation(Motion.smooth) {
                                                model.explanations.removeAll { $0.word == e.word }
                                            }
                                        } label: { Image(systemName: "xmark") }
                                            .buttonStyle(IconButtonStyle(size: 22))
                                    }
                                    .transition(.move(edge: .top).combined(with: .opacity))
                                }
                                if !model.lookingUp.isEmpty {
                                    HStack(spacing: 8) {
                                        ProgressView().controlSize(.small)
                                        Text(L("Wird nachgeschlagen…")).foregroundStyle(.secondary)
                                    }
                                    .transition(.opacity)
                                }
                            }
                        }
                        .transition(.blurFade.combined(with: .offset(y: 8)))
                    }

                    card(L("Übersetzung (Rückseite)"), icon: "globe", delay: 0.05) {
                        HStack(alignment: .top, spacing: 8) {
                            editor($model.translation, size: 14, minHeight: 40)
                            Button {
                                Task { await model.translate(controller: controller) }
                            } label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(IconButtonStyle(size: 28))
                                .help(L("Neu übersetzen"))
                        }
                    }

                    card(L("Quelle"), icon: "link", delay: 0.1) {
                        TextField(L("Titel"), text: $model.sourceTitle).textFieldStyle(.roundedBorder)
                        TextField("URL", text: $model.sourceURL).textFieldStyle(.roundedBorder)
                        Toggle(L("Audio erzeugen (Systemstimme)"), isOn: $model.makeAudio)
                            .toggleStyle(.switch).controlSize(.small)
                    }
                }
                .padding(16)
                .animation(Motion.smooth, value: model.explanations.map(\.word))
                .animation(Motion.smooth, value: model.lookingUp.isEmpty)
            }
            footer
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
        }
        .frame(minWidth: 480, minHeight: 440)
        .task { await model.prepare(controller: controller) }
    }

    private var wordChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.vertical, 2)
            HStack(spacing: 8) {
                Text(L("Wort antippen für")).font(.caption).foregroundStyle(.secondary)
                if Prefs.dictionary {
                    Picker("", selection: $model.tapMode.animation(Motion.snappy)) {
                        Text(L("Lückentext")).tag(ComposerModel.TapMode.cloze)
                        Text(L("Erklärung")).tag(ComposerModel.TapMode.explain)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Text(model.tapMode == .cloze ? L("Lückentext: Wörter antippen, die verdeckt werden sollen")
                                         : L("Erklärung: Wörter antippen, um sie nachzuschlagen (KI und Wiktionary)"))
                .font(.caption).foregroundStyle(.secondary)
                .contentTransition(.opacity)
            FlowLayout(spacing: 6) {
                ForEach(Array(model.tokens.enumerated()), id: \.offset) { index, token in
                    if token.isWord {
                        WordChip(text: token.text, on: model.isMarked(index),
                                 tint: model.tapMode == .cloze ? Color.accentColor : Color.orange) {
                            withAnimation(Motion.snappy) { model.tap(index, controller: controller) }
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Group {
                if let busy = model.busy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(busy).foregroundStyle(.secondary)
                    }
                } else if let result = model.result {
                    Text(result).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .font(.callout)
            .transition(.blurFade)
            Spacer()
            Button(L("Abbrechen"), action: close)
                .buttonStyle(SoftButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button {
                Task {
                    withAnimation(Motion.smooth) { model.busy = L("Wird gesendet…") }
                    let outcome = await controller.send(model.draft, image: model.imageURL,
                                                        audio: model.makeAudio || model.listening)
                    withAnimation(Motion.smooth) {
                        model.busy = nil
                        model.result = outcome.message
                    }
                    model.onSent?()
                    model.onSent = nil
                    if case .sent = outcome {
                        try? await Task.sleep(for: .milliseconds(700))
                        close()
                    }
                }
            } label: {
                Label(model.hidden.isEmpty ? L("An Anki senden") : L("Lückentext senden"),
                      systemImage: "paperplane.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(model.sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      || model.busy != nil || !model.lookingUp.isEmpty)
        }
    }

    private func editor(_ text: Binding<String>, size: CGFloat, minHeight: CGFloat) -> some View {
        TextEditor(text: text)
            .font(.system(size: size))
            .frame(minHeight: minHeight)
            .scrollContentBackground(.hidden)
            .padding(8)
            .fieldSurface()
    }

    private func card<C: View>(_ title: String, icon: String, delay: Double,
                               @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title, icon: icon)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(padding: 12)
        .appearAnimation(delay: delay)
    }
}

/// A word in the sentence: tap it to hide it (cloze) or look it up.
private struct WordChip: View {
    let text: String
    let on: Bool
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(on ? AnyShapeStyle(tint.gradient)
                             : AnyShapeStyle(Color.secondary.opacity(hovering ? 0.22 : 0.12))))
                .shadow(color: on ? tint.opacity(0.35) : .clear, radius: 4, y: 1)
                .scaleEffect(on ? 1.04 : (hovering ? 1.02 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { on in withAnimation(Motion.snappy) { hovering = on } }
    }
}

/// Wraps its children onto new lines, like words in a paragraph.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: min(width, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
