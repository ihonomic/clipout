import ClipoutCore
import Combine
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
        /// Where a summary starts: `text` holds what kind of text it is.
        case reading
        /// The text the AI wrote for you to summarize.
        case story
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
    /// The correction was taken over without writing it yourself (practice optional).
    var skipped = false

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
        skipped = try c.decodeIfPresent(Bool.self, forKey: .skipped) ?? false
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
    /// What you are summarizing; nil unless you are summarizing.
    var reading: Reading?

    struct Reading: Codable, Equatable {
        var kind: Summary.Kind
        var length: Summary.Length
    }

    /// A spoken answer (the Speaking tab); its sentences are the lines.
    var speaking: Spoken?

    /// The rounds of a spoken conversation: the task, then each question
    /// the person asks on, with your answer to it.
    struct Spoken: Codable, Equatable {
        var rounds = [Round()]
        var error: String?
        /// Where the task takes place, as you chose it; nil: picked by chance.
        var area: String?
        /// Speaking freely without a topic: no task from the AI, no follow-up.
        var free = false

        struct Round: Codable, Equatable {
            /// What the AI asks you; empty while it is made up.
            var prompt = ""
            var seconds = 0
            /// The recording's file name in Paths.speaking.
            var audio: String?
            var transcript: String?
            var percent: Int?
            var level: String?
        }

        var task: String { rounds.first?.prompt ?? "" }
        var last: Round { rounds.last ?? Round() }

        init() {}

        private enum CodingKeys: String, CodingKey {
            case rounds, error, area, free
            // Before there were rounds: the one round's fields.
            case task, seconds, audio, transcript, percent, level
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            error = try c.decodeIfPresent(String.self, forKey: .error)
            area = try c.decodeIfPresent(String.self, forKey: .area)
            free = try c.decodeIfPresent(Bool.self, forKey: .free) ?? false
            if let rounds = try c.decodeIfPresent([Round].self, forKey: .rounds), !rounds.isEmpty {
                self.rounds = rounds
            } else {
                var round = Round()
                round.prompt = try c.decodeIfPresent(String.self, forKey: .task) ?? ""
                round.seconds = try c.decodeIfPresent(Int.self, forKey: .seconds) ?? 0
                round.audio = try c.decodeIfPresent(String.self, forKey: .audio)
                round.transcript = try c.decodeIfPresent(String.self, forKey: .transcript)
                round.percent = try c.decodeIfPresent(Int.self, forKey: .percent)
                round.level = try c.decodeIfPresent(String.self, forKey: .level)
                rounds = [round]
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(rounds, forKey: .rounds)
            try c.encodeIfPresent(error, forKey: .error)
            try c.encodeIfPresent(area, forKey: .area)
            if free { try c.encode(free, forKey: .free) }
        }
    }

    private var written: [WritingLine] {
        lines.filter { $0.kind == .text && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    var title: String {
        if let speaking {
            return "🎤 " + (speaking.task.isEmpty ? L("Neue Aufgabe") : speaking.task)
        }
        return written.first?.text.trimmingCharacters(in: .whitespaces)
            ?? lines.first { $0.kind == .topic }.map { "💬 " + $0.text }
            ?? lines.first { $0.kind == .reading }.map { "📖 " + $0.text } ?? L("Neuer Text")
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
    /// The dialog for a new speaking task is open.
    @Published var choosingTask = false
    /// Speaking docs about to go on by themselves.
    private var autoContinuing: Set<UUID> = []
    /// The dialog for a text to summarize is open.
    @Published var choosingSummary = false
    /// AI turns being written right now.
    @Published private(set) var replying: Set<UUID> = []
    /// Installed Ollama models; nil while Ollama isn't running.
    @Published private(set) var ollamaModels: [String]?
    @Published private(set) var claudeFound = WritingAI.claudePath != nil
    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Reads corrections and the AI's turns aloud.
    let voice = WritingVoice()
    /// Records and plays your spoken answers.
    let recorder = SpeakingRecorder()
    private var recorderChanges: AnyCancellable?

    init() {
        // The editor shows what the recorder does (practice by speaking).
        recorderChanges = recorder.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    /// The Speaking tab is showing (its texts are the spoken answers).
    @Published private(set) var speakingTab = false
    /// What the AI is doing for a spoken answer, by text.
    @Published private(set) var speakingStep: [UUID: SpeakingStep] = [:]

    enum SpeakingStep { case task, transcribing, rating }
    /// Practice lines whose spoken try is being recognized.
    @Published private(set) var listening: Set<UUID> = []

    /// The texts of the tab that is showing.
    var shownDocs: [WritingDoc] { docs.filter { ($0.speaking != nil) == speakingTab } }

    var current: WritingDoc? { docs.first { $0.id == currentID } }

    func load() {
        docs = SealedFile.load([WritingDoc].self, from: Paths.writing) ?? []
        if let log = SealedFile.load(PracticeLog.self, from: Paths.practice) {
            practice = log
        } else {
            practice = PracticeLog(from: streakFromDocs)
        }
        // speaking time of the recordings that are still there, once
        if !practice.secondsCounted {
            for doc in docs {
                for round in doc.speaking?.rounds ?? [] where !(round.transcript ?? "").isEmpty {
                    guard let audio = round.audio else { continue }
                    practice.addSeconds(SpeakingRecorder.duration(of: Paths.speaking.appendingPathComponent(audio)),
                                        on: doc.created)
                }
            }
            practice.secondsCounted = true
            savePractice()
        }
        // A check cut off by quitting starts again when you leave the line.
        if !docs.contains(where: { $0.speaking == nil }) { docs.insert(WritingDoc(), at: 0) }
        // Lines practised before the right sentence replaced them get it now.
        for d in docs.indices {
            for l in docs[d].lines.indices {
                // Corrections of trifles only (first letter, full stop) count as right.
                for keyPath in [\WritingLine.check, \WritingLine.firstCheck] {
                    if case .corrected(let sentence, _)? = docs[d].lines[l][keyPath: keyPath],
                       LiveCheck.onlyTrifles(sentence, docs[d].lines[l].original ?? docs[d].lines[l].text,
                                             Prefs.writingStrictness) {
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
        currentID = docs.first { $0.speaking == nil }?.id
        ensureWritableLine()
    }

    private func save() {
        SealedFile.save(docs, to: Paths.writing)
        if let id = currentID { continueIfDone(id) }
    }

    /// Speaking: once every sentence of your answer is checked and practised,
    /// the conversation goes on by itself (if set), after a moment to look.
    private func continueIfDone(_ id: UUID) {
        // Speaking freely, the next recording starts only when you ask for it.
        guard Prefs.speakingAutoContinue, !autoContinuing.contains(id), roundDone(id),
              docs.first(where: { $0.id == id })?.speaking?.free == false else { return }
        autoContinuing.insert(id)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            autoContinuing.remove(id)
            if currentID == id, roundDone(id) { continueTalk(id) }
        }
    }

    /// The last answer is recognized and rated, and each of its sentences is
    /// checked and, if corrected, practised (or taken over).
    private func roundDone(_ id: UUID) -> Bool {
        guard let doc = docs.first(where: { $0.id == id }), let spoken = doc.speaking,
              spoken.last.transcript != nil, spoken.last.percent != nil,
              speakingStep[id] == nil, recorder.recording == nil else { return false }
        let start = (doc.lines.lastIndex(where: { $0.kind == .ai }) ?? -1) + 1
        let answer = doc.lines[start...].filter {
            $0.kind == .text && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let mustPractise = Prefs.writingPractice != "off"
        return !answer.isEmpty && answer.allSatisfy { line in
            switch line.check {
            case nil: return false
            case .correct?: return true
            case .corrected?: return line.practiced || !mustPractise
            }
        }
    }

    func refreshStatus() async {
        claudeFound = WritingAI.claudePath != nil
        ollamaModels = await WritingAI.ollamaModels()
    }

    // MARK: Texts

    /// Every text keeps a line you can write in.
    func ensureWritableLine() {
        guard let d = docs.firstIndex(where: { $0.id == currentID }), docs[d].speaking == nil,
              !docs[d].lines.contains(where: { $0.kind == .text }) else { return }
        docs[d].lines.append(WritingLine())
    }

    func newDoc() {
        if let empty = docs.first(where: { $0.isEmpty && $0.speaking == nil }) {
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
        for round in docs.first(where: { $0.id == id })?.speaking?.rounds ?? [] {
            guard let audio = round.audio else { continue }
            recorder.forget(audio)
            try? FileManager.default.removeItem(at: Paths.speaking.appendingPathComponent(audio))
        }
        docs.removeAll { $0.id == id }
        if !docs.contains(where: { $0.speaking == nil }) { docs.append(WritingDoc()) }
        if currentID == id { currentID = shownDocs.first?.id ?? docs.first { $0.speaking == nil }?.id }
        save()
    }

    // MARK: Speaking

    /// Switches between the Writing and the Speaking tab: each keeps its own texts.
    func show(speaking: Bool) {
        speakingTab = speaking
        if let current, (current.speaking != nil) == speaking { return }
        if let first = shownDocs.first {
            currentID = first.id
            ensureWritableLine()
        } else if speaking {
            choosingTask = true
        } else {
            newDoc()
        }
    }

    /// A new task from the AI. Tasks you never answered are dropped.
    /// `area`: a scene from the list or your own; nil: one by chance.
    /// `free`: no task at all, you speak about anything; recording starts at once.
    func newTask(area: String? = nil, free: Bool = false) {
        guard recorder.recording == nil else { return }
        voice.stop()
        docs.removeAll { $0.speaking != nil && $0.speaking?.rounds.first?.audio == nil && speakingStep[$0.id] == nil }
        var doc = WritingDoc()
        doc.lines = []
        doc.speaking = WritingDoc.Spoken()
        doc.speaking?.area = area
        if free {
            doc.speaking?.free = true
            doc.speaking?.rounds = [.init(prompt: L("Frei sprechen – ohne Thema"),
                                          seconds: Prefs.speakingSeconds > 0 ? Prefs.speakingSeconds : 300)]
        }
        docs.insert(doc, at: 0)
        currentID = doc.id
        if free { startRecording(doc.id) } else { prepareRound(doc.id) }
        save()
    }

    private func withSpoken(_ id: UUID, _ change: (inout WritingDoc.Spoken) -> Void) {
        guard let d = docs.firstIndex(where: { $0.id == id }), docs[d].speaking != nil else { return }
        change(&docs[d].speaking!)
    }

    private func withLastRound(_ id: UUID, _ change: (inout WritingDoc.Spoken.Round) -> Void) {
        withSpoken(id) { spoken in
            if spoken.rounds.isEmpty { spoken.rounds = [.init()] }
            change(&spoken.rounds[spoken.rounds.count - 1])
        }
    }

    /// The conversation goes on: the person reacts to your answer and asks on.
    /// Speaking freely: no one asks, the next recording starts at once.
    func continueTalk(_ id: UUID) {
        guard recorder.recording == nil, speakingStep[id] == nil,
              let d = docs.firstIndex(where: { $0.id == id }), let spoken = docs[d].speaking,
              spoken.last.transcript != nil else { return }
        if spoken.free {
            let prompt = L("Weiter sprechen")
            docs[d].speaking?.rounds.append(.init(prompt: prompt, seconds: spoken.rounds[0].seconds))
            docs[d].lines.append(WritingLine(kind: .ai, text: prompt))
            startRecording(id)
        } else {
            docs[d].speaking?.rounds.append(.init())
            docs[d].lines.append(WritingLine(kind: .ai))
            prepareRound(id)
        }
        save()
    }

    /// The voice for a round: the text for the task, the AI turn for a question.
    func voiceID(_ id: UUID, round: Int) -> UUID {
        guard round > 0, let doc = docs.first(where: { $0.id == id }) else { return id }
        let turns = doc.lines.filter { $0.kind == .ai }
        return turns.indices.contains(round - 1) ? turns[round - 1].id : id
    }

    /// Lets the AI make up the last round's question: the task, or what the person asks on.
    func prepareRound(_ id: UUID) {
        guard let doc = docs.first(where: { $0.id == id }), let spoken = doc.speaking else { return }
        let index = spoken.rounds.count - 1
        let task = spoken.task
        let before = spoken.rounds.dropLast().map { (asked: $0.prompt, answered: $0.transcript ?? "") }
        let area = spoken.area
        let recent = Array(docs.compactMap { $0.speaking?.free == false ? $0.speaking?.task : nil }
            .filter { !$0.isEmpty }.prefix(10))
        speakingStep[id] = .task
        withSpoken(id) { $0.error = nil }
        voice.warmUp()
        Task { [weak self] in
            do {
                let next = index == 0 ? try await WritingAI.speakingTask(area: area, avoid: recent)
                                      : try await WritingAI.followUp(task: task, rounds: before)
                guard let self else { return }
                withLastRound(id) {
                    $0.prompt = next.task
                    $0.seconds = next.seconds
                }
                let voice = voiceID(id, round: index)
                if voice != id { withLine(voice) { $0.text = next.task } }
                if currentID == id { self.voice.say(next.task, id: voice, now: true) }
            } catch {
                self?.withSpoken(id) { $0.error = error.localizedDescription }
            }
            self?.speakingStep[id] = nil
            self?.save()
        }
    }

    /// The recording of round `round`; the first keeps the name from before rounds.
    static func audioName(_ id: UUID, round: Int) -> String {
        round == 0 ? "\(id.uuidString).m4a" : "\(id.uuidString)-\(round).m4a"
    }

    /// Records your answer to the last round until the time is up or you stop.
    func startRecording(_ id: UUID) {
        guard let spoken = docs.first(where: { $0.id == id })?.speaking, spoken.last.seconds > 0 else { return }
        let name = Self.audioName(id, round: spoken.rounds.count - 1)
        voice.stop()
        withSpoken(id) { $0.error = nil }
        Task { [weak self] in
            guard await SpeakingRecorder.allowed() else {
                self?.withSpoken(id) {
                    $0.error = L("Clipout darf das Mikrofon nicht benutzen. Erlaube es unter Systemeinstellungen → Datenschutz & Sicherheit → Mikrofon.")
                }
                return
            }
            guard let self else { return }
            do {
                try recorder.record(to: Paths.speaking.appendingPathComponent(name), key: name,
                                    seconds: spoken.last.seconds) { [weak self] in
                    self?.recorded(id, name: name)
                }
            } catch {
                withSpoken(id) { $0.error = error.localizedDescription }
            }
        }
    }

    private func recorded(_ id: UUID, name: String) {
        withLastRound(id) { $0.audio = name }
        save()
        analyze(id)
    }

    /// Throws away the last round's recording (e.g. nothing was recognized in
    /// it) so you can answer again. Only before a transcript exists: after
    /// that its sentences are already lines in the text.
    func recordAgain(_ id: UUID) {
        guard recorder.recording == nil, speakingStep[id] == nil,
              let spoken = docs.first(where: { $0.id == id })?.speaking,
              spoken.last.transcript == nil, let audio = spoken.last.audio else { return }
        recorder.forget(audio)
        try? FileManager.default.removeItem(at: Paths.speaking.appendingPathComponent(audio))
        withLastRound(id) {
            $0.audio = nil
            $0.percent = nil
            $0.level = nil
        }
        withSpoken(id) { $0.error = nil }
        save()
    }

    /// Recognizes the last round's recording, checks each sentence as a line
    /// and rates the answer. Again after an error: only what is missing.
    func analyze(_ id: UUID) {
        guard let spoken = docs.first(where: { $0.id == id })?.speaking, let audio = spoken.last.audio else { return }
        let round = spoken.last
        let situation = spoken.rounds.count > 1 ? spoken.task : nil
        // The rating AI must know there was no task to stick to.
        let task = spoken.free ? Speaking.freeTask : round.prompt
        withSpoken(id) { $0.error = nil }
        Task { [weak self] in
            guard let self else { return }
            do {
                var transcript = round.transcript ?? ""
                if round.transcript == nil {
                    speakingStep[id] = .transcribing
                    transcript = try await SpeakingRecorder.transcribe(Paths.speaking.appendingPathComponent(audio),
                                                                       language: Prefs.sourceLang)
                    let sentences = Speaking.sentences(transcript)
                    guard !sentences.isEmpty else { throw SpeakingRecorder.Failure.nothingHeard }
                    withLastRound(id) { $0.transcript = transcript }
                    practice.addSpoken(seconds: SpeakingRecorder.duration(of: Paths.speaking.appendingPathComponent(audio)))
                    savePractice()
                    if let d = docs.firstIndex(where: { $0.id == id }) {
                        let lines = sentences.map { WritingLine(text: $0) }
                        docs[d].lines += lines
                        for line in lines { check(line.id) }
                    }
                    save()
                }
                if round.percent == nil {
                    speakingStep[id] = .rating
                    let rating = try await WritingAI.rate(task: task, transcript: transcript, situation: situation)
                    withLastRound(id) {
                        $0.percent = rating.percent
                        $0.level = rating.level
                    }
                }
            } catch {
                withSpoken(id) { $0.error = error.localizedDescription }
            }
            speakingStep[id] = nil
            save()
        }
    }

    /// Practice in the Speaking tab: say the corrected sentence; what is
    /// recognized counts as your try. Again while recording: stop.
    func repeatAloud(_ id: UUID) {
        let key = "practice-\(id.uuidString)"
        if recorder.recording == key { return recorder.stopRecording() }
        guard recorder.recording == nil else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clipout-\(key).m4a")
        voice.stop()
        Task { [weak self] in
            guard await SpeakingRecorder.allowed(), let self else { return }
            do {
                try recorder.record(to: url, key: key, seconds: 30) { [weak self] in
                    self?.heardRepeat(id, url: url)
                }
            } catch {
                withLine(id) { $0.error = error.localizedDescription }
            }
        }
    }

    private func heardRepeat(_ id: UUID, url: URL) {
        listening.insert(id)
        Task { [weak self] in
            let text = try? await SpeakingRecorder.transcribe(url, language: Prefs.sourceLang)
            try? FileManager.default.removeItem(at: url)
            guard let self else { return }
            listening.remove(id)
            guard let text, !text.isEmpty else {
                hints[id] = nil
                withLine(id) { $0.error = L("In der Aufnahme wurde nichts erkannt.") }
                return
            }
            withLine(id) { $0.error = nil }
            drafts[id] = text
            _ = practice(id, spoken: true)
        }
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
        } else if text != line.checkedText, Prefs.writingCheckOnLeave {
            check(id)
        }
        save()
    }

    func check(_ id: UUID) {
        guard let doc = docs.first(where: { $0.lines.contains { $0.id == id } }),
              let index = doc.lines.firstIndex(where: { $0.id == id }) else { return }
        let text = doc.lines[index].text.trimmingCharacters(in: .whitespaces)
        let before = doc.lines[..<index].map(\.text)
        // the sentences of a spoken answer count as speaking, not writing
        let spokenLine = doc.speaking != nil
        tasks[id]?.cancel()
        hints[id] = nil
        checking.insert(id)
        withLine(id) { $0.error = nil }
        tasks[id] = Task { [weak self] in
            var result: LineCheck?
            var failure: String?
            var by: String?
            do {
                let (reply, checker) = try await WritingAI.check(line: text, before: before, spoken: doc.speaking != nil)
                by = checker
                result = LiveCheck.parse(reply, original: text,
                                         date: Date().formatted(.iso8601.year().month().day()),
                                         strictness: Prefs.writingStrictness, maxGaps: Prefs.writingGaps)
                if result == nil { failure = L("Die Antwort der KI war nicht lesbar.") }
            } catch {
                failure = error.localizedDescription
            }
            guard let self, !Task.isCancelled else { return }
            var firstCheckNow = false
            withLine(id) { line in
                line.checkedText = failure == nil ? text : nil
                line.check = result ?? line.check
                line.error = failure
                line.off = []
                line.attempts = []
                line.practiced = false
                line.skipped = false
                line.collapsed = false
                line.original = nil
                if let by { line.checkedBy = by }
                if line.firstCheck == nil, let result {
                    line.firstCheck = result
                    line.checkedAt = Date()
                    firstCheckNow = true
                }
                line.sent = false
            }
            if firstCheckNow && !spokenLine {
                practice.addWritten()
                savePractice()
            }
            checking.remove(id)
            tasks[id] = nil
            save()
            switch (result, Prefs.writingReadAloud) {
            case (.corrected(let sentence, _)?, "corrections"), (.corrected(let sentence, _)?, "all"):
                voice.say(sentence, id: id)
            case (.correct?, "all"):
                voice.say(text, id: id)
            default:
                break
            }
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
        docs[d].reading = nil
        reply(opening.id)
        save()
        return answer.id
    }

    /// Back to plain writing: lines are still checked, the AI doesn't answer.
    func endConversation() {
        guard let d = docs.firstIndex(where: { $0.id == currentID }) else { return }
        docs[d].conversation = nil
        docs[d].role = nil
        docs[d].reading = nil
        save()
    }

    // MARK: Summary

    /// Starts a summary in the current text: a divider, the AI's text to
    /// read and an empty line for your summary (returned).
    func startSummary(kind: Summary.Kind, length: Summary.Length) -> UUID? {
        guard let d = docs.firstIndex(where: { $0.id == currentID }) else { return nil }
        while let last = docs[d].lines.last, last.kind == .text, last.text.isEmpty, last.check == nil {
            docs[d].lines.removeLast()
        }
        let story = WritingLine(kind: .story)
        let answer = WritingLine()
        let label = "\(Self.name(of: kind)) · \(Self.name(of: length))"
        docs[d].lines += [WritingLine(kind: .reading, text: label), story, answer]
        docs[d].conversation = nil
        docs[d].role = nil
        docs[d].reading = WritingDoc.Reading(kind: kind, length: length)
        tell(story.id)
        save()
        return answer.id
    }

    /// Your summary of the last text is checked and its corrections
    /// practised (when practice is on): time for the next text.
    func summaryDone(_ id: UUID) -> Bool {
        guard let doc = docs.first(where: { $0.id == id }), doc.reading != nil,
              let story = doc.lines.lastIndex(where: { $0.kind == .story }),
              !replying.contains(doc.lines[story].id), !doc.lines[story].text.isEmpty else { return false }
        let answer = doc.lines[(story + 1)...].filter {
            $0.kind == .text && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let mustPractise = Prefs.writingPractice != "off"
        return !answer.isEmpty && answer.allSatisfy { line in
            guard !checking.contains(line.id) else { return false }
            switch line.check {
            case nil: return false
            case .correct?: return true
            case .corrected?: return line.practiced || !mustPractise
            }
        }
    }

    /// The next text to summarize, of the same kind and length; returns the
    /// empty line for your summary.
    func nextStory(_ id: UUID) -> UUID? {
        guard let reading = docs.first(where: { $0.id == id })?.reading else { return nil }
        return startSummary(kind: reading.kind, length: reading.length)
    }

    static func name(of kind: Summary.Kind) -> String {
        switch kind {
        case .story: L("Geschichte")
        case .scene: L("Alltagsszene")
        case .news: L("Nachricht")
        }
    }

    static func name(of length: Summary.Length) -> String {
        switch length {
        case .short: L("kurz")
        case .medium: L("mittel")
        case .long: L("lang")
        }
    }

    /// Lets the AI write the text `id` to summarize.
    func tell(_ id: UUID) {
        guard let doc = docs.first(where: { $0.lines.contains { $0.id == id } }) else { return }
        // Back in plain writing, a failed text is tried again as a story.
        let reading = doc.reading ?? WritingDoc.Reading(kind: .story, length: .medium)
        replying.insert(id)
        withLine(id) { $0.error = nil }
        voice.warmUp()
        Task { [weak self] in
            var text: String?
            var failure: String?
            do {
                text = try await WritingAI.tell(reading.kind, length: reading.length)
                if text?.isEmpty ?? true { failure = L("Die Antwort der KI war leer.") }
            } catch {
                failure = error.localizedDescription
            }
            guard let self else { return }
            withLine(id) { line in
                if let text, failure == nil { line.text = text }
                line.error = failure
            }
            if let text, failure == nil {
                if Prefs.summaryReadAloud { voice.say(text, id: id, reveal: true) } else { voice.appear(text, id: id) }
            }
            replying.remove(id)
            save()
        }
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
            case .topic, .reading, .story: return nil
            }
        }
        let role = doc.role
        replying.insert(id)
        withLine(id) { $0.error = nil }
        voice.warmUp()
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
            // Word by word: read aloud, or only appearing.
            if let text, failure == nil {
                if Prefs.talkReadAloud { voice.say(text, id: id, reveal: true) } else { voice.appear(text, id: id) }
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
    /// `spoken`: the try is what speech recognition heard. Its punctuation
    /// and capitals are the recognition's, so only the words count.
    func practice(_ id: UUID, spoken: Bool = false) -> Bool {
        let attempt = (drafts[id] ?? "").trimmingCharacters(in: .whitespaces)
        guard !attempt.isEmpty, let line = line(id), case .corrected(let sentence, _)? = line.check else { return false }
        let strictness = spoken ? .relaxed : Prefs.writingPracticeStrictness
        let right = LiveCheck.matches(attempt, sentence, strictness, spoken: spoken)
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
                hints[id] = LiveCheck.difference(attempt, sentence, strictness, spoken: spoken)
                line.attempts.append(attempt)
            }
        }
        drafts[id] = nil
        save()
        return right
    }

    /// Practice optional: takes the corrected sentence over without writing it.
    func skip(_ id: UUID) {
        guard let line = line(id), case .corrected(let sentence, _)? = line.check else { return }
        withLine(id) { line in
            line.practiced = true
            line.skipped = true
            line.original = line.text
            line.text = sentence
            line.checkedText = sentence
        }
        hints[id] = nil
        drafts[id] = nil
        save()
    }

    func toggleCollapsed(_ id: UUID) {
        withLine(id) { $0.collapsed.toggle() }
        save()
    }

    /// Your practice days for the start page, from the practice log: deleting
    /// a text or a conversation does not take its days away.
    var streak: Streak { practice.streak() }

    /// Written the moment you practise (see addSpoken / addWritten).
    @Published private(set) var practice = PracticeLog()

    private func savePractice() { SealedFile.save(practice, to: Paths.practice) }

    /// The days already in your texts, for the first start with the log:
    /// every spoken answer (a round with a transcript, dated by its text:
    /// rounds keep no date) and every checked line you wrote.
    private var streakFromDocs: Streak {
        let spoken = docs.compactMap { doc in doc.speaking.map { (doc.created, $0) } }
            .flatMap { created, talk in talk.rounds.filter { !($0.transcript ?? "").isEmpty }.map { _ in created } }
        let written = docs.filter { $0.speaking == nil }.flatMap { doc in
            doc.lines.filter { $0.firstCheck != nil }.map { $0.checkedAt ?? doc.created }
        }
        return Streak(spoken: spoken, written: written)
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
                                     tries: line.practiced && !line.skipped ? line.attempts.count + 1 : nil)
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
    /// The Speaking tab: its own texts, each one a task you answer aloud.
    var speaking = false
    @AppStorage(Prefs.writingEngineKey) private var engine = "claude"
    @AppStorage(Prefs.writingOllamaModelKey) private var ollamaModel = "qwen3:14b"
    @AppStorage(Prefs.writingPracticeKey) private var practiceMode = "required"
    @AppStorage(Prefs.writingHintAfterKey) private var hintAfter = 2
    @AppStorage(Prefs.writingHideKey) private var hideWhileTyping = true
    @AppStorage(Prefs.writingCheckOnKey) private var checkOn = "leave"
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
        .onAppear { model.show(speaking: speaking) }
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
        .sheet(isPresented: $model.choosingTask) {
            TaskDialog { area, free in
                model.choosingTask = false
                withAnimation(.snappy) { model.newTask(area: area, free: free) }
            } cancel: {
                model.choosingTask = false
            }
        }
        .sheet(isPresented: $model.choosingSummary) {
            SummaryDialog { kind, length in
                model.choosingSummary = false
                if let next = model.startSummary(kind: kind, length: length) {
                    withAnimation(.spring(duration: 0.4)) { focus = next }
                }
            } cancel: {
                model.choosingSummary = false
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
                    ForEach(model.shownDocs) { doc in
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
                if speaking {
                    model.choosingTask = true
                } else {
                    withAnimation(.snappy) { model.newDoc() }
                    focus = model.current?.lines.first?.id
                }
            } label: {
                Label(speaking ? L("Neue Aufgabe") : L("Neuer Text"),
                      systemImage: speaking ? "mic.badge.plus" : "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(speaking ? .teal : .purple)
            .disabled(speaking && model.recorder.recording != nil)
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
            if !speaking { modePicker }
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

    private var modePicker: some View {
            Picker("", selection: Binding(
                get: {
                    if model.current?.conversation != nil { return "talk" }
                    return model.current?.reading == nil ? "write" : "summary"
                },
                set: { mode in
                    switch mode {
                    case "talk": model.choosingTopic = true
                    case "summary": model.choosingSummary = true
                    default: model.endConversation()
                    }
                })) {
                Label(L("Schreiben"), systemImage: "square.and.pencil").tag("write")
                Label(L("Gespräch"), systemImage: "bubble.left.and.bubble.right").tag("talk")
                Label(L("Zusammenfassen"), systemImage: "book").tag("summary")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 360)
            .padding(.leading, 6)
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
                    if doc.speaking != nil {
                        roundPanel(doc, round: 0)
                            .padding(.horizontal, 40).padding(.top, 20)
                    }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let numbers = lineNumbers(doc)
                        ForEach(doc.lines) { line in
                            Group {
                                switch line.kind {
                                case .text: lineView(line, number: numbers[line.id] ?? 0)
                                case .ai:
                                    if doc.speaking != nil {
                                        // In the Speaking tab an AI turn is a round of its own.
                                        roundPanel(doc, round: (doc.lines.filter { $0.kind == .ai }
                                            .firstIndex { $0.id == line.id } ?? 0) + 1)
                                    } else {
                                        AITurn(line: line, writing: model.replying.contains(line.id), voice: model.voice) {
                                            model.reply(line.id)
                                        }
                                    }
                                case .topic: TopicDivider(label: L("Gespräch: %@", line.text),
                                                          icon: "bubble.left.and.bubble.right.fill")
                                case .reading: TopicDivider(label: L("Zusammenfassen: %@", line.text), icon: "book.fill")
                                case .story: StoryBlock(line: line, writing: model.replying.contains(line.id),
                                                        voice: model.voice) {
                                    model.tell(line.id)
                                }
                                }
                            }
                            .id(line.id)
                            .contextMenu {
                                if line.kind != .text, doc.speaking == nil {
                                    Button(L("Löschen"), role: .destructive) { delete(line.id) }
                                }
                            }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    // The whole width beside the history, with a margin.
                    .padding(.horizontal, 40).padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let spoken = doc.speaking, spoken.last.transcript != nil {
                        Button {
                            model.continueTalk(doc.id)
                        } label: {
                            Label(spoken.free ? L("Weiter sprechen") : L("Gespräch geht weiter"),
                                  systemImage: spoken.free ? "mic.fill" : "arrow.turn.down.right")
                                .padding(.horizontal, 10).padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .controlSize(.large)
                        .disabled(model.speakingStep[doc.id] != nil || model.recorder.recording != nil)
                        .help(spoken.free ? L("Eine neue Aufnahme startet sofort, im selben Text.")
                                          : L("Die Person reagiert auf deine Antwort und fragt nach."))
                    }
                    if doc.speaking == nil, doc.reading != nil, model.summaryDone(doc.id) {
                        Button {
                            if let next = model.nextStory(doc.id) {
                                withAnimation(.spring(duration: 0.4)) { focus = next }
                            }
                        } label: {
                            Label(L("Nächste Geschichte"), systemImage: "book")
                                .padding(.horizontal, 10).padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .controlSize(.large)
                        .padding(.horizontal, 40)
                        .help(L("Die KI schreibt einen neuen Text zum Zusammenfassen, gleiche Art und Länge."))
                        .transition(.opacity)
                    }
                    // Room below the last line: what you write stays in the
                    // middle of the window, not at its bottom edge.
                    Color.clear.frame(height: 240)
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
                TextField(number == 1 ? (checkOn == "key" ? L("Schreib hier … ⌘↩ prüft die Zeile.")
                                                          : L("Schreib hier … Enter prüft die Zeile.")) : "",
                          text: model.text(of: line.id), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17, design: .serif))
                    .lineLimit(1...8)
                    .focused($focus, equals: line.id)
                    .onKeyPress(keys: [.return]) { press in
                        // ⌘↩ checks the line now and stays in it.
                        if press.modifiers.contains(.command) {
                            if !line.text.trimmingCharacters(in: .whitespaces).isEmpty { model.check(line.id) }
                            return .handled
                        }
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
                    SpeakButton(voice: model.voice, id: line.id, text: line.text)
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .transition(.scale.combined(with: .opacity))
                }
                if done {
                    SpeakButton(voice: model.voice, id: line.id, text: line.text)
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
                            TriesBadge(tries: line.attempts.count + 1, skipped: line.skipped)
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
                        let hidden = hideWhileTyping && practiceMode != "off" && !line.practiced
                            && !(model.drafts[line.id] ?? "").isEmpty
                        CorrectionCard(line: line, sentence: sentence, row: row, voice: model.voice,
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
                        if practiceMode != "off" {
                        PracticeView(line: line, sentence: sentence, draft: model.draft(of: line.id),
                                     hint: model.hints[line.id], hintAfter: hintAfter, focus: $practiceFocus,
                                     speak: speaking ? { model.repeatAloud(line.id) } : nil,
                                     recordingNow: model.recorder.recording == "practice-\(line.id.uuidString)",
                                     recognizing: model.listening.contains(line.id),
                                     // Speaking: after 5 wrong tries you may take it over anyway.
                                     skip: practiceMode == "optional" || (speaking && Prefs.speakingAcceptAfter > 0 && line.attempts.count >= Prefs.speakingAcceptAfter) ? {
                                         withAnimation(.spring(duration: 0.35)) {
                                             model.skip(line.id)
                                             if let next = model.neighbour(of: line.id, by: 1) { focus = next }
                                         }
                                     } : nil) {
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

    @ViewBuilder
    private func roundPanel(_ doc: WritingDoc, round index: Int) -> some View {
        if let spoken = doc.speaking, spoken.rounds.indices.contains(index) {
            let isLast = index == spoken.rounds.count - 1
            SpeakingPanel(id: doc.id, round: spoken.rounds[index], index: index, isLast: isLast,
                          step: isLast ? model.speakingStep[doc.id] : nil, error: isLast ? spoken.error : nil,
                          model: model, recorder: model.recorder)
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
    @ObservedObject var voice: WritingVoice
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.purple.gradient))
            Group {
                // Dots until the first word is spoken.
                if writing || voice.shown[line.id] == 0 {
                    CheckingDots(label: L("schreibt …"))
                } else if let error = line.error {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button(action: retry) {
                            Label(L("Erneut versuchen"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(SoftButtonStyle(tint: .accentColor))
                        .controlSize(.small)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        RevealedText(text: line.text, shown: voice.shown[line.id])
                            .font(.system(size: 16, design: .serif))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        SpeakButton(voice: voice, id: line.id, text: line.text)
                    }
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

/// Where a conversation or a summary starts.
private struct TopicDivider: View {
    let label: String
    let icon: String

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Color.purple.opacity(0.3)).frame(height: 1)
            Label(label, systemImage: icon)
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

/// The text to summarize: a card across the whole width, appearing word by
/// word as it is read aloud.
private struct StoryBlock: View {
    let line: WritingLine
    let writing: Bool
    @ObservedObject var voice: WritingVoice
    let retry: () -> Void

    var body: some View {
        Group {
            if writing || voice.shown[line.id] == 0 {
                CheckingDots(label: L("schreibt …"))
            } else if let error = line.error {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(error).font(.caption).foregroundStyle(.secondary)
                    Button(action: retry) {
                            Label(L("Erneut versuchen"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(SoftButtonStyle(tint: .accentColor))
                        .controlSize(.small)
                }
            } else {
                VStack(alignment: .trailing, spacing: 6) {
                    RevealedText(text: line.text, shown: voice.shown[line.id])
                        .font(.system(size: 16, design: .serif))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SpeakButton(voice: voice, id: line.id, text: line.text)
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.purple.opacity(0.2)))
        .padding(.leading, 34)
        .padding(.vertical, 8)
    }
}

/// Where a new speaking task takes place: by chance, a scene from the
/// list, or one of your own.
private struct TaskDialog: View {
    /// The scene (nil: by chance), and whether to speak freely without a task.
    let start: (String?, Bool) -> Void
    let cancel: () -> Void
    /// nil: by chance.
    @State private var chosen: String?
    @State private var own = ""
    @State private var free = false

    private var ownScene: String { own.trimmingCharacters(in: .whitespaces) }
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Neue Aufgabe")).font(.title3.weight(.semibold))
            Text(L("Wo soll die Situation spielen? Die KI erfindet dazu eine Aufgabe."))
                .font(.callout).foregroundStyle(.secondary)
            option(L("Frei sprechen – ohne Thema"), icon: "waveform", selected: free) {
                free = true
                chosen = nil
                own = ""
            }
            option(L("Zufällig – die KI wählt"), icon: "dice.fill", selected: !free && chosen == nil && ownScene.isEmpty) {
                free = false
                chosen = nil
                own = ""
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Speaking.areas, id: \.self) { area in
                        option(area, icon: nil, selected: !free && chosen == area && ownScene.isEmpty) {
                            free = false
                            chosen = area
                            own = ""
                        }
                    }
                }
            }
            .frame(height: 250)
            HStack(spacing: 8) {
                Text(L("Eigene Szene:")).foregroundStyle(.secondary)
                TextField(L("z. B. Im Supermarkt an der Kasse"), text: $own)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: own) { if !ownScene.isEmpty { free = false } }
                    .onSubmit(startChosen)
            }
            HStack {
                Spacer()
                Button(L("Abbrechen"), role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(L("Starten"), action: startChosen)
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private func option(_ title: String, icon: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).foregroundStyle(.teal) }
                Text(title).font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal) }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.teal.opacity(0.16) : Color.secondary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func startChosen() {
        start(free ? nil : (ownScene.isEmpty ? chosen : ownScene), free)
    }
}

/// Choosing a text to summarize: what kind and how long.
private struct SummaryDialog: View {
    let start: (Summary.Kind, Summary.Length) -> Void
    let cancel: () -> Void
    @State private var kind = Summary.Kind.story
    @State private var length = Summary.Length.medium

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Was möchtest du zusammenfassen?")).font(.title3.weight(.semibold))
            Text(L("Die KI schreibt einen Text. Lies ihn und fass ihn darunter Zeile für Zeile zusammen. Geprüft wird nur die Grammatik."))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                Picker(L("Textart"), selection: $kind) {
                    ForEach(Summary.Kind.allCases, id: \.self) { Text(WritingModel.name(of: $0)).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Picker(L("Länge"), selection: $length) {
                    ForEach(Summary.Length.allCases, id: \.self) {
                        Text(L("%@ (~%d Wörter)", WritingModel.name(of: $0), $0.words)).tag($0)
                    }
                }
                .pickerStyle(.radioGroup)
            }
            HStack {
                Spacer()
                Button(L("Abbrechen"), role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(L("Starten")) { start(kind, length) }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 420)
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
    /// Taken over without practice: an arrow instead of a number.
    var skipped = false

    var body: some View {
        if skipped {
            Image(systemName: "arrow.uturn.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.gray.gradient))
                .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                .help(L("Übernommen, ohne zu üben"))
        } else {
            number
        }
    }

    private var number: some View {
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
    /// The hint shows from this wrong try on; 0: never.
    let hintAfter: Int
    var focus: FocusState<UUID?>.Binding
    /// Speaking tab: you say the sentence instead of writing it.
    let speak: (() -> Void)?
    let recordingNow: Bool
    let recognizing: Bool
    /// Practice optional: take the sentence over without writing it.
    let skip: (() -> Void)?
    let submit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            practice
            // From the chosen wrong try on: the ones before you work out alone.
            if !line.practiced, hintAfter > 0, line.attempts.count >= hintAfter, let hint, !hintText(hint).isEmpty {
                Label(hintText(hint), systemImage: "lightbulb.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.leading, 24)
                    .transition(.opacity)
            }
        }
    }

    /// Say the sentence: what is recognized is the try.
    private func spokenPractice(_ speak: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.turn.down.right")
                    .foregroundStyle(.purple)
                Button(action: speak) {
                    Label(recordingNow ? L("Fertig") : (line.attempts.isEmpty ? L("Satz nachsprechen")
                                                                               : L("Noch einmal (Versuch %d)", line.attempts.count + 1)),
                          systemImage: recordingNow ? "stop.fill" : "mic.fill")
                }
                .buttonStyle(.bordered)
                .tint(recordingNow ? .red : .purple)
                .disabled(recognizing)
                if recordingNow {
                    RecordingSign()
                } else if recognizing {
                    CheckingDots(label: L("erkennt …"))
                }
                if let skip {
                    Button(L("Übernehmen"), action: skip)
                        .controlSize(.small)
                        .help(L("Den richtigen Satz übernehmen, ohne ihn zu sprechen"))
                }
            }
            if let heard = line.attempts.last, !recordingNow, !recognizing {
                Text(L("Gehört: „%@“", heard))
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.leading, 24)
            }
        }
        .padding(.vertical, 5)
        .modifier(Shake(times: CGFloat(line.attempts.count)))
        .animation(.linear(duration: 0.4), value: line.attempts.count)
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
            } else if let speak {
                spokenPractice(speak)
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
                    if let skip {
                        Button(L("Übernehmen"), action: skip)
                            .controlSize(.small)
                            .help(L("Den richtigen Satz übernehmen, ohne ihn zu schreiben"))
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

/// While you say a practice sentence: a pulsing red dot, the seconds so far
/// and what to do.
private struct RecordingSign: View {
    @State private var start = Date()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let elapsed = context.date.timeIntervalSince(start)
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 10, height: 10)
                    .opacity(Int(elapsed * 2) % 2 == 0 ? 1 : 0.25)
                Text(String(format: "0:%02d", min(Int(elapsed), 30)))
                    .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(.red)
                Text(L("Aufnahme läuft – sprich jetzt. Danach auf „Fertig“."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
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
    let voice: WritingVoice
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
                SpeakButton(voice: voice, id: line.id, text: sentence)
                    .padding(.top, 2)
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
struct CheckingDots: View {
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
