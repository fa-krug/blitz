import Foundation

/// Which capture a result came from; each source has at most one volatile segment.
enum TranscriptSource: Sendable {
    case microphone
    case system
}

enum TranscriptSpeaker: Hashable, Sendable {
    case you
    /// The other side while its voices are not told apart.
    case system
    /// One voice of the other side, numbered by the diarizer; the label renumbers by appearance.
    case participant(Int)

    var source: TranscriptSource {
        switch self {
        case .you: .microphone
        case .system, .participant: .system
        }
    }
}

/// Both sources' results interleaved by start time, with the other side split into voices.
struct LiveTranscript: Sendable, Equatable {
    struct Segment: Sendable, Equatable, Identifiable {
        let id: UUID
        var speaker: TranscriptSpeaker
        var start: Duration
        var text: String
        var isFinal: Bool
        /// Where the words stop, which a long line's echo check needs; nil where nothing said.
        var end: Duration?
    }

    /// A model's rewrite of one speaker's contiguous finals, which themselves stay raw.
    struct Cleanup: Sendable, Equatable {
        let segmentIDs: [UUID]
        let text: String
    }

    enum Rendition: Sendable {
        case cleaned
        case original
    }

    /// One speaker's words in a result, which a diarized final can hold several of.
    struct Part: Sendable, Equatable {
        let speaker: TranscriptSpeaker
        let start: Duration
        let text: String
        var end: Duration?

        init(speaker: TranscriptSpeaker, start: Duration, text: String, end: Duration? = nil) {
            self.speaker = speaker
            self.start = start
            self.text = text
            self.end = end
        }
    }

    /// Consecutive segments of one speaker, as the view and both exports show them.
    struct Block: Sendable, Identifiable {
        let id: UUID
        let speaker: TranscriptSpeaker
        let label: String
        /// From 1 in the order participants first speak, which also picks their colour.
        let participantNumber: Int?
        let start: Duration
        fileprivate(set) var pieces: [Piece]

        var text: String { pieces.map(\.text).joined(separator: " ") }
    }

    struct Piece: Sendable, Identifiable {
        enum Kind: Sendable {
            case cleaned
            case final
            case volatile
        }

        let id: UUID
        let text: String
        let kind: Kind
    }

    private(set) var segments: [Segment] = []
    private(set) var cleanups: [Cleanup] = []
    private var cleanedIDs: Set<UUID> = []

    var isEmpty: Bool { segments.isEmpty }
    var hasCleanups: Bool { !cleanups.isEmpty }
    var hasUncleanedFinalText: Bool { segments.contains { $0.isFinal && !isCleaned($0.id) } }

    func isCleaned(_ id: UUID) -> Bool { cleanedIDs.contains(id) }

    mutating func apply(
        text: String, start: Duration, isFinal: Bool, from speaker: TranscriptSpeaker
    ) {
        apply([Part(speaker: speaker, start: start, text: text)], isFinal: isFinal, from: speaker.source)
    }

    /// Replaces the source's volatile; a microphone final that only echoes the speakers is dropped.
    mutating func apply(_ parts: [Part], isFinal: Bool, from source: TranscriptSource) {
        let volatileIndex = segments.firstIndex { $0.speaker.source == source && !$0.isFinal }
        // The finished utterance keeps its volatile's id, so a view does not re-create the row.
        var reusedID = volatileIndex.map { segments[$0].id }
        if let volatileIndex { segments.remove(at: volatileIndex) }
        for part in parts {
            let trimmed = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let id = reusedID ?? UUID()
            reusedID = nil
            let segment = Segment(
                id: id, speaker: part.speaker, start: part.start, text: trimmed, isFinal: isFinal,
                end: part.end)
            let index = segments.lastIndex { $0.start <= part.start }.map { $0 + 1 } ?? 0
            segments.insert(segment, at: index)
            dropCleanup(splitAt: index)
        }
        if isFinal, let start = parts.first?.start { dropEchoes(near: start) }
    }

    /// The diarizer found two voices to be one; their segments and cleanups stay as they are.
    mutating func relabel(participant from: Int, as into: Int) {
        for index in segments.indices where segments[index].speaker == .participant(from) {
            segments[index].speaker = .participant(into)
        }
    }

    /// Participants are numbered in the order they first speak, whatever the diarizer called them.
    func label(of speaker: TranscriptSpeaker) -> String {
        label(of: speaker, numbering: participantNumbers())
    }

    mutating func dropVolatile() {
        segments.removeAll { !$0.isFinal }
    }

    /// Ignored unless the ids are one speaker's contiguous, uncleaned finals in transcript order.
    mutating func applyCleanup(_ text: String, to segmentIDs: [UUID]) {
        guard let first = segmentIDs.first,
            let start = segments.firstIndex(where: { $0.id == first }),
            start + segmentIDs.count <= segments.count
        else { return }
        let run = segments[start..<start + segmentIDs.count]
        guard run.map(\.id) == segmentIDs,
            run.allSatisfy({
                $0.isFinal && $0.speaker == segments[start].speaker && !isCleaned($0.id)
            })
        else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = trimmed.isEmpty ? run.map(\.text).joined(separator: " ") : trimmed
        cleanups.append(Cleanup(segmentIDs: segmentIDs, text: kept))
        cleanedIDs.formUnion(segmentIDs)
    }

    func blocks(_ rendition: Rendition) -> [Block] {
        let cleanupsByFirstID: [UUID: Cleanup] =
            rendition == .original
            ? [:] : Dictionary(uniqueKeysWithValues: cleanups.map { ($0.segmentIDs[0], $0) })
        let numbers = participantNumbers()
        var blocks: [Block] = []
        var index = segments.startIndex
        while index < segments.endIndex {
            let segment = segments[index]
            let piece: Piece
            if let cleanup = cleanupsByFirstID[segment.id] {
                piece = Piece(id: segment.id, text: cleanup.text, kind: .cleaned)
                index += cleanup.segmentIDs.count
            } else {
                let kind: Piece.Kind = segment.isFinal ? .final : .volatile
                piece = Piece(id: segment.id, text: segment.text, kind: kind)
                index += 1
            }
            if blocks.last?.speaker == segment.speaker {
                blocks[blocks.count - 1].pieces.append(piece)
            } else {
                blocks.append(
                    Block(
                        id: segment.id, speaker: segment.speaker,
                        label: label(of: segment.speaker, numbering: numbers),
                        participantNumber: number(of: segment.speaker, in: numbers),
                        start: segment.start, pieces: [piece]))
            }
        }
        return blocks
    }

    func plainText(_ rendition: Rendition = .cleaned) -> String {
        blocks(rendition).map { "[\(Self.timestamp($0.start))] \($0.label): \($0.text)" }
            .joined(separator: "\n")
    }

    func markdown(
        startedAt: Date, duration: Duration, timeZone: TimeZone = .current,
        rendition: Rendition = .cleaned
    ) -> String {
        let date = Self.formatter("yyyy-MM-dd HH:mm", timeZone).string(from: startedAt)
        let header = "# Transcript\n\n\(date) · \(Self.length(duration))\n"
        return blocks(rendition).reduce(into: header) { document, block in
            document += "\n**\(block.label)** · \(Self.timestamp(block.start))\n\n"
            document += "\(block.text)\n"
        }
    }

    static func fileName(startedAt: Date, timeZone: TimeZone = .current) -> String {
        "Transcript \(formatter("yyyy-MM-dd HH-mm", timeZone).string(from: startedAt)).md"
    }

    private func participantNumbers() -> [Int: Int] {
        segments.reduce(into: [:]) { numbers, segment in
            guard case .participant(let id) = segment.speaker, numbers[id] == nil else { return }
            numbers[id] = numbers.count + 1
        }
    }

    private func label(of speaker: TranscriptSpeaker, numbering: [Int: Int]) -> String {
        switch speaker {
        case .you: "You"
        case .system: "System"
        case .participant: "Speaker \(number(of: speaker, in: numbering) ?? 1)"
        }
    }

    private func number(of speaker: TranscriptSpeaker, in numbering: [Int: Int]) -> Int? {
        guard case .participant(let id) = speaker else { return nil }
        return numbering[id] ?? numbering.count + 1
    }

    /// The raw microphone hears the speakers; what it overheard belongs to the other side.
    private mutating func dropEchoes(near start: Duration) {
        let candidates = segments.filter {
            $0.speaker == .you && $0.isFinal && !isCleaned($0.id)
                && start >= $0.start - TranscriptEcho.lookback
                && start <= $0.start + TranscriptEcho.reach(of: $0)
        }
        for heard in candidates {
            let reach = TranscriptEcho.reach(of: heard)
            let played = segments.filter {
                $0.speaker.source == .system && $0.isFinal
                    && $0.start >= heard.start - TranscriptEcho.lookback
                    && $0.start <= heard.start + reach
            }
            let remainder = TranscriptEcho.remainder(heard: heard, of: played)
            guard remainder != heard.text,
                let index = segments.firstIndex(where: { $0.id == heard.id })
            else { continue }
            if let remainder { segments[index].text = remainder } else { segments.remove(at: index) }
        }
    }

    /// A segment that lands inside a cleanup un-cleans it, so its run can be planned again.
    private mutating func dropCleanup(splitAt index: Int) {
        guard index > segments.startIndex, index + 1 < segments.endIndex else { return }
        let before = segments[index - 1].id
        let after = segments[index + 1].id
        guard
            let split = cleanups.firstIndex(where: {
                $0.segmentIDs.contains(before) && $0.segmentIDs.contains(after)
            })
        else { return }
        cleanedIDs.subtract(cleanups.remove(at: split).segmentIDs)
    }

    private static func timestamp(_ offset: Duration) -> String {
        let seconds = max(0, offset.components.seconds)
        return "\(padded(seconds / 3600)):\(padded(seconds / 60 % 60)):\(padded(seconds % 60))"
    }

    private static func length(_ duration: Duration) -> String {
        let seconds = max(0, duration.components.seconds)
        let minutesAndSeconds = "\(padded(seconds / 60 % 60)):\(padded(seconds % 60))"
        return seconds < 3600 ? minutesAndSeconds : "\(seconds / 3600):\(minutesAndSeconds)"
    }

    private static func padded(_ value: Int64) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    private static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }
}
