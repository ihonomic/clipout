import AVFoundation
import ClipoutCore
import Speech
import SwiftUI

/// Records a spoken answer, plays it back and turns it into text with
/// Apple's speech recognition on this Mac (SpeechTranscriber, offline).
@MainActor
final class SpeakingRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    /// How long a recording is, in seconds (0 if it can't be read).
    nonisolated static func duration(of url: URL) -> Double {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    /// What is being recorded: a round's file name, or a practice key.
    @Published private(set) var recording: String?
    @Published private(set) var started: Date?
    /// The recording that is playing (its file name).
    @Published private(set) var playing: String?

    private var recorder: AVAudioRecorder?
    private var finished: (() -> Void)?
    private var player: AVAudioPlayer?
    private var playerID: String?

    enum Failure: LocalizedError {
        case noStart, language, nothingHeard

        var errorDescription: String? {
            switch self {
            case .noStart: return L("Die Aufnahme ließ sich nicht starten.")
            case .language: return L("Die Spracherkennung kennt diese Sprache nicht.")
            case .nothingHeard: return L("In der Aufnahme wurde nichts erkannt.")
            }
        }
    }

    static func allowed() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: Recording

    /// Records to `url`; stops by itself after `seconds`. `finished` runs once
    /// the file is complete, also when you stop early.
    func record(to url: URL, key: String, seconds: Int, finished: @escaping () -> Void) throws {
        stopPlaying()
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = self
        guard recorder.record(forDuration: TimeInterval(seconds)) else { throw Failure.noStart }
        self.recorder = recorder
        self.finished = finished
        recording = key
        started = Date()
    }

    func stopRecording() {
        recorder?.stop()
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let done = self.finished
                self.finished = nil
                self.recorder = nil
                self.recording = nil
                self.started = nil
                done?()
            }
        }
    }

    // MARK: Playing

    func togglePlay(_ url: URL, id: String) {
        if playing == id {
            player?.pause()
            playing = nil
            return
        }
        if playerID != id {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.delegate = self
            playerID = id
        }
        guard let player, player.play() else { return }
        playing = id
    }

    func stopPlaying() {
        player?.pause()
        playing = nil
    }

    /// Where the recording of `id` is and how long it is, in seconds.
    func position(_ id: String) -> (time: TimeInterval, duration: TimeInterval)? {
        guard playerID == id, let player else { return nil }
        return (player.currentTime, player.duration)
    }

    func seek(_ id: String, to time: TimeInterval) {
        guard playerID == id else { return }
        player?.currentTime = time
    }

    /// The text is deleted: let go of its recording.
    func forget(_ id: String) {
        guard playerID == id else { return }
        player?.stop()
        player = nil
        playerID = nil
        playing = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.playing = nil
                self.player?.currentTime = 0
            }
        }
    }

    // MARK: Recognizing

    /// The recording as text. The language model is downloaded the first time.
    static func transcribe(_ url: URL, language: String) async throws -> String {
        // Cohere (2 or Nano) when chosen in the settings; for a language it lacks, Apple's.
        if let cohere = await CohereSpeech.chosen(Prefs.speakingRecognizer),
           let cohereLanguage = CohereSpeech.language(language) {
            return try await cohere.transcribe(url, language: cohereLanguage)
        }
        // "de" alone gets Swiss German (ss for ß): the language's main region first.
        let main = Locale(identifier: Locale(identifier: language).language.maximalIdentifier)
        var found = await SpeechTranscriber.supportedLocale(equivalentTo: main)
        if found == nil { found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) }
        guard let locale = found else {
            throw Failure.language
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collect = Task {
            var parts: [String] = []
            for try await result in transcriber.results {
                parts.append(String(result.text.characters))
            }
            return parts
        }
        let file = try AVAudioFile(forReading: url)
        if let end = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: end)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let text = try await collect.value
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return text
    }
}

/// A round of a spoken conversation: what the AI asks, the timer while you
/// answer, then your recording and the AI's rating.
struct SpeakingPanel: View {
    let id: UUID
    let round: WritingDoc.Spoken.Round
    let index: Int
    /// Only the last round can be recorded, waits for the AI or shows an error.
    let isLast: Bool
    let step: WritingModel.SpeakingStep?
    let error: String?
    @ObservedObject var model: WritingModel
    @ObservedObject var recorder: SpeakingRecorder

    private var recordingKey: String { WritingModel.audioName(id, round: index) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            promptCard
            if let audio = round.audio {
                playback(audio)
                result
            } else if isLast {
                if recorder.recording == recordingKey {
                    countdown
                } else if !round.prompt.isEmpty {
                    start
                }
            }
            if isLast, let error {
                errorCard(error)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.smooth, value: error)
        .animation(Motion.smooth, value: round.audio)
        .animation(Motion.smooth, value: recorder.recording)
        .padding(.vertical, index == 0 ? 0 : 12)
    }

    /// What went wrong, with the ways out: record again when the recording
    /// itself is unusable, otherwise try the failed step again.
    private func errorCard(_ error: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .symbolEffect(.bounce, value: error)
            Text(error).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if round.audio != nil, round.transcript == nil {
                Button {
                    withAnimation(Motion.smooth) { model.recordAgain(id) }
                } label: {
                    Label(L("Neu aufnehmen"), systemImage: "mic.fill")
                }
                .buttonStyle(PrimaryButtonStyle(tint: .red))
                .controlSize(.small)
                .help(L("Die Aufnahme verwerfen und noch einmal antworten"))
            }
            Button {
                if round.prompt.isEmpty { model.prepareRound(id) } else { model.analyze(id) }
            } label: {
                Label(L("Erneut versuchen"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(SoftButtonStyle(tint: .accentColor))
            .controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).strokeBorder(Color.orange.opacity(0.25)))
    }

    private var promptCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: index == 0 ? "person.wave.2.fill" : "bubble.left.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.teal.gradient))
            if round.prompt.isEmpty {
                if isLast, step == .task {
                    CheckingDots(label: index == 0 ? L("erfindet eine Aufgabe …") : L("antwortet …"))
                }
            } else {
                Text(round.prompt)
                    .font(.system(size: 17, design: .serif))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SpeakButton(voice: model.voice, id: model.voiceID(id, round: index), text: round.prompt)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.teal.opacity(0.25)))
    }

    private var start: some View {
        VStack(spacing: 10) {
            Text(L("Zeit: %@", Self.clock(TimeInterval(round.seconds))))
                .font(.callout).foregroundStyle(.secondary)
            Button {
                model.startRecording(id)
            } label: {
                Label(L("Aufnahme starten"), systemImage: "mic.fill")
                    .padding(.horizontal, 8).padding(.vertical, 3)
            }
            .buttonStyle(PrimaryButtonStyle(tint: .red))
            .disabled(recorder.recording != nil)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var countdown: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { context in
            let total = TimeInterval(max(round.seconds, 1))
            let elapsed = min(total, context.date.timeIntervalSince(recorder.started ?? context.date))
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(.red).frame(width: 10, height: 10)
                        .opacity(Int(elapsed * 2) % 2 == 0 ? 1 : 0.3)
                    Text(Self.clock(total - elapsed))
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                ProgressView(value: elapsed, total: total)
                    .tint(.red)
                    .frame(maxWidth: 320)
                Button {
                    recorder.stopRecording()
                } label: {
                    Label(L("Aufnahme beenden"), systemImage: "stop.fill")
                }
                .buttonStyle(SoftButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private func playback(_ audio: String) -> some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let position = recorder.position(audio)
            HStack(spacing: 10) {
                Button {
                    recorder.togglePlay(Paths.speaking.appendingPathComponent(audio), id: audio)
                } label: {
                    Image(systemName: recorder.playing == audio ? "pause.fill" : "play.fill")
                        .frame(width: 18)
                }
                .buttonStyle(.bordered)
                Slider(value: Binding(get: { position?.time ?? 0 },
                                      set: { recorder.seek(audio, to: $0) }),
                       in: 0...max(position?.duration ?? 1, 0.1))
                    .disabled(position == nil)
                Text(Self.clock(position?.time ?? 0) + " / " + Self.clock(position?.duration ?? 0))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Text(L("Deine Aufnahme")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var result: some View {
        if let percent = round.percent, let level = round.level {
            HStack(spacing: 14) {
                Text(L("Bewertung:")).foregroundStyle(.secondary)
                Text("\(percent) %").font(.title2.weight(.semibold)).monospacedDigit()
                Text("|").foregroundStyle(.tertiary)
                Text(L("Niveau:")).foregroundStyle(.secondary)
                Text(level).font(.title2.weight(.semibold)).foregroundStyle(.teal)
            }
        } else if isLast, step == .transcribing {
            CheckingDots(label: L("erkennt deine Antwort …"))
        } else if isLast, step == .rating {
            CheckingDots(label: L("bewertet …"))
        }
        if round.transcript != nil {
            Text(L("Erkannt und Satz für Satz geprüft:"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
