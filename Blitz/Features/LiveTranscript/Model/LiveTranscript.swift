import Foundation

enum TranscriptSpeaker: String, Sendable, CaseIterable {
    case you
    case system

    var label: String {
        switch self {
        case .you: "You"
        case .system: "System"
        }
    }
}

/// Two speakers' results interleaved by start time; each speaker has at most one volatile segment.
struct LiveTranscript: Sendable, Equatable {
    struct Segment: Sendable, Equatable, Identifiable {
        let id: UUID
        let speaker: TranscriptSpeaker
        var start: Duration
        var text: String
        var isFinal: Bool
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

    /// Consecutive segments of one speaker, as the view and both exports show them.
    struct Block: Sendable, Identifiable {
        let id: UUID
        let speaker: TranscriptSpeaker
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
        let volatileIndex = segments.firstIndex { $0.speaker == speaker && !$0.isFinal }
        // The finished utterance keeps its volatile's id, so a view does not re-create the row.
        let id = volatileIndex.map { segments[$0].id } ?? UUID()
        if let volatileIndex { segments.remove(at: volatileIndex) }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let segment = Segment(id: id, speaker: speaker, start: start, text: trimmed, isFinal: isFinal)
        let index = segments.lastIndex { $0.start <= start }.map { $0 + 1 } ?? 0
        segments.insert(segment, at: index)
        dropCleanup(splitAt: index)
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
                    Block(id: segment.id, speaker: segment.speaker, start: segment.start, pieces: [piece]))
            }
        }
        return blocks
    }

    func plainText(_ rendition: Rendition = .cleaned) -> String {
        blocks(rendition).map { "[\(Self.timestamp($0.start))] \($0.speaker.label): \($0.text)" }
            .joined(separator: "\n")
    }

    func markdown(
        startedAt: Date, duration: Duration, timeZone: TimeZone = .current,
        rendition: Rendition = .cleaned
    ) -> String {
        let date = Self.formatter("yyyy-MM-dd HH:mm", timeZone).string(from: startedAt)
        let header = "# Transcript\n\n\(date) · \(Self.length(duration))\n"
        return blocks(rendition).reduce(into: header) { document, block in
            document += "\n**\(block.speaker.label)** · \(Self.timestamp(block.start))\n\n"
            document += "\(block.text)\n"
        }
    }

    static func fileName(startedAt: Date, timeZone: TimeZone = .current) -> String {
        "Transcript \(formatter("yyyy-MM-dd HH-mm", timeZone).string(from: startedAt)).md"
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
