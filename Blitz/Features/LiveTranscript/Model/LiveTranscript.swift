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

    /// Consecutive segments of one speaker, as both exports print them.
    private struct Block {
        let speaker: TranscriptSpeaker
        let start: Duration
        var text: String
    }

    private(set) var segments: [Segment] = []

    var isEmpty: Bool { segments.isEmpty }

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
    }

    mutating func dropVolatile() {
        segments.removeAll { !$0.isFinal }
    }

    func plainText() -> String {
        blocks.map { "[\(Self.timestamp($0.start))] \($0.speaker.label): \($0.text)" }
            .joined(separator: "\n")
    }

    func markdown(startedAt: Date, duration: Duration, timeZone: TimeZone = .current) -> String {
        let date = Self.formatter("yyyy-MM-dd HH:mm", timeZone).string(from: startedAt)
        let header = "# Transcript\n\n\(date) · \(Self.length(duration))\n"
        return blocks.reduce(into: header) { document, block in
            document += "\n**\(block.speaker.label)** · \(Self.timestamp(block.start))\n\n"
            document += "\(block.text)\n"
        }
    }

    static func fileName(startedAt: Date, timeZone: TimeZone = .current) -> String {
        "Transcript \(formatter("yyyy-MM-dd HH-mm", timeZone).string(from: startedAt)).md"
    }

    private var blocks: [Block] {
        segments.reduce(into: []) { blocks, segment in
            if blocks.last?.speaker == segment.speaker {
                blocks[blocks.count - 1].text += " " + segment.text
            } else {
                blocks.append(Block(speaker: segment.speaker, start: segment.start, text: segment.text))
            }
        }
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
