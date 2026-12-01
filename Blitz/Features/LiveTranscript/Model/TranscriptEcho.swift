import Foundation

/// The parts of a microphone line that are only the other side, overheard from the Mac's speakers.
enum TranscriptEcho {
    /// A played line may have begun this long before the overheard part of it.
    static let lookback: Duration = .seconds(15)
    /// The two transcribers cut the same audio at different moments.
    static let lookahead: Duration = .seconds(4)
    /// Without an end time, a line is taken to last this long per word.
    static let reachPerWord: Duration = .milliseconds(400)
    /// "Yes" is said by both sides, so a line this short must match a phrase that started near it.
    static let shortWords = 3
    static let shortWindow: Duration = .seconds(3)
    /// Shorter matched runs are words both sides happen to say, not an echo.
    static let shortestRun = 3
    /// What is left once the echo is cut out must be this long to be the user's own words.
    static let shortestRemainder = 2

    /// Nil drops the line, the same text keeps it, and any other text is what the user said.
    static func remainder(heard: LiveTranscript.Segment, of played: [LiveTranscript.Segment]) -> String? {
        let tokens = heard.text.split(whereSeparator: \.isWhitespace)
        let words = tokens.map { normalized($0) }
        let spoken = words.filter { !$0.isEmpty }
        guard !spoken.isEmpty else { return heard.text }
        if spoken.count <= shortWords {
            let isEcho = played.contains {
                $0.start >= heard.start - shortWindow && $0.start <= heard.start + shortWindow
                    && contains(self.words(of: $0.text), spoken)
            }
            return isEcho ? nil : heard.text
        }
        let echoed = echoedIndices(of: words, in: played.flatMap { self.words(of: $0.text) })
        guard !echoed.isEmpty else { return heard.text }
        let kept = tokens.indices.filter { !echoed.contains($0) }
        guard kept.filter({ !words[$0].isEmpty }).count >= shortestRemainder else { return nil }
        return kept.map { String(tokens[$0]) }.joined(separator: " ")
    }

    /// How far after a heard line's start the other side's lines are compared with it.
    static func reach(of heard: LiveTranscript.Segment) -> Duration {
        let estimate = reachPerWord * heard.text.split(whereSeparator: \.isWhitespace).count
        return lookahead + max(estimate, heard.end.map { $0 - heard.start } ?? .zero)
    }

    static func words(of text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { normalized($0) }.filter { !$0.isEmpty }
    }

    /// Lowercased letters and digits, so punctuation and case never decide a match.
    private static func normalized(_ token: Substring) -> String {
        token.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Heard words matched in order with played ones, where they form runs of `shortestRun`.
    private static func echoedIndices(of heard: [String], in played: [String]) -> Set<Int> {
        guard !played.isEmpty else { return [] }
        let matched = alignment(heard, played)
        var echoed: Set<Int> = []
        var run: [Int] = []
        func close() {
            if run.filter({ matched.contains($0) }).count >= shortestRun { echoed.formUnion(run) }
            run = []
        }
        for index in heard.indices {
            if matched.contains(index) {
                run.append(index)
            } else if run.last == index - 1, index + 1 < heard.count, matched.contains(index + 1) {
                // One misheard or inserted word inside an echoed stretch belongs to it.
                run.append(index)
            } else if !heard[index].isEmpty {
                close()
            }
        }
        close()
        return echoed
    }

    /// The longest in-order match between the two word lists, as heard indices.
    private static func alignment(_ heard: [String], _ played: [String]) -> Set<Int> {
        let columns = played.count + 1
        var lengths = [Int](repeating: 0, count: (heard.count + 1) * columns)
        for row in 1...heard.count {
            for column in 1..<columns {
                lengths[row * columns + column] =
                    alike(heard[row - 1], played[column - 1])
                    ? lengths[(row - 1) * columns + column - 1] + 1
                    : max(lengths[(row - 1) * columns + column], lengths[row * columns + column - 1])
            }
        }
        var matched: Set<Int> = []
        var row = heard.count
        var column = played.count
        while row > 0, column > 0 {
            if alike(heard[row - 1], played[column - 1]),
                lengths[row * columns + column] == lengths[(row - 1) * columns + column - 1] + 1
            {
                matched.insert(row - 1)
                row -= 1
                column -= 1
            } else if lengths[(row - 1) * columns + column] >= lengths[row * columns + column - 1] {
                row -= 1
            } else {
                column -= 1
            }
        }
        return matched
    }

    /// The speakers blur an echo, so a long word may differ by a letter in four.
    private static func alike(_ first: String, _ second: String) -> Bool {
        guard !first.isEmpty, !second.isEmpty else { return false }
        if first == second { return true }
        guard min(first.count, second.count) >= 4 else { return false }
        return distance(first, second) <= max(first.count, second.count) / 4
    }

    private static func distance(_ first: String, _ second: String) -> Int {
        let a = Array(first)
        let b = Array(second)
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(previous[j] + 1, current[j - 1] + 1, substitution)
            }
            previous = current
        }
        return previous[b.count]
    }

    private static func contains(_ words: [String], _ phrase: [String]) -> Bool {
        guard phrase.count <= words.count else { return false }
        return (0...(words.count - phrase.count)).contains {
            words[$0..<$0 + phrase.count].elementsEqual(phrase)
        }
    }
}
