import ClipoutCore
import CryptoKit
import Foundation
import Security

/// ~/Library/Application Support/Clipout
enum Paths {
    static let root = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Clipout", isDirectory: true)
    /// Images from the clipboard history.
    static let clips = root.appendingPathComponent("clips", isDirectory: true)
    /// Audio and images waiting to be uploaded to Anki.
    static let media = root.appendingPathComponent("media", isDirectory: true)
    /// Encrypted (see Vault). The .json names are 0.1.0's plain files, migrated once.
    static let history = root.appendingPathComponent("history.sealed")
    static let queue = root.appendingPathComponent("queue.sealed")
    static let legacyHistory = root.appendingPathComponent("history.json")
    static let legacyQueue = root.appendingPathComponent("queue.json")
    /// Texts from the writing editor (encrypted like the history).
    static let writing = root.appendingPathComponent("writing.sealed")
    /// Your practice days for the streak (encrypted); not tied to the texts,
    /// so deleting one keeps its days.
    static let practice = root.appendingPathComponent("practice.sealed")
    /// Recordings of your spoken answers.
    static let speaking = root.appendingPathComponent("speaking", isDirectory: true)

    /// Only the user can read the folder: the history holds everything copied.
    static func ensure() {
        let fm = FileManager.default
        for dir in [root, clips, media, speaking] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        let clipFiles = (try? fm.contentsOfDirectory(at: clips, includingPropertiesForKeys: nil)) ?? []
        for file in [history, queue, writing, practice] + clipFiles where fm.fileExists(atPath: file.path) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }
}

enum JSONFile {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        // atomic writes create a new file each time, so set the mode again
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Settings, shared by the views (@AppStorage with the same keys) and the services.
enum Prefs {
    static let deckKey = "deck"
    static let sourceLangKey = "sourceLang"
    static let targetLangKey = "targetLang"
    static let makeAudioKey = "makeAudio"
    static let showIconKey = "showIcon"
    static let copyFallbackKey = "copyFallback"
    static let historyLimitKey = "historyLimit"
    static let historyDaysKey = "historyDays"
    static let pauseClipboardKey = "pauseClipboard"
    static let ankiPortKey = "ankiPort"
    static let listeningKey = "listening"
    static let dictionaryKey = "dictionary"
    static let voiceKey = "voice"
    static let audioFormatKey = "audioFormat"
    static let correctionDeckKey = "correctionDeck"
    static let writingEngineKey = "writingEngine"
    static let translationEngineKey = "translationEngine"
    static let explainLanguageKey = "explainLanguage"
    static let writingOllamaModelKey = "writingOllamaModel"
    static let mainTabKey = "mainTab"
    static let writingStrictnessKey = "writingStrictness"
    static let writingPracticeStrictnessKey = "writingPracticeStrictness"
    static let writingLevelKey = "writingLevel"
    static let writingClaudeModelKey = "writingClaudeModel"
    static let writingCheckOnKey = "writingCheckOn"
    static let writingPracticeKey = "writingPractice"
    static let writingHintAfterKey = "writingHintAfter"
    static let writingHideKey = "writingHide"
    static let writingGapsKey = "writingGaps"
    static let talkLevelKey = "talkLevel"
    static let talkAddressKey = "talkAddress"
    static let writingReadAloudKey = "writingReadAloud"
    static let talkReadAloudKey = "talkReadAloud"
    static let summaryLevelKey = "summaryLevel"
    static let summaryReadAloudKey = "summaryReadAloud"
    static let speakingSecondsKey = "speakingSeconds"
    static let speakingAcceptAfterKey = "speakingAcceptAfter"
    static let speakingAutoContinueKey = "speakingAutoContinue"
    static let speakingRecognizerKey = "speakingRecognizer"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            deckKey: "Clipout",
            sourceLangKey: "de",
            targetLangKey: "en",
            makeAudioKey: true,
            showIconKey: true,
            copyFallbackKey: true,
            historyLimitKey: 200,
            historyDaysKey: 1,
            pauseClipboardKey: false,
            ankiPortKey: 8765,
            listeningKey: false,
            dictionaryKey: true,
            audioFormatKey: "mp3",
            writingEngineKey: "claude",
            translationEngineKey: "claude",
            explainLanguageKey: "learn",
            writingOllamaModelKey: "qwen3:14b",
            mainTabKey: "home",
            writingStrictnessKey: "relaxed",
            writingPracticeStrictnessKey: "relaxed",
            writingLevelKey: "B2",
            writingClaudeModelKey: "opus",
            writingCheckOnKey: "leave",
            writingPracticeKey: "required",
            writingHintAfterKey: 2,
            writingHideKey: true,
            writingGapsKey: 2,
            talkLevelKey: "B1",
            talkAddressKey: "scene",
            writingReadAloudKey: "corrections",
            talkReadAloudKey: true,
            summaryLevelKey: "B1",
            summaryReadAloudKey: true,
            speakingSecondsKey: 0,
            speakingAcceptAfterKey: 5,
            speakingAutoContinueKey: false,
            speakingRecognizerKey: "apple",
        ])
    }

    private static var d: UserDefaults { .standard }
    static var deck: String {
        let name = d.string(forKey: deckKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? "Clipout" : name
    }
    static var sourceLang: String { d.string(forKey: sourceLangKey) ?? "de" }
    static var targetLang: String { d.string(forKey: targetLangKey) ?? "en" }
    static var makeAudio: Bool { d.bool(forKey: makeAudioKey) }
    static var showIcon: Bool { d.bool(forKey: showIconKey) }
    static var copyFallback: Bool { d.bool(forKey: copyFallbackKey) }
    static var historyLimit: Int { max(10, d.integer(forKey: historyLimitKey)) }
    /// Entries older than this are deleted; 0 keeps them.
    static var historyDays: Int { d.integer(forKey: historyDaysKey) }
    static var pauseClipboard: Bool { d.bool(forKey: pauseClipboardKey) }
    static var ankiPort: Int { d.integer(forKey: ankiPortKey) }
    /// New cards are listening cards (audio in front) unless changed per card.
    static var listening: Bool { d.bool(forKey: listeningKey) }
    /// Look words up on en.wiktionary.org.
    static var dictionary: Bool { d.bool(forKey: dictionaryKey) }
    /// Identifier of the chosen system voice; empty picks the best one.
    static var voice: String { d.string(forKey: voiceKey) ?? "" }
    /// "mp3" plays everywhere, AnkiWeb included; "m4a" is Apple's AAC.
    static var audioExtension: String { d.string(forKey: audioFormatKey) == "m4a" ? "m4a" : "mp3" }
    /// Deck for writing corrections; empty means "German::Corrections" in the app language.
    static var correctionDeck: String {
        let name = d.string(forKey: correctionDeckKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? defaultCorrectionDeck : name
    }
    /// The writing editor's AI: "claude" (Claude Code, your subscription) or "ollama".
    /// Translation of the card's sentence: "claude" (Apple when Claude can't be reached) or "apple".
    /// The AI's word explanation: in simple words of the language you learn
    /// ("learn", the default) or in your own ("mine").
    static var explainInLearn: Bool { d.string(forKey: explainLanguageKey) != "mine" }
    static var translationEngine: String { d.string(forKey: translationEngineKey) == "apple" ? "apple" : "claude" }
    static var writingEngine: String { d.string(forKey: writingEngineKey) == "ollama" ? "ollama" : "claude" }
    static var writingOllamaModel: String { d.string(forKey: writingOllamaModelKey) ?? "qwen3:14b" }
    // The writing editor's settings (the gear in its toolbar).
    static var writingStrictness: Strictness { Strictness(rawValue: d.string(forKey: writingStrictnessKey) ?? "") ?? .relaxed }
    static var writingPracticeStrictness: Strictness {
        Strictness(rawValue: d.string(forKey: writingPracticeStrictnessKey) ?? "") ?? .relaxed
    }
    /// Level of the native-speaker version: B1, B2 or C1.
    static var writingLevel: String { d.string(forKey: writingLevelKey) ?? "B2" }
    /// opus, sonnet or haiku.
    static var writingClaudeModel: String { d.string(forKey: writingClaudeModelKey) ?? "opus" }
    /// "leave": a line is checked when you leave it; "key": only with ⌘↩.
    static var writingCheckOnLeave: Bool { d.string(forKey: writingCheckOnKey) != "key" }
    /// "required", "optional" (can be skipped) or "off".
    static var writingPractice: String { d.string(forKey: writingPracticeKey) ?? "required" }
    /// The practice hint shows from this wrong try on; 0: never.
    static var writingHintAfter: Int { d.integer(forKey: writingHintAfterKey) }
    static var writingHide: Bool { d.bool(forKey: writingHideKey) }
    static var writingGaps: Int { min(max(d.integer(forKey: writingGapsKey), 1), 3) }
    /// "off", "corrections" (the corrected sentence) or "all" (right lines too).
    static var writingReadAloud: String { d.string(forKey: writingReadAloudKey) ?? "corrections" }
    /// The AI's turns are read aloud (else they only appear word by word).
    static var talkReadAloud: Bool { d.bool(forKey: talkReadAloudKey) }
    static var talkLevel: String { d.string(forKey: talkLevelKey) ?? "B1" }
    /// The text to summarize: how hard, and whether it is read aloud.
    static var summaryLevel: String { d.string(forKey: summaryLevelKey) ?? "B1" }
    static var summaryReadAloud: Bool { d.bool(forKey: summaryReadAloudKey) }
    /// Time to speak; 0: the AI decides for each task.
    static var speakingSeconds: Int { d.integer(forKey: speakingSecondsKey) }
    /// From which attempt a spoken sentence can be accepted; 0: never.
    static var speakingAcceptAfter: Int { d.integer(forKey: speakingAcceptAfterKey) }
    /// The conversation goes on by itself once every correction is practised.
    static var speakingAutoContinue: Bool { d.bool(forKey: speakingAutoContinueKey) }
    /// Speech recognition of the Speaking tab: "apple" (built in), "cohere2" or "cohereNano".
    static var speakingRecognizer: String { d.string(forKey: speakingRecognizerKey) ?? "apple" }
    static var talkAddress: Conversation.Address { Conversation.Address(rawValue: d.string(forKey: talkAddressKey) ?? "") ?? .scene }
    static var defaultCorrectionDeck: String { "\(L10n.languageName(sourceLang))::\(L("Korrekturen"))" }

    static let languages: [(code: String, name: String)] = [
        ("de", "Deutsch"), ("en", "Englisch"), ("es", "Spanisch"), ("fr", "Französisch"),
        ("it", "Italienisch"), ("pt", "Portugiesisch"), ("nl", "Niederländisch"),
        ("pl", "Polnisch"), ("tr", "Türkisch"), ("ru", "Russisch"),
    ]
}

/// Encrypts what Clipout keeps on disk (history, clipboard images, queue)
/// with AES-256-GCM. The key lives in the login keychain, readable only by
/// this app on this Mac, so the files alone are useless to other programs
/// and in backups.
enum Vault {
    private static let service = "com.ihonomic.clipout"
    private static let account = "storage-key"

    /// nil if the keychain refused: then nothing is written to disk at all.
    static let key: SymmetricKey? = loadOrCreateKey()

    static func seal(_ data: Data) -> Data? {
        guard let key else { return nil }
        return try? AES.GCM.seal(data, using: key).combined
    }

    static func open(_ data: Data) -> Data? {
        guard let key, let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    private static func loadOrCreateKey() -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var found: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
           let data = found as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Clipout storage key",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: key.withUnsafeBytes { Data($0) },
        ]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? key : nil
    }
}

/// JSON files encrypted with the Vault.
enum SealedFile {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let sealed = try? Data(contentsOf: url), let data = Vault.open(sealed) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value), let sealed = Vault.seal(data) else { return }
        try? sealed.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Reads an unencrypted file from Clipout 0.1.0 once, then deletes it.
    static func migrate<T: Codable>(_ type: T.Type, from legacy: URL, to url: URL) -> T? {
        guard let old = JSONFile.load(type, from: legacy) else { return nil }
        save(old, to: url)
        try? FileManager.default.removeItem(at: legacy)
        return old
    }
}
