import Foundation

/// Whether a microphone line is only the other side, overheard from the Mac's speakers.
enum TranscriptEcho {
    /// A played line may have begun this long before the overheard part of it.
    static let lookback: Duration = .seconds(15)
    /// The two transcribers cut the same audio at different moments.
    static let lookahead: Duration = .seconds(4)
    /// "Yes" is said by both sides, so a line this short must match a phrase that started near it.
    static let shortWords = 3
    static let shortWindow: Duration = .seconds(3)
    /// Word pairs rather than words, so a reply that reuses the question's words is not an echo.
    static let sharedPairs = 0.6

    static func isEcho(heard: LiveTranscript.Segment, of played: [LiveTranscript.Segment]) -> Bool {
        let words = words(of: heard.text)
        guard !words.isEmpty else { return false }
        if words.count <= shortWords {
            return played.contains {
                $0.start >= heard.start - shortWindow && $0.start <= heard.start + shortWindow
                    && contains(Self.words(of: $0.text), words)
            }
        }
        let heardPairs = pairs(of: words)
        let playedPairs = Set(pairs(of: played.flatMap { Self.words(of: $0.text) }))
        let shared = heardPairs.filter { playedPairs.contains($0) }.count
        return Double(shared) / Double(heardPairs.count) >= sharedPairs
    }

    static func words(of text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func pairs(of words: [String]) -> [String] {
        zip(words, words.dropFirst()).map { "\($0) \($1)" }
    }

    private static func contains(_ words: [String], _ phrase: [String]) -> Bool {
        guard phrase.count <= words.count else { return false }
        return (0...(words.count - phrase.count)).contains {
            words[$0..<$0 + phrase.count].elementsEqual(phrase)
        }
    }
}
