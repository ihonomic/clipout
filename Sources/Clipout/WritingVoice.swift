import AVFoundation
import ClipoutCore
import SwiftUI

/// Reads the writing editor aloud: corrected sentences and the AI's turns
/// in a conversation, with the voice chosen in Settings (Piper or a system
/// voice). An AI turn appears word by word as it is spoken.
@MainActor
final class WritingVoice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    /// AI turns appearing word by word: how many characters show so far.
    /// A turn not in here shows whole.
    @Published private(set) var shown: [UUID: Int] = [:]
    /// The line being read aloud now.
    @Published private(set) var speaking: UUID?

    private struct Item {
        var id: UUID
        var text: String
        /// Show the text word by word while speaking.
        var reveal: Bool
        /// Only appear word by word, without a voice.
        var silent = false
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    /// Waits for the Piper sentence that is playing.
    private var played: CheckedContinuation<Void, Never>?
    private var timer: Timer?
    private var queue: [Item] = []
    private var current: Item?
    /// Bumped by stop(): callbacks of what was stopped are ignored.
    private var generation = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Reads `text` after whatever is being read; `now` stops that first.
    func say(_ text: String, id: UUID, reveal: Bool = false, now: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if now { stop() }
        if reveal { shown[id] = 0 }
        queue.append(Item(id: id, text: text, reveal: reveal))
        next()
    }

    /// Loads the Piper voice while the AI is still writing, so reading starts at once.
    func warmUp() {
        guard let piper = PiperCatalog.selected(for: Prefs.sourceLang) else { return }
        Task.detached(priority: .utility) { _ = await PiperSpeaker.shared.speak("Ja.", with: piper) }
    }

    /// Lets a turn appear word by word without reading it.
    func appear(_ text: String, id: UUID) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        shown[id] = 0
        queue.append(Item(id: id, text: text, reveal: true, silent: true))
        next()
    }

    /// Stops reading; everything waiting is dropped and shows whole.
    func stop() {
        generation += 1
        timer?.invalidate()
        timer = nil
        player?.stop()
        endPlaying()
        synthesizer.stopSpeaking(at: .immediate)
        for item in queue { shown[item.id] = nil }
        if let current { shown[current.id] = nil }
        queue = []
        current = nil
        speaking = nil
    }

    // MARK: Playing

    private func next() {
        guard current == nil, !queue.isEmpty else { return }
        let item = queue.removeFirst()
        current = item
        let token = generation
        if item.silent {
            typewriter(item, token: token)
            return
        }
        speaking = item.id
        let language = Prefs.sourceLang
        if let piper = PiperCatalog.selected(for: language) {
            // Sentence by sentence: the first plays while the next is made,
            // instead of waiting for the whole text.
            let parts = SpeechTiming.chunks(item.text)
            Task { [weak self] in
                var upcoming: Task<AVAudioPCMBuffer?, Never>? = parts.first.map { part in
                    Task { await PiperSpeaker.shared.speak(part.text, with: piper) }
                }
                for (index, part) in parts.enumerated() {
                    let buffer = await upcoming?.value
                    guard let self, token == self.generation else { return }
                    upcoming = index + 1 < parts.count
                        ? Task { await PiperSpeaker.shared.speak(parts[index + 1].text, with: piper) } : nil
                    guard let buffer, let player = Self.player(for: buffer) else { continue }
                    await self.play(player, item: item, part: part, token: token)
                    guard token == self.generation else { return }
                }
                self?.finish(token)
            }
        } else {
            let utterance = AVSpeechUtterance(string: item.text)
            utterance.voice = SpeechMaker.voice(for: language)
            synthesizer.speak(utterance)
        }
    }

    /// Plays one sentence of a Piper item; returns when it has played or was stopped.
    private func play(_ player: AVAudioPlayer, item: Item, part: (start: Int, text: String), token: Int) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            self.player = player
            self.played = done
            player.delegate = self
            player.play()
            guard item.reveal else { return }
            let duration = max(player.duration, 0.1)
            // Piper doesn't say which word it is on: estimate from the time played.
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, token == self.generation, let player = self.player else { return }
                    self.shown[item.id] = part.start
                        + SpeechTiming.revealed(part.text, fraction: player.currentTime / duration)
                }
            }
        }
        timer?.invalidate()
        timer = nil
    }

    /// A sentence has played (or was stopped): go on with the next.
    private func endPlaying() {
        let done = played
        played = nil
        player = nil
        done?.resume()
    }

    /// Without a voice: a word about every 90 ms.
    private func typewriter(_ item: Item, token: Int) {
        let ends = SpeechTiming.words(item.text).map(\.end)
        var index = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, token == self.generation else { return }
                guard index < ends.count else { return self.finish(token) }
                self.shown[item.id] = ends[index]
                index += 1
            }
        }
    }

    private func finish(_ token: Int) {
        guard token == generation else { return }
        timer?.invalidate()
        timer = nil
        player = nil
        if let current { shown[current.id] = nil }
        current = nil
        speaking = nil
        next()
    }

    /// Plays Piper's audio straight from memory: nothing is written to disk.
    private static func player(for buffer: AVAudioPCMBuffer) -> AVAudioPlayer? {
        guard let samples = buffer.floatChannelData?[0] else { return nil }
        let count = Int(buffer.frameLength)
        let rate = UInt32(buffer.format.sampleRate)
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        // A 16-bit mono WAV.
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16))
        put(UInt16(1)); put(UInt16(1)); put(rate); put(rate * 2); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(UInt32(count * 2))
        let pcm = (0..<count).map { Int16(max(-1, min(1, samples[$0])) * 32767).littleEndian }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return try? AVAudioPlayer(data: data)
    }

    // MARK: Delegates

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let current = self.player, ObjectIdentifier(current) == finished else { return }
                self.endPlaying()
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        let end = characterRange.location + characterRange.length
        let text = utterance.speechString
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let current = self.current, current.reveal, current.text == text else { return }
                self.shown[current.id] = SpeechTiming.characters(text, utf16: end)
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.current?.text == text else { return }
                self.finish(self.generation)
            }
        }
    }
}

/// A turn as far as it has been spoken: the rest is there but invisible,
/// so the bubble keeps its size while the words appear.
struct RevealedText: View {
    let text: String
    /// Characters shown; nil: all.
    let shown: Int?

    var body: some View {
        if let shown, shown < text.count {
            let split = text.index(text.startIndex, offsetBy: max(0, shown))
            var seen = AttributedString(String(text[..<split]))
            var rest = AttributedString(String(text[split...]))
            seen.foregroundColor = .primary
            rest.foregroundColor = .clear
            return Text(seen + rest)
        }
        return Text(text)
    }
}

/// 🔊: reads a sentence aloud again; pulses while it is read.
struct SpeakButton: View {
    @ObservedObject var voice: WritingVoice
    let id: UUID
    let text: String

    var body: some View {
        let active = voice.speaking == id
        Button {
            if active { voice.stop() } else { voice.say(text, id: id, now: true) }
        } label: {
            Image(systemName: active ? "speaker.wave.2.fill" : "speaker.wave.2")
                .symbolEffect(.variableColor.iterative, isActive: active)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(active ? Color.purple : Color.secondary)
        .help(active ? L("Vorlesen anhalten") : L("Vorlesen"))
    }
}
