import AppKit
import ClipoutCore
import ServiceManagement
import SwiftUI
import Translation

/// The window under the menu bar icon: Anki status and clipboard history.
/// `embedded`: the left side of the main window, which fills its space.
struct MenuView: View {
    @ObservedObject var controller: AppController
    var embedded = false
    @ObservedObject var anki: AnkiService
    @ObservedObject var clips: ClipboardMonitor
    @ObservedObject var translator: Translator
    @AppStorage(L10n.key) private var appLanguage = L10n.language

    init(controller: AppController, embedded: Bool = false) {
        self.controller = controller
        self.embedded = embedded
        anki = controller.anki
        clips = controller.clips
        translator = controller.translator
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 8) {
                status
                if !controller.accessibilityTrusted {
                    Banner(text: L("Für das Symbol bei Markierungen braucht Clipout die Berechtigung „Bedienungshilfen“."),
                           button: L("Öffnen"), symbol: "hand.raised.fill") { SelectionReader.requestAccess() }
                }
                if !translator.isReady {
                    Banner(text: L("Übersetzung offline: Sprachpaket noch nicht geladen."),
                           button: L("Einstellungen"), symbol: "globe") { controller.openSettings() }
                }
            }
            .padding(12)
            .animation(Motion.smooth, value: controller.accessibilityTrusted)
            .animation(Motion.smooth, value: translator.isReady)

            Group {
                if clips.items.isEmpty {
                    EmptyState(symbol: "doc.on.clipboard",
                               title: L("Noch nichts kopiert"),
                               message: L("Kopiere Text oder ein Bild (⌘C) – es erscheint hier."))
                        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: embedded ? .infinity : nil)
                        .transition(.blurFade)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(clips.items.enumerated()), id: \.element.id) { index, item in
                                ClipRow(item: item, controller: controller)
                                    .appearAnimation(delay: Double(index) * 0.035)
                                    .transition(.asymmetric(
                                        insertion: .move(edge: .top).combined(with: .opacity),
                                        removal: .scale(scale: 0.92).combined(with: .opacity)))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                        .animation(Motion.smooth, value: clips.items.map(\.id))
                    }
                    .scrollIndicators(.automatic)
                    .frame(height: embedded ? nil : 400)
                    .frame(maxHeight: embedded ? .infinity : nil)
                    .transition(.blurFade)
                }
            }
            .animation(Motion.smooth, value: clips.items.isEmpty)

            footer
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
        }
        .frame(width: embedded ? nil : 400)
        .id(appLanguage)   // rebuild every text when the app language changes
    }

    private var status: some View {
        HStack(spacing: 10) {
            PulseDot(color: anki.isUp ? .green : .red, live: anki.isUp)
            VStack(alignment: .leading, spacing: 2) {
                Text(anki.isUp ? L("Anki verbunden") : L("Anki ist nicht geöffnet"))
                    .font(.system(size: 13, weight: .semibold))
                    .contentTransition(.opacity)
                if !anki.queue.isEmpty {
                    Text(L("%d Karte(n) in der Warteschlange", anki.queue.count))
                        .font(.caption).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                if let error = anki.lastError, !anki.queue.isEmpty {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if !anki.queue.isEmpty {
                Button {
                    anki.retry()
                } label: {
                    Label(L("Erneut senden"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SoftButtonStyle(tint: .accentColor))
                .controlSize(.small)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Palette.hover, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
        .animation(Motion.smooth, value: anki.isUp)
        .animation(Motion.smooth, value: anki.queue.count)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(Motion.smooth) { clips.clear() }
            } label: {
                Label(L("Verlauf leeren"), systemImage: "trash")
            }
            .buttonStyle(SoftButtonStyle())
            .disabled(clips.items.isEmpty)
            Spacer()
            if !embedded {
                Button { controller.openMain() } label: { Image(systemName: "macwindow") }
                    .buttonStyle(IconButtonStyle())
                    .help(L("Clipout-Fenster öffnen"))
            }
            Button { controller.openSettings() } label: { Image(systemName: "gearshape") }
                .buttonStyle(IconButtonStyle())
                .help(L("Einstellungen"))
            if !embedded {
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .buttonStyle(IconButtonStyle())
                    .help(L("Beenden"))
            }
        }
        .controlSize(.small)
    }
}

struct ClipRow: View {
    let item: ClipItem
    let controller: AppController
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            kindIcon
            content
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) {
                Button {
                    controller.openComposer(for: item)
                } label: {
                    Label("Anki", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle())
                .controlSize(.small)
                .help(L("Karte daraus erstellen"))
                HStack(spacing: 2) {
                    Button { controller.clips.copyBack(item) } label: { Image(systemName: "doc.on.doc") }
                        .help(L("Wieder in die Zwischenablage"))
                    Button {
                        withAnimation(Motion.smooth) { controller.clips.remove(item) }
                    } label: { Image(systemName: "trash") }
                        .help(L("Aus dem Verlauf löschen"))
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .opacity(hovering ? 1 : 0.35)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
            .fill(hovering ? Palette.hover : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
            .strokeBorder(hovering ? Palette.hairline : .clear))
        .contentShape(Rectangle())
        .onHover { on in withAnimation(Motion.snappy) { hovering = on } }
    }

    private var kindIcon: some View {
        Image(systemName: item.text != nil ? "text.alignleft" : "photo")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tint)
            .frame(width: 24, height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.opacity(0.12)))
            .padding(.top, 1)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let text = item.text {
                Text(Sentence.clean(text)).lineLimit(3).font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            } else if let image = controller.clips.image(item) {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 90, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
            }
            Text([item.appName, item.date.formatted(date: .omitted, time: .shortened)]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption2.weight(.medium)).foregroundStyle(.tertiary)
        }
    }
}

/// State the settings and welcome windows keep. In an object because @State
/// is a macro whose plugin the Command Line Tools don't ship.
@MainActor
final class SettingsState: ObservableObject {
    @Published var download: TranslationSession.Configuration?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
}

/// Language pickers and the language pack status, shared by the settings
/// and the welcome window.
struct LanguageSection: View {
    @ObservedObject var translator: Translator
    @ObservedObject var state: SettingsState
    var compact = false

    @AppStorage(L10n.key) private var appLanguage = L10n.language
    @AppStorage(Prefs.sourceLangKey) private var sourceLang = "de"
    @AppStorage(Prefs.targetLangKey) private var targetLang = "en"
    @AppStorage(Prefs.translationEngineKey) private var translationEngine = "claude"
    @AppStorage(Prefs.explainLanguageKey) private var explainLanguage = "learn"

    var body: some View {
        Picker(L("App-Sprache"), selection: $appLanguage) {
            ForEach(L10n.available, id: \.code) { Text($0.name).tag($0.code) }
        }
        Picker(L("Ich lerne"), selection: $sourceLang) {
            ForEach(Prefs.languages, id: \.code) { Text(L10n.languageName($0.code)).tag($0.code) }
        }
        Picker(compact ? L("Meine Sprache (Übersetzung)") : L("Übersetzen nach"), selection: $targetLang) {
            ForEach(Prefs.languages, id: \.code) { Text(L10n.languageName($0.code)).tag($0.code) }
        }
        if !compact {
            Picker(L("Übersetzen mit"), selection: $translationEngine) {
                Text(L("Claude (Apple, wenn Claude nicht erreichbar ist)")).tag("claude")
                Text(L("Apple (offline)")).tag("apple")
            }
            Picker(L("Wörter erklären auf"), selection: $explainLanguage) {
                Text(L("%@, in einfachen Worten", L10n.languageName(sourceLang))).tag("learn")
                Text(L10n.languageName(targetLang)).tag("mine")
            }
        }
        HStack {
            Text(status).foregroundStyle(translator.isReady ? .green : .secondary)
            Spacer()
            if !translator.isReady && translator.status == .supported {
                Button(L("Sprachpaket laden")) {
                    state.download = .init(source: Locale.Language(identifier: sourceLang),
                                           target: Locale.Language(identifier: targetLang))
                }
            }
        }
        .onChange(of: sourceLang) { Task { await translator.refresh() } }
        .onChange(of: targetLang) { Task { await translator.refresh() } }
        .translationTask(state.download) { session in
            try? await session.prepareTranslation()
            await translator.refresh()
        }
    }

    private var status: String {
        switch translator.status {
        case .installed: return L("Übersetzung bereit (offline) ✓")
        case .supported: return L("Sprachpaket muss einmal geladen werden")
        case .unsupported: return L("Dieses Sprachpaar wird nicht unterstützt")
        default: return L("Wird geprüft…")
        }
    }
}

struct SettingsView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var translator: Translator
    @ObservedObject var patterns: PatternStore
    @ObservedObject private var state = SettingsState()
    @ObservedObject private var piper = PiperDownloads.shared

    @AppStorage(L10n.key) private var appLanguage = L10n.language
    @AppStorage(Prefs.deckKey) private var deck = "Clipout"
    @AppStorage(Prefs.sourceLangKey) private var sourceLang = "de"
    @AppStorage(Prefs.makeAudioKey) private var makeAudio = true
    @AppStorage(Prefs.listeningKey) private var listening = false
    @AppStorage(Prefs.dictionaryKey) private var dictionary = true
    @AppStorage(Prefs.voiceKey) private var voice = ""
    @AppStorage(Prefs.audioFormatKey) private var audioFormat = "mp3"
    @AppStorage(Prefs.correctionDeckKey) private var correctionDeck = ""
    @AppStorage(Prefs.showIconKey) private var showIcon = true
    @AppStorage(Prefs.copyFallbackKey) private var copyFallback = true
    @AppStorage(Prefs.historyLimitKey) private var historyLimit = 200
    @AppStorage(Prefs.historyDaysKey) private var historyDays = 1
    @AppStorage(Prefs.pauseClipboardKey) private var pauseClipboard = false
    @AppStorage(Prefs.ankiPortKey) private var ankiPort = 8765
    @AppStorage("settingsTab") private var tab = Tab.general

    init(controller: AppController) {
        self.controller = controller
        translator = controller.translator
        patterns = controller.patterns
    }

    /// The settings, sorted like the main window's tabs.
    enum Tab: String, CaseIterable {
        case general, copy, correction, writing, speaking

        var title: String {
            switch self {
            case .general: return L("Allgemein")
            case .copy: return L("Kopieren")
            case .correction: return L("Korrektur")
            case .writing: return L("Schreiben")
            case .speaking: return L("Sprechen")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 4)
            Form {
                switch tab {
                case .general: general
                case .copy: copy
                case .correction: correction
                case .writing: WritingSettingsSections(part: .writing)
                case .speaking: WritingSettingsSections(part: .speaking)
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 480, minHeight: 560)
        .id(appLanguage)
        .onChange(of: appLanguage) { controller.updateSettingsTitle() }
    }
}

extension SettingsView {
    @ViewBuilder
    private var general: some View {
        Section(L("Sprachen")) {
            LanguageSection(translator: translator, state: state)
            HStack {
                Picker(L("Stimme"), selection: $voice) {
                    Text(L("Automatisch (beste)")).tag("")
                    ForEach(PiperCatalog.voices(for: sourceLang).filter(\.isInstalled)) { v in
                        Text("\(v.name) · Piper").tag(v.tag)
                    }
                    ForEach(SpeechMaker.voices(for: sourceLang), id: \.identifier) { v in
                        Text(SpeechMaker.label(v)).tag(v.identifier)
                    }
                }
                .id(piper.revision)
                Button {
                    VoicePreview.play(language: sourceLang)
                } label: {
                    Image(systemName: "play.circle")
                }
                .buttonStyle(.borderless)
                .help(L("Probe hören"))
            }
            Button(L("Stimmen verwalten…")) { VoiceSettings.open() }
            Text(L("Bessere Stimmen: Bedienungshilfen → Gesprochene Inhalte → Systemstimme → Stimmen verwalten. Oder in den Systemeinstellungen nach „Stimme“ suchen."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Section(L("Neuronale Stimmen (Piper)")) {
            ForEach(PiperCatalog.voices(for: sourceLang)) { v in
                PiperRow(voice: v, downloads: piper)
            }
            if PiperCatalog.voices(for: sourceLang).isEmpty {
                Text(L("Für diese Sprache gibt es noch keine Piper-Stimme.")).foregroundStyle(.secondary)
            }
            if let error = piper.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Text(L("Natürlich klingende Stimmen, offline. Einmal herunterladen (von GitHub, mit Prüfsumme); jede Stimme hat ihre eigene Lizenz (MODEL_CARD im Ordner der Stimme)."))
                .font(.caption).foregroundStyle(.secondary)
        }
        // Shared by all tabs of the main window.
        Section("Anki") {
            TextField(L("AnkiConnect-Port"), value: $ankiPort, format: .number.grouping(.never))
            Toggle(L("Audio für jede Karte erzeugen"), isOn: $makeAudio)
            Picker(L("Audioformat"), selection: $audioFormat) {
                Text(L("MP3 – läuft überall, auch auf AnkiWeb")).tag("mp3")
                Text(L("M4A (AAC) – nicht auf AnkiWeb")).tag("m4a")
            }
        }
        Section(L("System")) {
            Toggle(L("Beim Anmelden starten"), isOn: $state.launchAtLogin)
                .onChange(of: state.launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        state.launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
        }
    }

    @ViewBuilder
    private var copy: some View {
        Section("Anki") {
            TextField(L("Deck"), text: $deck)
            Toggle("🎧 " + L("Neue Karten als Hörkarten"), isOn: $listening)
        }
        Section(L("Wörterbuch")) {
            Toggle(L("Erklärungen von der KI und aus dem Wiktionary (online: die KI bekommt Wort und Satz, Wiktionary nur das Wort)"), isOn: $dictionary)
            Text(L("Bei 1–3 Wörtern automatisch nachschlagen."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Section(L("Markieren überall")) {
            Toggle(L("Symbol neben markiertem Text zeigen"), isOn: $showIcon)
            Toggle(L("Notfalls mit ⌘C lesen (für Apps, die die Markierung nicht freigeben)"), isOn: $copyFallback)
            Text(L("Tastenkürzel ⌥⌘A: Markierung sofort als Karte senden."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(controller.accessibilityTrusted ? L("Bedienungshilfen: erlaubt ✓") : L("Bedienungshilfen: nicht erlaubt"))
                    .foregroundStyle(controller.accessibilityTrusted ? .green : .orange)
                Spacer()
                if !controller.accessibilityTrusted {
                    Button(L("Erlauben")) { SelectionReader.requestAccess() }
                }
            }
        }
        Section(L("Zwischenablage")) {
            Toggle(L("Verlauf pausieren"), isOn: $pauseClipboard)
            Stepper(L("Höchstens %d Einträge", historyLimit), value: $historyLimit, in: 20...1000, step: 20)
            Picker(L("Automatisch löschen nach"), selection: $historyDays) {
                Text(L("1 Tag")).tag(1)
                Text(L("%d Tagen", 7)).tag(7)
                Text(L("%d Tagen", 30)).tag(30)
                Text(L("Nie")).tag(0)
            }
            Text(L("Der Verlauf ist verschlüsselt (Schlüssel im Schlüsselbund). Passwörter, API-Schlüssel, Tokens und Codes werden nie gespeichert. Alles bleibt auf diesem Mac."))
                .font(.caption).foregroundStyle(.secondary)
        }
        neverStore
    }

    @ViewBuilder
    private var correction: some View {
        Section("Anki") {
            TextField(L("Deck"), text: $correctionDeck, prompt: Text(Prefs.defaultCorrectionDeck))
            LabeledContent(L("Korrekturkarten"), value: L("Lücken – eine Karte pro Fehler"))
        }
    }

    /// Built-in rules (locked) and the user's own patterns.
    var neverStore: some View {
        Section(L("Nie speichern")) {
            DisclosureGroup(L("Eingebaute Muster (%d)", SecretDetector.builtInRules.count
                              + SecretDetector.heuristicLabels.count + 1)) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(SecretDetector.builtInRules.map(\.label) + SecretDetector.heuristicLabels
                            + ["Alles aus Passwort-Managern (Passwörter, 1Password, Bitwarden, Schlüsselbund)"],
                            id: \.self) { label in
                        Label(L(label), systemImage: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            ForEach(patterns.patterns, id: \.self) { pattern in
                // LabeledContent is how a grouped Form expects a row with a
                // trailing control; a plain HStack row swallowed the click.
                LabeledContent {
                    Button(role: .destructive) { patterns.remove(pattern) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help(L("Muster entfernen"))
                } label: {
                    Text(pattern).font(.system(.body, design: .monospaced))
                }
                .contextMenu {
                    Button(L("Muster entfernen"), role: .destructive) { patterns.remove(pattern) }
                }
            }
            HStack {
                // In a grouped Form a titled TextField turns the title into a
                // label and the field itself has no border: nobody saw where to type.
                TextField("", text: $patterns.draft, prompt: Text(L("Eigenes Muster, z. B. Kundennummer")))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity)
                    .onSubmit { patterns.add() }
                Button(L("Hinzufügen")) { patterns.add() }
                    .disabled(patterns.draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error = patterns.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if let notice = patterns.notice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
            }
            Text(L("Text, der irgendwo vorkommt (Groß-/Kleinschreibung egal), oder /regulärer Ausdruck/. Passende Einträge werden sofort und endgültig aus dem Verlauf gelöscht. Deine Muster werden verschlüsselt gespeichert."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// First start: languages, Accessibility, Anki. Shown once.
struct WelcomeView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var translator: Translator
    @ObservedObject var anki: AnkiService
    @ObservedObject private var state = SettingsState()
    let done: () -> Void

    @AppStorage(L10n.key) private var appLanguage = L10n.language

    init(controller: AppController, done: @escaping () -> Void) {
        self.controller = controller
        translator = controller.translator
        anki = controller.anki
        self.done = done
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                    .phaseAnimator([0.0, -5.0]) { icon, lift in
                        icon.offset(y: lift)
                    } animation: { _ in .easeInOut(duration: 2.2) }
                Text(L("Willkommen bei Clipout")).font(.system(size: 24, weight: .bold, design: .rounded))
                Text(L("Markiere irgendwo einen Satz und mach mit einem Klick eine Anki-Karte daraus."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            .padding(.top, 24).padding(.horizontal, 24)
            .appearAnimation()

            Form {
                Section(L("Sprachen")) {
                    LanguageSection(translator: translator, state: state, compact: true)
                }
                Section {
                    step(done: controller.accessibilityTrusted, title: L("Bedienungshilfen erlauben"),
                         detail: L("Damit Clipout markierten Text in anderen Apps lesen kann."),
                         button: L("Erlauben")) { SelectionReader.requestAccess() }
                    step(done: anki.isUp, title: L("Anki mit AnkiConnect"),
                         detail: anki.isUp ? L("Verbunden ✓") : L("Anki öffnen. AnkiConnect-Add-on: Code 2055492159."),
                         button: nil) {}
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .appearAnimation(delay: 0.12)

            HStack {
                Spacer()
                Button(action: done) {
                    Label(L("Los geht's"), systemImage: "arrow.right")
                        .labelStyle(TrailingIconLabel())
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            .appearAnimation(delay: 0.2)
        }
        .frame(width: 500, height: 620)
        .background(
            LinearGradient(colors: [Color.accentColor.opacity(0.12), .clear], startPoint: .top, endPoint: .center)
        )
        .id(appLanguage)
    }

    private func step(done: Bool, title: String, detail: String, button: String?,
                      action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(done ? .green : .secondary)
                .font(.title3)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).bold()
                Text(detail).font(.caption).foregroundStyle(.secondary).contentTransition(.opacity)
            }
            Spacer()
            if let button, !done {
                Button(button, action: action)
                    .buttonStyle(SoftButtonStyle(tint: .accentColor))
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(Motion.smooth, value: done)
    }
}

/// Title first, then the icon: "Los geht's →".
struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var anki: AnkiService

    var body: some View {
        Image(systemName: anki.isUp ? "rectangle.and.text.magnifyingglass" : "rectangle.dashed")
    }
}

/// One Piper voice in Settings: download, progress, or delete.
struct PiperRow: View {
    let voice: PiperVoice
    @ObservedObject var downloads: PiperDownloads

    var body: some View {
        LabeledContent {
            if let done = downloads.progress[voice.id] {
                ProgressView(value: done).frame(width: 120)
            } else if voice.isInstalled {
                Button(role: .destructive) { downloads.remove(voice) } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help(L("Stimme löschen"))
            } else {
                Button(L("Laden (%@)", ByteCountFormatter.string(fromByteCount: Int64(voice.bytes), countStyle: .file))) {
                    downloads.install(voice)
                }
            }
        } label: {
            Text(voice.name)
            Text(voice.id).font(.caption).foregroundStyle(.secondary)
        }
        // No .id(revision) here: every row got the same identity, and the
        // list showed one voice three times.
    }
}
