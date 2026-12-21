import ClipoutCore
import Foundation

/// Sends one line to the AI and returns its raw reply (JSON, see LiveCheck).
/// Claude Code runs as `claude -p` on your subscription: no API key. Ollama
/// is the fallback that runs on this Mac.
enum WritingAI {
    enum Failure: LocalizedError {
        case noClaude, claude(String), ollama(String), unreadable

        var errorDescription: String? {
            switch self {
            case .noClaude: return L("Claude Code nicht gefunden. Installiere es oder wähle Ollama.")
            case .claude(let text): return L("Claude Code: %@", text)
            case .ollama(let text): return L("Ollama: %@", text)
            case .unreadable: return L("Die Antwort der KI war unlesbar.")
            }
        }
    }

    /// The reply and who wrote it ("Claude (opus-5-5)", "Ollama (qwen3:14b)").
    /// `spoken`: the line comes from speech recognition (Speaking tab).
    static func check(line: String, before: [String], spoken: Bool = false) async throws -> (reply: String, by: String) {
        let system = LiveCheck.systemPrompt(learn: L10n.languageName(Prefs.sourceLang),
                                            mine: L10n.languageName(Prefs.targetLang),
                                            level: Prefs.writingLevel, strictness: Prefs.writingStrictness,
                                            gaps: Prefs.writingGaps, spoken: spoken)
        let user = LiveCheck.userPrompt(line: line, before: before)
        if Prefs.writingEngine == "ollama" {
            let model = Prefs.writingOllamaModel
            return (try await ollama(system: system, user: user, model: model, json: true), "Ollama (\(model))")
        }
        let answer = try await claude(system: system, user: user)
        return (answer.text, "Claude (\(answer.model))")
    }

    /// The AI's next turn in a conversation (plain text).
    static func converse(topic: String, role: String?, turns: [Conversation.Turn]) async throws -> String {
        let system = Conversation.systemPrompt(topic: topic, role: role, learn: L10n.languageName(Prefs.sourceLang),
                                               level: Prefs.talkLevel, address: Prefs.talkAddress)
        let user = Conversation.userPrompt(turns)
        let reply = Prefs.writingEngine == "ollama"
            ? try await ollama(system: system, user: user, model: Prefs.writingOllamaModel, json: false)
            : try await claude(system: system, user: user).text
        return Conversation.clean(reply)
    }

    /// A text to read and summarize (plain text).
    static func tell(_ kind: Summary.Kind, length: Summary.Length) async throws -> String {
        let system = Summary.systemPrompt(kind: kind, length: length, learn: L10n.languageName(Prefs.sourceLang),
                                          level: Prefs.summaryLevel)
        let reply = Prefs.writingEngine == "ollama"
            ? try await ollama(system: system, user: Summary.userPrompt, model: Prefs.writingOllamaModel, json: false)
            : try await claude(system: system, user: Summary.userPrompt).text
        return Conversation.clean(reply)
    }

    /// What a word means in its sentence, as one line ("sich mit etwas
    /// abfinden = to accept something you don't really like"); nil if unreadable.
    static func explain(word: String, in sentence: String) async throws -> String? {
        let system = WordInContext.systemPrompt(learn: L10n.languageName(Prefs.sourceLang),
                                                mine: L10n.languageName(Prefs.targetLang),
                                                simple: Prefs.explainInLearn)
        let user = WordInContext.userPrompt(word: word, sentence: sentence)
        let reply = Prefs.writingEngine == "ollama"
            ? try await ollama(system: system, user: user, model: Prefs.writingOllamaModel, json: false)
            : try await claude(system: system, user: user).text
        return WordInContext.parse(reply)
    }

    /// The card's sentence translated by Claude (not Ollama: the setting is
    /// "Claude, else Apple"). Throws when Claude can't be reached.
    static func translate(_ sentence: String) async throws -> String? {
        let system = SentenceTranslation.systemPrompt(from: L10n.languageName(Prefs.sourceLang),
                                                      to: L10n.languageName(Prefs.targetLang))
        return SentenceTranslation.parse(try await claude(system: system, user: sentence).text)
    }

    /// A speaking task and its time in seconds.
    /// `avoid`: the latest tasks, so the next one is about something else.
    static func speakingTask(area: String?, avoid: [String]) async throws -> (task: String, seconds: Int) {
        let fixed = Prefs.speakingSeconds > 0 ? Prefs.speakingSeconds : nil
        let system = Speaking.taskPrompt(learn: L10n.languageName(Prefs.sourceLang), level: Prefs.writingLevel, seconds: fixed)
        let user = Speaking.taskUser(area: area ?? Speaking.areas.randomElement() ?? "Alltag", avoid: avoid)
        let reply = try await ask(system: system, user: user)
        guard let task = Speaking.parseTask(reply, fallbackSeconds: fixed ?? 120) else {
            throw Failure.unreadable
        }
        return (task.task, fixed ?? task.seconds)
    }

    /// The person's next question, after your answers so far.
    static func followUp(task: String, rounds: [(asked: String, answered: String)]) async throws -> (task: String, seconds: Int) {
        let fixed = Prefs.speakingSeconds > 0 ? Prefs.speakingSeconds : nil
        let system = Speaking.followUpPrompt(learn: L10n.languageName(Prefs.sourceLang), level: Prefs.writingLevel, seconds: fixed)
        let reply = try await ask(system: system, user: Speaking.followUpUser(task: task, rounds: rounds))
        guard let next = Speaking.parseTask(reply, fallbackSeconds: fixed ?? 120) else { throw Failure.unreadable }
        return (next.task, fixed ?? next.seconds)
    }

    /// The level and score of a spoken answer.
    static func rate(task: String, transcript: String, situation: String? = nil) async throws -> (percent: Int, level: String) {
        let system = Speaking.ratingPrompt(learn: L10n.languageName(Prefs.sourceLang))
        let reply = try await ask(system: system, user: Speaking.ratingUser(task: task, transcript: transcript, situation: situation))
        guard let rating = Speaking.parseRating(reply) else { throw Failure.unreadable }
        return rating
    }

    /// A JSON answer from the chosen AI.
    private static func ask(system: String, user: String) async throws -> String {
        Prefs.writingEngine == "ollama"
            ? try await ollama(system: system, user: user, model: Prefs.writingOllamaModel, json: true)
            : try await claude(system: system, user: user).text
    }

    // MARK: - Claude Code

    /// A Mac app doesn't get the shell's PATH, so the usual install places are tried.
    static var claudePath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private struct ClaudeResult: Decodable {
        var result: String?
        var is_error: Bool?
    }

    /// The reply and the model that wrote it: the model chosen in the
    /// settings (Opus unless changed), whatever Claude Code is set to otherwise.
    private static func claude(system: String, user: String) async throws -> (text: String, model: String) {
        guard let path = claudePath else { throw Failure.noClaude }
        // No tools, no settings and no CLAUDE.md: only the instructions above.
        let arguments = ["-p", "--model", Prefs.writingClaudeModel, "--output-format", "json", "--system-prompt", system,
                         "--setting-sources", "", "--tools", "", "--", user]
        let output = try await run(path, arguments)
        guard let answer = try? JSONDecoder().decode(ClaudeResult.self, from: output) else {
            throw Failure.claude(String(decoding: output.prefix(200), as: UTF8.self))
        }
        if answer.is_error == true { throw Failure.claude(answer.result ?? L("unbekannter Fehler")) }
        // modelUsage lists every model used; small helpers (haiku) aside, the main one.
        let usage = (try? JSONSerialization.jsonObject(with: output) as? [String: Any])?["modelUsage"] as? [String: Any]
        let models = (usage?.keys.sorted() ?? []).map { $0.replacingOccurrences(of: "claude-", with: "") }
        let model = models.first { !$0.contains("haiku") } ?? models.first ?? "?"
        return (answer.result ?? "", model)
    }

    private static func run(_ path: String, _ arguments: [String]) async throws -> Data {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            // Away from any project folder, so no project settings are picked up.
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                throw Failure.claude(error.localizedDescription)
            }
            // Read until the end before waiting: a full pipe would block the process.
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errors = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus != 0 && data.isEmpty {
                throw Failure.claude(String(decoding: errors, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return data
        }.value
    }

    // MARK: - Ollama

    static let ollamaURL = URL(string: "http://127.0.0.1:11434")!

    /// Installed models, or nil when Ollama isn't running.
    static func ollamaModels() async -> [String]? {
        struct Tags: Decodable { struct Model: Decodable { var name: String }; var models: [Model] }
        var request = URLRequest(url: ollamaURL.appendingPathComponent("api/tags"))
        request.timeoutInterval = 3
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let tags = try? JSONDecoder().decode(Tags.self, from: data) else { return nil }
        return tags.models.map(\.name).sorted()
    }

    private static func ollama(system: String, user: String, model: String, json: Bool) async throws -> String {
        struct Reply: Decodable { struct Message: Decodable { var content: String }; var message: Message?; var error: String? }
        func ask(thinkOff: Bool) async throws -> Reply {
            var body: [String: Any] = [
                "model": model, "stream": false, "options": ["temperature": json ? 0.2 : 0.7],
                "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            ]
            if json { body["format"] = "json" }
            // Thinking models (qwen3) otherwise think for a minute first.
            if thinkOff { body["think"] = false }
            var request = URLRequest(url: ollamaURL.appendingPathComponent("api/chat"))
            request.httpMethod = "POST"
            request.timeoutInterval = 300
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let data: Data
            do {
                (data, _) = try await URLSession.shared.data(for: request)
            } catch {
                throw Failure.ollama(L("läuft nicht (ollama serve)"))
            }
            guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
                throw Failure.ollama(String(decoding: data.prefix(200), as: UTF8.self))
            }
            return reply
        }
        var reply = try await ask(thinkOff: true)
        // Models without thinking refuse the switch.
        if let error = reply.error, error.localizedCaseInsensitiveContains("think") {
            reply = try await ask(thinkOff: false)
        }
        if let error = reply.error { throw Failure.ollama(error) }
        return reply.message?.content ?? ""
    }
}
