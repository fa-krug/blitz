import Foundation

/// Parakeet's sentence pieces, each at the time it was emitted, joined into timed words.
enum ParakeetWords {
    /// Emission marks where a piece begins; this much after it covers a typical piece.
    static let lastPieceSeconds = 0.3

    /// A piece opening with a space starts a word; converted vocabularies spell it " " or "▁".
    static func words(
        from pieces: [(text: String, time: Double)], offset: Double
    ) -> [SpeechModelWire.Word] {
        var words: [(text: String, start: Double, last: Double)] = []
        for piece in pieces {
            let text = piece.text.replacingOccurrences(of: "▁", with: " ")
            if text.hasPrefix(" ") || words.isEmpty {
                words.append((text, piece.time, piece.time))
            } else {
                words[words.count - 1].text += text
                words[words.count - 1].last = piece.time
            }
        }
        return words.enumerated().map { index, word in
            let tail = word.last + lastPieceSeconds
            let end = index + 1 < words.count ? min(words[index + 1].start, tail) : tail
            return SpeechModelWire.Word(text: word.text, start: offset + word.start, end: offset + end)
        }
    }
}
