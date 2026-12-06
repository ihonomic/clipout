import Foundation

/// Which part of a sentence to show while it is read aloud, when the voice
/// doesn't say which word it is on (Piper): each word gets a share of the
/// time by its length, punctuation adds a pause.
public enum SpeechTiming {
    /// Each word's end (in characters) and roughly how long it takes to say.
    public static func words(_ text: String) -> [(end: Int, weight: Double)] {
        var result: [(end: Int, weight: Double)] = []
        var offset = 0, length = 0, pause = 0.0
        func close() {
            if length > 0 { result.append((offset, Double(length) + 1 + pause)) }
            length = 0; pause = 0
        }
        for character in text {
            if character.isWhitespace {
                close()  // the word ends before this space
            } else if character.isLetter || character.isNumber {
                length += 1
            } else if ",;:–—".contains(character) {
                pause += 3
            } else if ".!?".contains(character) {
                pause += 6
            }
            offset += 1
        }
        close()
        return result
    }

    /// The characters to show once `fraction` (0…1) of the speech has
    /// played: up to the end of the word being spoken, whole words only.
    public static func revealed(_ text: String, fraction: Double) -> Int {
        let list = words(text)
        guard fraction > 0, !list.isEmpty else { return 0 }
        if fraction >= 1 { return text.count }
        let total = list.reduce(0) { $0 + $1.weight }
        var start = 0.0
        var shown = 0
        for word in list {
            // A word shows as soon as it starts.
            if start / total <= fraction { shown = word.end } else { break }
            start += word.weight
        }
        return shown
    }

    /// The text in sentences to voice one after another, each with where it
    /// starts (in characters). A very short sentence goes with the next.
    public static func chunks(_ text: String) -> [(start: Int, text: String)] {
        var result: [(start: Int, text: String)] = []
        var start = 0, current = "", offset = 0
        var previous: Character?
        for character in text {
            if current.isEmpty, character.isWhitespace { start = offset + 1; offset += 1; continue }
            if character.isWhitespace, let previous, ".!?…".contains(previous),
               current.count >= 12 {
                result.append((start, current))
                current = ""
                start = offset + 1
            } else {
                current.append(character)
            }
            previous = character
            offset += 1
        }
        let rest = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { result.append((start, rest)) }
        return result
    }

    /// A word ends at a UTF-16 offset (what AVSpeechSynthesizer reports):
    /// the same place in characters.
    public static func characters(_ text: String, utf16 offset: Int) -> Int {
        let index = String.Index(utf16Offset: min(offset, text.utf16.count), in: text)
        return text.distance(from: text.startIndex, to: index)
    }
}
