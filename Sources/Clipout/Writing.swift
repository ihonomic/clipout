import ClipoutCore
import SwiftUI

// MARK: - Data

/// One line of the writing editor and what the AI said about it.
struct WritingLine: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        /// What you write (checked by the AI).
        case text
        /// The AI's turn in a conversation.
        case ai
        /// Where a conversation starts: `text` holds its topic.
        case topic
    }

    var id = UUID()
    var kind = Kind.text
    var text = ""
    /// The text the result belongs to; a changed line is checked again.
    var checkedText: String?
    var check: LineCheck?
    var error: String?
    /// Gaps you switched off before sending (as in the text correction).
    var off: Set<Int> = []
    var sent = false
    /// Wrong tries at writing the corrected sentence yourself.
    var attempts: [String] = []
    /// Written right once: the practice is done.
    var practiced = false
    /// The first result and when it came: the statistics count this one,
    /// so a sentence fixed afterwards doesn't count as right first time.
    var firstCheck: LineCheck?
    var checkedAt: Date?
    /// The correction folded to one line.
    var collapsed = false
    /// What you wrote, once the line holds the corrected sentence.
    var original: String?
    /// Which AI checked the line, e.g. "Claude (opus-5-5)".
    var checkedBy: String?

    init(kind: Kind = .text, text: String = "") {
        self.kind = kind
        self.text = text
    }

    // Texts saved before a field existed still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .text
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        checkedText = try c.decodeIfPresent(String.self, forKey: .checkedText)
        check = try c.decodeIfPresent(LineCheck.self, forKey: .check)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        off = try c.decodeIfPresent(Set<Int>.self, forKey: .off) ?? []
        sent = try c.decodeIfPresent(Bool.self, forKey: .sent) ?? false
        attempts = try c.decodeIfPresent([String].self, forKey: .attempts) ?? []
        practiced = try c.decodeIfPresent(Bool.self, forKey: .practiced) ?? false
        firstCheck = try c.decodeIfPresent(LineCheck.self, forKey: .firstCheck) ?? check
        checkedAt = try c.decodeIfPresent(Date.self, forKey: .checkedAt)
        collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        original = try c.decodeIfPresent(String.self, forKey: .original)
        checkedBy = try c.decodeIfPresent(String.self, forKey: .checkedBy)
    }

    var row: CorrectionRow? {
        if case .corrected(_, let row)? = check { return row }
        return nil
    }
}

/// One text in the history.
struct WritingDoc: Codable, Identifiable, Equatable {
    var id = UUID()
    var created = Date()
    var lines = [WritingLine()]
    /// The topic while you are in a conversation; nil while you just write.
    var conversation: String?
    /// Who the AI plays in that conversation (nil: a partner for a free topic).
    var role: String?

    private var written: [WritingLine] {
        lines.filter { $0.kind == .text && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    var title: String {
        written.first?.text.trimmingCharacters(in: .whitespaces)
            ?? lines.first { $0.kind == .topic }.map { "💬 " + $0.text } ?? L("Neuer Text")
    }
    var writtenCount: Int { written.count }
    var correctedCount: Int {
        lines.filter { if case .corrected? = $0.check { return true } else { return false } }.count
    }
    var isEmpty: Bool { writtenCount == 0 }
}

// MARK: - Model

/// The live writing editor: each line is checked by the AI as soon as you
/// leave it, and each corrected line can become correction cards.
@MainActor
final class WritingModel: ObservableObject {
    @Published private(set) var docs: [WritingDoc] = []
    @Published var currentID: UUID?
    /// Lines the AI is working on right now.
    @Published private(set) var checking: Set<UUID> = []
    @Published private(set) var sending: Set<UUID> = []
    /// What you are typing in each practice line (not saved).
    @Published var drafts: [UUID: String] = [:]
    /// What the last wrong practice try got wrong, by line (not saved).
    @Published private(set) var hints: [UUID: LiveCheck.Difference] = [:]
    @Published var showingStats = false
    /// The line whose cards are shown before sending.
    @Published var previewing: UUID?
    /// The text waiting for "delete?" to be confirmed.
    @Published var confirmingDelete: UUID?
    /// The topic dialog is open.
    @Published var choosingTopic = false
    /// AI turns being written right now.
    @Published private(set) var replying: Set<UUID> = []
    /// Installed Ollama models; nil while Ollama isn't running.
    @Published private(set) var ollamaModels: [String]?
    @Published private(set) var claudeFound = WritingAI.claudePath != nil
    private var tasks: [UUID: Task<Void, Never>] = [:]

    var current: WritingDoc? { docs.first { $0.id == currentID } }

    func load() {
        docs = SealedFile.load([WritingDoc].self, from: Paths.writing) ?? []
        // A check cut off by quitting starts again when you leave the line.
        if docs.isEmpty { docs = [WritingDoc()] }
        // Lines practised before the right sentence replaced them get it now.
        for d in docs.indices {
            for l in docs[d].lines.indices {
                // Corrections of trifles only (first letter, full stop) count as right.
                for keyPath in [\WritingLine.check, \WritingLine.firstCheck] {
                    if case .corrected(let sentence, _)? = docs[d].lines[l][keyPath: keyPath],
                       LiveCheck.onlyTrifles(sentence, docs[d].lines[l].original ?? docs[d].lines[l].text) {
                        docs[d].lines[l][keyPath: keyPath] = .correct
                    }
                }
                let line = docs[d].lines[l]
                if line.practiced, line.original == nil, case .corrected(let sentence, _)? = line.check {
                    docs[d].lines[l].original = line.text
                    docs[d].lines[l].text = sentence
                    docs[d].lines[l].checkedText = sentence
                }
            }
        }
        currentID = docs.first?.id
        ensureWritableLine()
    }

    private func save() {
        SealedFile.save(docs, to: Paths.writing)
    }

    func refreshStatus() async {
        claudeFound = WritingAI.claudePath != nil
        ollamaModels = await WritingAI.ollamaModels()
    }

    // MARK: Texts

    /// Every text keeps a line you can write in.
    func ensureWritableLine() {
        guard let d = docs.firstIndex(where: { $0.id == currentID }),
              !docs[d].lines.contains(where: { $0.kind == .text }) else { return }
        docs[d].lines.append(WritingLine())
    }

    func newDoc() {
        if let empty = docs.first(where: \.isEmpty) {
            currentID = empty.id
            ensureWritableLine()
            return
        }
        let doc = WritingDoc()
        docs.insert(doc, at: 0)
        currentID = doc.id
        save()
    }

    func delete(_ id: UUID) {
        docs.removeAll { $0.id == id }
        if docs.isEmpty { docs = [WritingDoc()] }
        if currentID == id { currentID = docs.first?.id }
        save()
    }

    // MARK: Lines

    private func withLine(_ id: UUID, _ change: (inout WritingLine) -> Void) {
        for d in docs.indices {
            if let l = docs[d].lines.firstIndex(where: { $0.id == id }) {
                change(&docs[d].lines[l])
                return
            }
        }
    }

    func line(_ id: UUID) -> WritingLine? {
        docs.lazy.flatMap(\.lines).first { $0.id == id }
    }

    func text(of id: UUID) -> Binding<String> {
        Binding(get: { [weak self] in self?.line(id)?.text ?? "" },
                set: { [weak self] value in self?.withLine(id) { $0.text = value } })
    }

    /// Enter: the next line, a new one at the end.
    func lineAfter(_ id: UUID) -> UUID? {
        guard let d = docs.firstIndex(where: { $0.id == currentID }),
              let l = docs[d].lines.firstIndex(where: { $0.id == id }) else { return nil }
        // In a conversation the AI answers the line you just finished,
        // unless an answer already follows it.
        if docs[d].conversation != nil, docs[d].lines[l].kind == .text,
           !docs[d].lines[l].text.trimmingCharacters(in: .whitespaces).isEmpty,
           let topicIndex = docs[d].lines.lastIndex(where: { $0.kind == .topic }), topicIndex < l,
           !docs[d].lines[(l + 1)...].contains(where: { $0.kind != .text || !$0.text.isEmpty }) {
            let answer = WritingLine(kind: .ai)
            docs[d].lines.insert(answer, at: l + 1)
            if l + 2 >= docs[d].lines.count { docs[d].lines.append(WritingLine()) }
            let next = docs[d].lines[l + 2].id
            reply(answer.id)
            save()
            return next
        }
        if l + 1 < docs[d].lines.count, docs[d].lines[l + 1].kind == .text, docs[d].lines[l + 1].text.isEmpty {
            return docs[d].lines[l + 1].id
        }
        let new = WritingLine()
        docs[d].lines.insert(new, at: l + 1)
        return new.id
    }

    /// The next line you can write in, above or below (AI turns and topics are skipped).
    func neighbour(of id: UUID, by step: Int) -> UUID? {
        guard let lines = current?.lines, var l = lines.firstIndex(where: { $0.id == id }) else { return nil }
        repeat {
            l += step
            guard lines.indices.contains(l) else { return nil }
        } while lines[l].kind != .text
        return lines[l].id
    }

    /// Backspace on an empty line removes it; returns the line above.
    func removeEmpty(_ id: UUID) -> UUID? {
        guard let d = docs.firstIndex(where: { $0.id == currentID }), docs[d].lines.count > 1,
              let l = docs[d].lines.firstIndex(where: { $0.id == id }), docs[d].lines[l].text.isEmpty
        else { return nil }
        docs[d].lines.remove(at: l)
        save()
        return docs[d].lines[..<min(l, docs[d].lines.count)].last { $0.kind == .text }?.id
            ?? docs[d].lines.first { $0.kind == .text }?.id
    }

    /// Deletes a line with its correction; the only line is emptied
    /// instead. Returns the line to go on writing in.
    func deleteLine(_ id: UUID) -> UUID? {
        guard let d = docs.firstIndex(where: { $0.lines.contains { $0.id == id } }),
              let l = docs[d].lines.firstIndex(where: { $0.id == id }) else { return nil }
        tasks[id]?.cancel()
        tasks[id] = nil
        checking.remove(id)
        drafts[id] = nil
        replying.remove(id)
        docs[d].lines.remove(at: l)
        if !docs[d].lines.contains(where: { $0.kind == .text }) { docs[d].lines.append(WritingLine()) }
        save()
        return docs[d].lines[min(l, docs[d].lines.count - 1)...].first { $0.kind == .text }?.id
            ?? docs[d].lines.last { $0.kind == .text }?.id
    }

    /// Leaving a line checks it, unless it is empty or unchanged.
    func leave(_ id: UUID) {
        guard let line = line(id), line.kind == .text else { return }
        let text = line.text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            withLine(id) { $0.check = nil; $0.error = nil; $0.checkedText = nil }
        } else if text != line.checkedText {
            check(id)
        }
        save()
    }

    func check(_ id: UUID) {
        guard let doc = docs.first(where: { $0.lines.contains { $0.id == id } }),
              let index = doc.lines.firstIndex(where: { $0.id == id }) else { return }
        let text = doc.lines[index].text.trimmingCharacters(in: .whitespaces)
        let before = doc.lines[..<index].map(\.text)
        tasks[id]?.cancel()
        hints[id] = nil
        checking.insert(id)
        withLine(id) { $0.error = nil }
        tasks[id] = Task { [weak self] in
            var result: LineCheck?
            var failure: String?
            var by: String?
            do {
                let (reply, checker) = try await WritingAI.check(line: text, before: before)
                by = checker
                result = LiveCheck.parse(reply, original: text,
                                         date: Date().formatted(.iso8601.year().month().day()))
                if result == nil { failure = L("Die Antwort der KI war nicht lesbar.") }
            } catch {
                failure = error.localizedDescription
            }
            guard let self, !Task.isCancelled else { return }
            withLine(id) { line in
                line.checkedText = failure == nil ? text : nil
                line.check = result ?? line.check
                line.error = failure
                line.off = []
                line.attempts = []
                line.practiced = false
                line.collapsed = false
                line.original = nil
                if let by { line.checkedBy = by }
                if line.firstCheck == nil, let result {
                    line.firstCheck = result
                    line.checkedAt = Date()
                }
                line.sent = false
            }
            checking.remove(id)
            tasks[id] = nil
            save()
        }
    }

    // MARK: Conversation

    /// Switches the current text to a conversation about `topic`: a divider,
    /// the AI's opening and an empty line for your answer (returned).
    func startConversation(topic: String, role: String?) -> UUID? {
        guard let d = docs.firstIndex(where: { $0.id == currentID }) else { return nil }
        while let last = docs[d].lines.last, last.kind == .text, last.text.isEmpty, last.check == nil {
            docs[d].lines.removeLast()
        }
        let opening = WritingLine(kind: .ai)
        let answer = WritingLine()
        docs[d].lines += [WritingLine(kind: .topic, text: topic), opening, answer]
        docs[d].conversation = topic
        docs[d].role = role
        reply(opening.id)
        save()
        return answer.id
    }

    /// Back to plain writing: lines are still checked, the AI doesn't answer.
    func endConversation() {
        guard let d = docs.firstIndex(where: { $0.id == currentID }) else { return }
        docs[d].conversation = nil
        docs[d].role = nil
        save()
    }

    /// Lets the AI write the turn `id`, from the conversation above it.
    func reply(_ id: UUID) {
        guard let doc = docs.first(where: { $0.lines.contains { $0.id == id } }),
              let topic = doc.conversation,
              let index = doc.lines.firstIndex(where: { $0.id == id }) else { return }
        let start = doc.lines[..<index].lastIndex(where: { $0.kind == .topic }).map { $0 + 1 } ?? 0
        let turns = doc.lines[start..<index].compactMap { line -> Conversation.Turn? in
            switch line.kind {
            case .ai: return Conversation.Turn(fromAI: true, text: line.text)
            case .text: return Conversation.Turn(fromAI: false, text: line.text)
            case .topic: return nil
            }
        }
        let role = doc.role
        replying.insert(id)
        withLine(id) { $0.error = nil }
        Task { [weak self] in
            var text: String?
            var failure: String?
            do {
                text = try await WritingAI.converse(topic: topic, role: role, turns: turns)
                if text?.isEmpty ?? true { failure = L("Die Antwort der KI war leer.") }
            } catch {
                failure = error.localizedDescription
            }
            guard let self else { return }
            withLine(id) { line in
                if let text, failure == nil { line.text = text }
                line.error = failure
            }
            replying.remove(id)
            save()
        }
    }

    func draft(of id: UUID) -> Binding<String> {
        Binding(get: { [weak self] in self?.drafts[id] ?? "" },
                set: { [weak self] value in self?.drafts[id] = value })
    }

    /// Checks a practice try against the corrected sentence; true when right.
    func practice(_ id: UUID) -> Bool {
        let attempt = (drafts[id] ?? "").trimmingCharacters(in: .whitespaces)
        guard !attempt.isEmpty, let line = line(id), case .corrected(let sentence, _)? = line.check else { return false }
        let right = LiveCheck.matches(attempt, sentence)
        withLine(id) { line in
            if right {
                hints[id] = nil
                line.practiced = true
                // The line now holds the right sentence; checked already, so
                // leaving it doesn't ask the AI again.
                line.original = line.text
                line.text = sentence
                line.checkedText = sentence
            } else {
                hints[id] = LiveCheck.difference(attempt, sentence)
                line.attempts.append(attempt)
            }
        }
        drafts[id] = nil
        save()
        return right
    }

    func toggleCollapsed(_ id: UUID) {
        withLine(id) { $0.collapsed.toggle() }
        save()
    }

    /// Every checked line, for the statistics: lines checked before the
    /// date was kept get the date of their text.
    var records: [WritingRecord] {
        docs.flatMap { doc in
            doc.lines.compactMap { line -> WritingRecord? in
                guard let first = line.firstCheck else { return nil }
                var tags: [String] = []
                if case .corrected(_, let row?) = first { tags = row.tags }
                return WritingRecord(date: line.checkedAt ?? doc.created, correct: first == .correct, tags: tags,
                                     tries: line.practiced ? line.attempts.count + 1 : nil)
            }
        }
    }

    func toggleGap(_ id: UUID, _ gap: Int) {
        withLine(id) { $0.off.formSymmetricDifference([gap]) }
        save()
    }

    func send(_ id: UUID, with controller: AppController) async {
        guard let line = line(id), let row = line.row?.withoutGaps(line.off), row.cardCount > 0,
              !sending.contains(id) else { return }
        sending.insert(id)
        let notes = await correctionNotes(for: [row], controller: controller)
        _ = await controller.anki.send(notes)
        withLine(id) { $0.sent = true }
        sending.remove(id)
        save()
    }
}

// MARK: - Colors

/// Kinds of mistake, grouped for colour: the bar beside a correction and
/// the charts. Fixed order and a colour-blind-safe palette (checked for
/// light and dark); green is left out because green means "right".
enum MistakeGroup: Int, CaseIterable {
    case wordOrder, verb, grammarCase, vocabulary, separable, other

    var title: String {
        switch self {
        case .wordOrder: return L("Wortstellung")
        case .verb: return L("Verbform")
        case .grammarCase: return L("Kasus")
        case .vocabulary: return L("Wortschatz & Ausdruck")
        case .separable: return L("Trennbare Verben")
        case .other: return L("Sonstiges")
        }
    }

    var color: Color {
        let (light, dark): (UInt32, UInt32) = switch self {
        case .wordOrder: (0x2a78d6, 0x3987e5)
        case .verb: (0xeb6834, 0xd95926)
        case .grammarCase: (0x1baf7a, 0x199e70)
        case .vocabulary: (0xeda100, 0xc98500)
        case .separable: (0xe87ba4, 0xd55181)
        case .other: (0x6250d6, 0x9085e9)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }

    init(kind: String?) {
        switch kind {
        case "Wortstellung": self = .wordOrder
        case "Verbform", "Modalverb", "Passiv": self = .verb
        case "Kasus", "Reflexiv": self = .grammarCase
        case "Wortschatz", "FalscherFreund", "Ausdruck": self = .vocabulary
        case "TrennbaresVerb": self = .separable
        default: self = .other
        }
    }
}

enum MistakeColor {
    static func of(_ tags: [String]) -> Color {
        MistakeGroup(kind: WritingStats.mainKind(tags)).color
    }
}

// MARK: - Views

struct WritingView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var model: WritingModel
    @AppStorage(Prefs.writingEngineKey) private var engine = "claude"
    @AppStorage(Prefs.writingOllamaModelKey) private var ollamaModel = "qwen3:14b"
    @FocusState private var focus: UUID?
    /// The practice line under a correction, by the id of its line.
    @FocusState private var practiceFocus: UUID?
    /// Scrolled to the end of the text (else the "down" button shows).
    @State private var atBottom = true
    /// Follow new content down; off once you scroll up yourself, on again
    /// at the bottom. Growing content alone doesn't turn it off.
    @State private var follow = true
    private static let bottomID = "clipout-writing-bottom"

    var body: some View {
        HStack(spacing: 0) {
            history
                .frame(width: 210)
            Divider()
            VStack(spacing: 0) {
                toolbar
                Divider()
                if model.showingStats {
                    WritingStatsView(model: model)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else {
                    editor
                        .transition(.opacity)
                }
            }
        }
        .task { await model.refreshStatus() }
        .onChange(of: focus) { old, _ in
            if let old { model.leave(old) }
        }
        .sheet(isPresented: $model.choosingTopic) {
            TopicDialog(current: model.current?.conversation) { topic, role in
                model.choosingTopic = false
                if let next = model.startConversation(topic: topic, role: role) {
                    withAnimation(.spring(duration: 0.4)) { focus = next }
                }
            } cancel: {
                model.choosingTopic = false
            }
        }
    }

    // MARK: History

    private var history: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Verlauf"))
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .textCase(.uppercase).tracking(0.8)
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(model.docs) { doc in
                        HistoryRow(doc: doc, selected: doc.id == model.currentID) {
                            model.confirmingDelete = doc.id
                        }
                        .onTapGesture {
                            withAnimation(.snappy) { model.currentID = doc.id }
                        }
                        .contextMenu {
                            Button(L("Löschen …"), role: .destructive) { model.confirmingDelete = doc.id }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            Button {
                withAnimation(.snappy) { model.newDoc() }
                focus = model.current?.lines.first?.id
            } label: {
                Label(L("Neuer Text"), systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
            .padding(12)
        }
        .background(.background.secondary)
        .confirmationDialog(L("Diesen Text löschen?"),
                            isPresented: Binding(get: { model.confirmingDelete != nil },
                                                 set: { if !$0 { model.confirmingDelete = nil } })) {
            Button(L("Löschen"), role: .destructive) {
                if let id = model.confirmingDelete {
                    withAnimation(.snappy) { model.delete(id) }
                }
                model.confirmingDelete = nil
            }
            Button(L("Abbrechen"), role: .cancel) { model.confirmingDelete = nil }
        } message: {
            Text(L("Alle Zeilen, Korrekturen und Übungen dieses Textes gehen verloren. Karten, die schon in Anki sind, bleiben dort."))
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $engine) {
                Text("Claude Code").tag("claude")
                Text("Ollama").tag("ollama")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            Picker("", selection: Binding(
                get: { model.current?.conversation == nil ? "write" : "talk" },
                set: { mode in
                    if mode == "talk" { model.choosingTopic = true } else { model.endConversation() }
                })) {
                Label(L("Schreiben"), systemImage: "square.and.pencil").tag("write")
                Label(L("Gespräch"), systemImage: "bubble.left.and.bubble.right").tag("talk")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            .padding(.leading, 6)
            if engine == "ollama", let models = model.ollamaModels, !models.isEmpty {
                Picker("", selection: $ollamaModel) {
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 170)
            }
            Spacer()
            Button {
                withAnimation(.spring(duration: 0.4)) { model.showingStats.toggle() }
            } label: {
                Label(model.showingStats ? L("Zum Editor") : L("Statistik"),
                      systemImage: model.showingStats ? "square.and.pencil" : "chart.bar.xaxis")
            }
            .buttonStyle(.bordered)
            .tint(.purple)
            StatusDot(state: status)
            Text(statusText).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .onChange(of: engine) { Task { await model.refreshStatus() } }
    }

    private var status: StatusDot.State {
        if !model.checking.isEmpty { return .busy }
        if engine == "claude" { return model.claudeFound ? .ready : .down }
        return model.ollamaModels == nil ? .down : .ready
    }

    private var statusText: String {
        switch status {
        case .busy: return L("prüft …")
        case .ready: return engine == "claude" ? L("Claude bereit") : L("%@ bereit", ollamaModel)
        case .down: return engine == "claude" ? L("Claude Code nicht gefunden") : L("Ollama läuft nicht")
        }
    }

    // MARK: Editor

    private var editor: some View {
        ScrollViewReader { scroll in
            ScrollView {
                if let doc = model.current {
                  VStack(spacing: 0) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let numbers = lineNumbers(doc)
                        ForEach(doc.lines) { line in
                            Group {
                                switch line.kind {
                                case .text: lineView(line, number: numbers[line.id] ?? 0)
                                case .ai: AITurn(line: line, writing: model.replying.contains(line.id)) {
                                    model.reply(line.id)
                                }
                                case .topic: TopicDivider(topic: line.text)
                                }
                            }
                            .id(line.id)
                            .contextMenu {
                                if line.kind != .text {
                                    Button(L("Löschen"), role: .destructive) { delete(line.id) }
                                }
                            }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    // The whole width beside the history, with a margin.
                    .padding(.horizontal, 40).padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id(Self.bottomID)
                  }
                }
            }
            // A new scroll view for each text: the position of a long text
            // must not carry over and leave a short one out of sight.
            .id(model.currentID)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 60
            } action: { _, bottom in
                atBottom = bottom
            }
            .onScrollPhaseChange { old, new in
                // Only your own scrolling decides whether to follow.
                if new == .idle, old == .interacting || old == .decelerating { follow = atBottom }
            }
            .onChange(of: focus) { _, new in
                if let new {
                    if new == lastTextLine { follow = true }
                    withAnimation(.snappy) { scroll.scrollTo(new, anchor: .center) }
                }
            }
            // Something new below (a line, a correction, the AI's answer):
            // follow it down. Again after the slide-in animation, when the
            // new part has its full height.
            .onChange(of: growth) {
                guard follow else { return }
                Task { @MainActor in
                    for delay in [60, 450] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        withAnimation(.easeOut(duration: 0.25)) { scroll.scrollTo(Self.bottomID, anchor: .bottom) }
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !atBottom {
                    Button {
                        follow = true
                        withAnimation(.easeOut(duration: 0.35)) { scroll.scrollTo(Self.bottomID, anchor: .bottom) }
                        focus = lastTextLine
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Color.purple.gradient))
                            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .help(L("Nach unten"))
                    .padding(22)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3), value: atBottom)
        }
        .onAppear {
            if focus == nil { focus = model.current?.lines.last { $0.kind == .text }?.id }
        }
        .onChange(of: model.currentID) {
            model.ensureWritableLine()
            follow = true
            focus = model.current?.lines.last { $0.kind == .text }?.id
        }
    }

    private var lastTextLine: UUID? { model.current?.lines.last { $0.kind == .text }?.id }

    /// Changes when something new appears in the text, not while you type.
    private var growth: String {
        guard let doc = model.current else { return "" }
        let results = doc.lines.filter { $0.check != nil || $0.error != nil }.count
        let answers = doc.lines.filter { $0.kind == .ai && !$0.text.isEmpty }.count
        let practised = doc.lines.filter(\.practiced).count
        return "\(doc.id)|\(doc.lines.count)|\(results)|\(answers)|\(practised)|\(model.checking.count)|\(model.replying.count)"
    }

    /// Numbers count only your own lines, not the AI's.
    private func lineNumbers(_ doc: WritingDoc) -> [UUID: Int] {
        var numbers: [UUID: Int] = [:]
        for line in doc.lines where line.kind == .text { numbers[line.id] = numbers.count + 1 }
        return numbers
    }

    /// Corrected and practised: the line holds the right sentence.
    private func isDone(_ line: WritingLine) -> Bool {
        guard line.practiced, case .corrected? = line.check else { return false }
        return !model.checking.contains(line.id) && line.error == nil
    }

    private func lineView(_ line: WritingLine, number: Int) -> some View {
        let done = isDone(line)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(number)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .frame(width: 22, alignment: .trailing)
                // Vertical: a long sentence wraps instead of being cut off.
                // Enter still means "next line" (no line break in a line).
                TextField(number == 1 ? L("Schreib hier … Enter prüft die Zeile.") : "",
                          text: model.text(of: line.id), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17, design: .serif))
                    .lineLimit(1...8)
                    .focused($focus, equals: line.id)
                    .onKeyPress(.return) {
                        if let next = model.lineAfter(line.id) { focus = next }
                        return .handled
                    }
                    .onKeyPress(.upArrow) { move(from: line.id, by: -1) }
                    .onKeyPress(.downArrow) { move(from: line.id, by: 1) }
                    .onKeyPress(.delete) {
                        guard line.text.isEmpty, let previous = model.removeEmpty(line.id) else { return .ignored }
                        focus = previous
                        return .handled
                    }
                if focus == line.id, !(line.text.isEmpty && line.check == nil) {
                    Button {
                        delete(line.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(L("Zeile löschen"))
                    .transition(.opacity)
                }
                if line.check == .correct, line.checkedText == line.text.trimmingCharacters(in: .whitespaces) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .transition(.scale.combined(with: .opacity))
                }
                if done, line.row != nil {
                    AnkiButton(line: line, sending: model.sending.contains(line.id)) {
                        model.previewing = line.id
                    }
                    .popover(isPresented: Binding(get: { model.previewing == line.id },
                                                  set: { if !$0 { model.previewing = nil } }),
                             arrowEdge: .bottom) {
                        if let row = line.row {
                            CardPreview(line: line, row: row,
                                        toggle: { model.toggleGap(line.id, $0) }) {
                                model.previewing = nil
                                Task { await model.send(line.id, with: controller) }
                            }
                        }
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.vertical, 6)
            .padding(.trailing, done ? 14 : 0)
            .background {
                if done {
                    // Corrected and practised: a green border; the number of
                    // tries hangs on its corner.
                    RightCorner()
                        .stroke(Color.green.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .overlay(alignment: .trailing) {
                            TriesBadge(tries: line.attempts.count + 1)
                                .offset(x: 10)
                        }
                        .padding(.vertical, 1)
                        .padding(.trailing, -4)
                }
            }
            .overlay(alignment: .bottom) {
                // Ruled like a page.
                if !done { Rectangle().fill(.quaternary).frame(height: 1).padding(.leading, 34) }
            }

            Group {
                if model.checking.contains(line.id) {
                    CheckingDots().padding(.leading, 34)
                } else if let error = line.error {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button(L("Erneut prüfen")) { model.check(line.id) }
                            .controlSize(.small)
                    }
                    .padding(.leading, 34)
                } else if !done, case .corrected(let sentence, let row)? = line.check {
                    VStack(alignment: .leading, spacing: 8) {
                        let hidden = !line.practiced && !(model.drafts[line.id] ?? "").isEmpty
                        CorrectionCard(line: line, sentence: sentence, row: row,
                                       sending: model.sending.contains(line.id),
                                       toggle: { model.toggleGap(line.id, $0) },
                                       send: { Task { await model.send(line.id, with: controller) } },
                                       collapse: { withAnimation(.spring(duration: 0.3)) { model.toggleCollapsed(line.id) } })
                            // Covered while you type the sentence from memory.
                            .blur(radius: hidden ? 9 : 0)
                            .overlay {
                                if hidden {
                                    Label(L("Verdeckt: schreib den Satz aus dem Kopf."), systemImage: "eye.slash")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(.regularMaterial, in: Capsule())
                                }
                            }
                            .allowsHitTesting(!hidden)
                            .animation(.easeInOut(duration: 0.25), value: hidden)
                        PracticeView(line: line, sentence: sentence, draft: model.draft(of: line.id),
                                     hint: model.hints[line.id], focus: $practiceFocus) {
                            withAnimation(.spring(duration: 0.35)) {
                                if model.practice(line.id) {
                                    // On to the line below, if there is one: no new line.
                                    if let next = model.neighbour(of: line.id, by: 1) { focus = next }
                                } else {
                                    practiceFocus = line.id
                                }
                            }
                        }
                    }
                    .padding(.leading, 34)
                }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
        .padding(.bottom, 4)
        .contextMenu {
            Button(L("Zeile löschen"), role: .destructive) { delete(line.id) }
        }
        .animation(.spring(duration: 0.35), value: line.check)
        .animation(.spring(duration: 0.4), value: done)
        .animation(.spring(duration: 0.35), value: model.checking.contains(line.id))
    }

    private func delete(_ id: UUID) {
        withAnimation(.spring(duration: 0.3)) {
            let next = model.deleteLine(id)
            focus = next
        }
    }

    private func move(from id: UUID, by step: Int) -> KeyPress.Result {
        guard let target = model.neighbour(of: id, by: step) else { return .ignored }
        focus = target
        return .handled
    }
}

/// Only the right end of a frame: a rounded bracket whose ends run a
/// little way back along the top and bottom.
private struct RightCorner: Shape {
    var radius: CGFloat = 9
    var tail: CGFloat = 22

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(radius, rect.height / 2)
        path.move(to: CGPoint(x: rect.maxX - r - tail, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - r - tail, y: rect.maxY))
        return path
    }
}

/// The AI's turn in a conversation: a speech bubble.
private struct AITurn: View {
    let line: WritingLine
    let writing: Bool
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.purple.gradient))
            Group {
                if writing {
                    CheckingDots(label: L("schreibt …"))
                } else if let error = line.error {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button(L("Erneut versuchen"), action: retry).controlSize(.small)
                    }
                } else {
                    Text(line.text)
                        .font(.system(size: 16, design: .serif))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.purple.opacity(0.10),
                        in: UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 14,
                                                   bottomTrailingRadius: 14, topTrailingRadius: 14))
            Spacer(minLength: 80)
        }
        .padding(.leading, 30)
        .padding(.vertical, 8)
    }
}

/// Where a conversation starts.
private struct TopicDivider: View {
    let topic: String

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Color.purple.opacity(0.3)).frame(height: 1)
            Label(L("Gespräch: %@", topic), systemImage: "bubble.left.and.bubble.right.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.purple)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.purple.opacity(0.10), in: Capsule())
            Rectangle().fill(Color.purple.opacity(0.3)).frame(height: 1)
        }
        .padding(.leading, 34)
        .padding(.vertical, 12)
    }
}

/// Choosing what to talk about: a scene where the AI plays a role, or a
/// topic of your own.
private struct TopicDialog: View {
    let current: String?
    let start: (String, String?) -> Void
    let cancel: () -> Void
    @State private var chosen: Int?
    @State private var own = ""

    private static let scenes: [(icon: String, title: String, role: String?)] = [
        ("cup.and.saucer.fill", L("Im Café bestellen"), L("Kellnerin in einem Café")),
        ("stethoscope", L("Beim Arzt"), L("Ärztin in einer Hausarztpraxis")),
        ("briefcase.fill", L("Vorstellungsgespräch"), L("Personalerin in einem Tech-Unternehmen")),
        ("house.fill", L("Wohnungssuche"), L("Vermieter einer Wohnung in der Stadt")),
        ("person.2.fill", L("Smalltalk bei der Arbeit"), L("Kollege im Büro")),
        ("newspaper.fill", L("Nachrichten des Tages"), nil),
    ]

    private var ownTopic: String { own.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Worüber möchtest du sprechen?")).font(.title3.weight(.semibold))
            Text(L("Bei einer Szene spielt die KI die passende Rolle. Bei einem eigenen Thema ist sie dein Gesprächspartner."))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                ForEach(Self.scenes.indices, id: \.self) { i in
                    let scene = Self.scenes[i]
                    Button {
                        chosen = i
                        own = ""
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: scene.icon).foregroundStyle(.purple).frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(scene.title).font(.body.weight(.medium))
                                if let role = scene.role {
                                    Text(L("KI spielt: %@", role)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if chosen == i { Image(systemName: "checkmark.circle.fill").foregroundStyle(.purple) }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(chosen == i ? Color.purple.opacity(0.14) : Color.secondary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Text(L("Eigenes Thema:")).foregroundStyle(.secondary)
                TextField(L("z. B. KI in der Wirtschaft"), text: $own)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: own) { if !ownTopic.isEmpty { chosen = nil } }
                    .onSubmit(startChosen)
            }
            HStack {
                if let current {
                    Text(L("Jetzt: %@", current)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Abbrechen"), role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(L("Starten"), action: startChosen)
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen == nil && ownTopic.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 460)
    }

    private func startChosen() {
        if !ownTopic.isEmpty {
            start(ownTopic, nil)
        } else if let chosen {
            start(Self.scenes[chosen].title, Self.scenes[chosen].role)
        }
    }
}

/// How many tries a practised line took: green at the first, else orange.
private struct TriesBadge: View {
    let tries: Int

    var body: some View {
        Text("\(tries)")
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Circle().fill(tries == 1 ? Color.green.gradient : Color.orange.gradient))
            .overlay(Circle().strokeBorder(.background, lineWidth: 2))
            .help(tries == 1 ? L("1 Versuch") : L("%d Versuche", tries))
    }
}

/// Opens the card preview; a tick once sent.
private struct AnkiButton: View {
    let line: WritingLine
    let sending: Bool
    let open: () -> Void

    var body: some View {
        if line.sent {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .help(L("An Anki gesendet"))
        } else if sending {
            ProgressView().controlSize(.mini)
        } else {
            Button(action: open) {
                Image(systemName: "plus.rectangle.on.rectangle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.purple)
            .help(L("Karten ansehen und an Anki senden"))
        }
    }
}

/// The cards before they go to Anki: click a gap to leave its card out.
private struct CardPreview: View {
    let line: WritingLine
    let row: CorrectionRow
    let toggle: (Int) -> Void
    let send: () -> Void

    var body: some View {
        let count = row.withoutGaps(line.off).cardCount
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Vorschau der Karten")).font(.headline)
            Text(L("Klick auf eine Lücke: keine Karte dafür (noch mal klicken: wieder an)."))
                .font(.caption).foregroundStyle(.secondary)
            CorrectionRowView(row: row, off: line.off, toggle: toggle)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button {
                    send()
                } label: {
                    Label(count == 1 ? L("1 Karte an Anki senden") : L("%d Karten an Anki senden", count),
                          systemImage: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .keyboardShortcut(.defaultAction)
                .disabled(count == 0)
            }
        }
        .padding(16)
        .frame(width: 520)
    }
}

/// Under a correction: you write the corrected sentence yourself until it
/// is right. Wrong tries stay, their wrong words in red.
private struct PracticeView: View {
    let line: WritingLine
    let sentence: String
    @Binding var draft: String
    /// What the last wrong try got wrong.
    let hint: LiveCheck.Difference?
    var focus: FocusState<UUID?>.Binding
    let submit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            practice
            // From the second wrong try on: the first one you work out alone.
            if !line.practiced, line.attempts.count >= 2, let hint, !hintText(hint).isEmpty {
                Label(hintText(hint), systemImage: "lightbulb.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.leading, 24)
                    .transition(.opacity)
            }
        }
    }

    /// "Es fehlt: „ein bisschen mit“ · Statt „vibe“: „groove“"
    private func hintText(_ hint: LiveCheck.Difference) -> String {
        (hint.changed.map { L("Statt „%@“: „%@“", $0.wrote, $0.should) }
            + hint.missing.map { L("Es fehlt: „%@“", $0) }
            + hint.extra.map { L("Zu viel: „%@“", $0) })
            .joined(separator: " · ")
    }

    @ViewBuilder
    private var practice: some View {
        Group {
            if line.practiced {
                Label(line.attempts.isEmpty ? L("Richtig!") : (line.attempts.count == 1 ? L("Richtig! Nach 1 Fehlversuch.")
                                                         : L("Richtig! Nach %d Fehlversuchen.", line.attempts.count)),
                      systemImage: "checkmark.seal.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.turn.down.right")
                        .foregroundStyle(.purple)
                    TextField(line.attempts.isEmpty ? L("Schreib den richtigen Satz noch einmal …")
                                                    : L("Noch einmal … (Versuch %d)", line.attempts.count + 1),
                              text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, design: .serif))
                        .lineLimit(1...8)
                        .focused(focus, equals: line.id)
                        .onKeyPress(.return) {
                            submit()
                            return .handled
                        }
                }
                .padding(.vertical, 5)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.purple.opacity(0.35)).frame(height: 1).padding(.leading, 24)
                }
                // Each wrong try shakes the line once, like a wrong password.
                .modifier(Shake(times: CGFloat(line.attempts.count)))
                .animation(.linear(duration: 0.4), value: line.attempts.count)
            }
        }
        .padding(.leading, 16)
    }
}

/// Moves a view left and right three times for each step of `times`.
private struct Shake: GeometryEffect {
    var times: CGFloat
    var animatableData: CGFloat {
        get { times }
        set { times = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(times * .pi * 6), y: 0))
    }
}

/// The correction under a line: coloured bar by kind of mistake, the
/// corrected sentence, original in red and tip in green (as on the card).
/// Folds to one line with the arrow.
private struct CorrectionCard: View {
    let line: WritingLine
    let sentence: String
    let row: CorrectionRow?
    let sending: Bool
    let toggle: (Int) -> Void
    let send: () -> Void
    let collapse: () -> Void

    private var color: Color { MistakeColor.of(row?.tags ?? []) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color.gradient)
                .frame(width: 4)
            Button(action: collapse) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(line.collapsed ? 0 : 90))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(color)
                    .frame(width: 14, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(line.collapsed ? L("Korrektur aufklappen") : L("Korrektur einklappen"))
            if line.collapsed {
                Text(sentence)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: collapse)
                if line.sent {
                    Image(systemName: "checkmark").foregroundStyle(.green).font(.caption.weight(.bold))
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if let row {
                        CorrectionRowView(row: row, off: line.off, toggle: toggle)
                        if let by = line.checkedBy {
                            Text(L("geprüft von %@", by)).font(.caption2).foregroundStyle(.tertiary)
                        }
                    } else {
                        Text(sentence).font(.system(size: 14, weight: .medium))
                        if let original = line.original {
                            Text(L("Original: %@", original)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(L("Korrigiert, aber ohne Lücke: daraus wird keine Karte."))
                            .font(.caption).foregroundStyle(.secondary)
                        if let by = line.checkedBy {
                            Text(L("geprüft von %@", by)).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
                .transition(.opacity)
                if row != nil {
                    Group {
                        if line.sent {
                            Label(L("Gesendet"), systemImage: "checkmark")
                                .font(.caption.weight(.semibold)).foregroundStyle(.green)
                        } else if sending {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(action: send) {
                                Label(L("Anki"), systemImage: "plus")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(color)
                            .controlSize(.small)
                            .disabled((row?.withoutGaps(line.off).cardCount ?? 0) == 0)
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
        .padding(line.collapsed ? 7 : 10)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct HistoryRow: View {
    let doc: WritingDoc
    let selected: Bool
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(doc.title).font(.callout.weight(selected ? .semibold : .regular)).lineLimit(1)
                Text(L("%d Zeilen · %d ✎", doc.writtenCount, doc.correctedCount) + " · "
                     + doc.created.formatted(.relative(presentation: .named)))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if selected {
                Button(action: delete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("Text löschen"))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? AnyShapeStyle(Color.purple.opacity(0.14)) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }
}

/// Three dots pulsing one after the other while the AI checks a line.
private struct CheckingDots: View {
    var label = L("wird geprüft …")

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3) { i in
                    Circle()
                        .fill(Color.purple.gradient)
                        .frame(width: 7, height: 7)
                        .opacity(0.3 + 0.7 * max(0, sin(t * 4 - Double(i) * 0.7)))
                }
                Text(label).font(.caption).foregroundStyle(.secondary).padding(.leading, 4)
            }
        }
    }
}

struct StatusDot: View {
    enum State { case ready, busy, down }
    let state: State

    var body: some View {
        TimelineView(.animation(paused: state != .busy)) { context in
            let pulse = state == .busy ? 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 5) : 1
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .opacity(0.4 + 0.6 * pulse)
                .shadow(color: color.opacity(0.6), radius: 3)
        }
    }

    private var color: Color {
        switch state {
        case .ready: return .green
        case .busy: return .purple
        case .down: return .red
        }
    }
}
