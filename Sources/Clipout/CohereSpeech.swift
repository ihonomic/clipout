import FluidAudio
import Foundation

/// Cohere Transcribe 2 for the Speaking tab: an alternative to Apple's speech
/// recognition, chosen in the settings (Sprechen → Spracherkennung). In a test
/// with a learner reading 131 words, Cohere 2 got 94.7 % right, Nano 86.3 %
/// and Apple 83.2 %. The model is downloaded once from Hugging Face, on
/// request, and then runs offline on this Mac (Core ML).
@MainActor
final class CohereSpeech: ObservableObject {
    /// Cohere Transcribe 2: the accurate one, about 4 GB.
    static let full = CohereSpeech(repo: .cohereTranscribe2Coreml, model: .transcribe2,
                                   name: "Cohere 2", size: L("ca. 4 GB"))
    /// Cohere Transcribe 2 Nano: less accurate, about 0.5 GB.
    static let nano = CohereSpeech(repo: .cohereTranscribe2NanoCoreml, model: .transcribe2Nano,
                                   name: "Cohere Nano", size: L("ca. 0,5 GB"))

    /// The model for a value of Prefs.speakingRecognizer; nil for Apple's.
    static func chosen(_ pref: String) -> CohereSpeech? {
        switch pref {
        case "cohere2": return full
        case "cohereNano": return nano
        default: return nil
        }
    }

    enum State: Equatable {
        case missing
        case downloading(Double)
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .missing

    let name: String
    /// Download size, for the settings.
    let size: String

    /// "de", "de-DE" or "de_CH" → Cohere's language, nil if it has none.
    static func language(_ code: String) -> CohereAsrConfig.Language? {
        let base = String(code.lowercased().prefix { $0 != "-" && $0 != "_" })
        return CohereAsrConfig.Language(rawValue: base)
    }

    private let repo: Repo
    private let model: CohereAsrConfig.Model
    private static let parent = Paths.root.appendingPathComponent("models", isDirectory: true)
    /// Where ModelHub puts the files: models/<repo folder>.
    private var folder: URL { Self.parent.appendingPathComponent(repo.folderName, isDirectory: true) }

    private var models: CoherePipeline.LoadedModels?
    private var download: Task<Void, Never>?

    private init(repo: Repo, model: CohereAsrConfig.Model, name: String, size: String) {
        self.repo = repo
        self.model = model
        self.name = name
        self.size = size
        state = isDownloaded ? .ready : .missing
    }

    /// All files the default 2.0 setup needs (the fixed v3 encoder, #1242 in FluidAudio).
    private var isDownloaded: Bool {
        ModelNames.CohereTranscribe.requiredModelsWithWordTimestamps.allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    func startDownload() {
        guard download == nil, state != .ready else { return }
        state = .downloading(0)
        download = Task {
            do {
                try FileManager.default.createDirectory(at: Self.parent, withIntermediateDirectories: true)
                try await ModelHub.download(repo, to: Self.parent) { [weak self] progress in
                    Task { @MainActor in
                        if case .downloading = self?.state {
                            self?.state = .downloading(progress.fractionCompleted)
                        }
                    }
                }
                state = isDownloaded ? .ready : .failed(L("Download unvollständig."))
            } catch {
                state = .failed(error.localizedDescription)
            }
            download = nil
        }
    }

    /// Deletes the model files.
    func remove() {
        download?.cancel()
        download = nil
        models = nil
        try? FileManager.default.removeItem(at: folder)
        state = .missing
    }

    /// The recording as text. The models load on first use (a few seconds;
    /// Core ML compiles them once for this Mac, which takes longer).
    func transcribe(_ url: URL, language: CohereAsrConfig.Language) async throws -> String {
        guard state == .ready else { throw Failure.notDownloaded(name) }
        if models == nil {
            models = try await CoherePipeline.loadModels(
                encoderDir: folder, decoderDir: folder, vocabDir: folder,
                model: model, wordTimestamps: false)
        }
        guard let models else { throw Failure.notDownloaded(name) }
        let samples = try await Task.detached { try AudioConverter().resampleAudioFile(url) }.value
        let result = try await CoherePipeline().transcribeLong(
            audio: samples, models: models, language: language, transcriptMode: .verbatim)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum Failure: LocalizedError {
        case notDownloaded(String)
        var errorDescription: String? {
            switch self {
            case .notDownloaded(let name):
                return L("%@ ist noch nicht geladen: Einstellungen → Sprechen → Spracherkennung.", name)
            }
        }
    }
}
