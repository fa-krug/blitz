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
    /// Someone the user named for a block, apart from the voices the diarizer tells apart.
    case named(Int)

    var source: TranscriptSource {
        switch self {
        case .you: .microphone
        case .system, .participant, .named: .system
        }
    }
}

/// Both sources' results interleaved by start time, with the other side split into voices.
struct LiveTranscript: Sendable, Equatable {
    struct Segment: Sendable, Equatable, Identifiable {
        let id: UUID
        var speaker: TranscriptSpeaker
        /// The capture it came from, which a later change of speaker never changes.
        let source: TranscriptSource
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
    struct Block: Sendable, Equatable, Identifiable {
        let id: UUID
        let speaker: TranscriptSpeaker
        let label: String
        /// From 1 in the order participants first speak, which also picks their colour.
        let participantNumber: Int?
        let start: Duration
        fileprivate(set) var pieces: [Piece]

        var text: String { pieces.map(\.text).joined(separator: " ") }
    }

    struct Piece: Sendable, Equatable, Identifiable {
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
    /// What the user called a speaker, in place of its default label.
    private(set) var names: [TranscriptSpeaker: String] = [:]
    /// Who a voice is by the meeting itself or a remembered voice; the user's own name wins.
    private(set) var automaticNames: [TranscriptSpeaker: String] = [:]
    /// Who a model thinks a voice is, offered to the user and never applied on its own.
    private(set) var suggestedNames: [TranscriptSpeaker: String] = [:]
    private var dismissedSuggestions: Set<TranscriptSpeaker> = []
    /// Off while the call plays on headphones, where the microphone hears no speakers to filter.
    var filtersEcho = true
    /// Taken out by the user; a later line of theirs lands on a neighbour's speaker as a guess.
    private(set) var removed: Set<TranscriptSpeaker> = []
    /// Merged speakers, so a voice's later lines follow the person it turned out to be.
    private var aliases: [TranscriptSpeaker: TranscriptSpeaker] = [:]
    private var nextNamed = 0
    /// Lines whose speaker the user chose, which a model may never change.
    private(set) var fixedIDs: Set<UUID> = []
    /// Lines whose speaker was removed and only guessed from their neighbours.
    private(set) var guessedIDs: Set<UUID> = []
    /// Lines a model found to be no one's speech, which the cleaned rendition leaves out.
    private(set) var dismissedIDs: Set<UUID> = []

    var isEmpty: Bool { segments.isEmpty }
    var hasCleanups: Bool { !cleanups.isEmpty || !dismissedIDs.isEmpty }
    var hasUncleanedFinalText: Bool {
        segments.contains { $0.isFinal && !isCleaned($0.id) && !isDismissed($0.id) }
    }

    func isCleaned(_ id: UUID) -> Bool { cleanedIDs.contains(id) }
    func isDismissed(_ id: UUID) -> Bool { dismissedIDs.contains(id) }

    /// Everyone still in the transcript, in the order they first speak.
    var speakers: [TranscriptSpeaker] {
        var seen: Set<TranscriptSpeaker> = []
        return segments.compactMap { segment in
            guard !removed.contains(segment.speaker), seen.insert(segment.speaker).inserted else {
                return nil
            }
            return segment.speaker
        }
    }

    mutating func apply(
        text: String, start: Duration, isFinal: Bool, from speaker: TranscriptSpeaker
    ) {
        apply([Part(speaker: speaker, start: start, text: text)], isFinal: isFinal, from: speaker.source)
    }

    /// Replaces the source's volatile; a microphone final that only echoes the speakers is dropped.
    mutating func apply(_ parts: [Part], isFinal: Bool, from source: TranscriptSource) {
        let volatileIndex = segments.firstIndex { $0.source == source && !$0.isFinal }
        // The finished utterance keeps its volatile's id, so a view does not re-create the row.
        var reusedID = volatileIndex.map { segments[$0].id }
        if let volatileIndex { segments.remove(at: volatileIndex) }
        for part in parts {
            let trimmed = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let id = reusedID ?? UUID()
            reusedID = nil
            let segment = Segment(
                id: id, speaker: resolved(part.speaker), source: source, start: part.start,
                text: trimmed, isFinal: isFinal, end: part.end)
            let index = segments.lastIndex { $0.start <= part.start }.map { $0 + 1 } ?? 0
            segments.insert(segment, at: index)
            if isFinal, removed.contains(segment.speaker), let guess = neighbour(of: index) {
                segments[index].speaker = guess
                guessedIDs.insert(id)
            }
            dropCleanup(splitAt: index)
        }
        if isFinal, let start = parts.first?.start { dropEchoes(near: start) }
    }

    /// The diarizer found two voices to be one; their segments and cleanups stay as they are.
    mutating func relabel(participant from: Int, as into: Int) {
        for index in segments.indices where segments[index].speaker == .participant(from) {
            segments[index].speaker = .participant(into)
        }
        if names[.participant(into)] == nil { names[.participant(into)] = names[.participant(from)] }
        names[.participant(from)] = nil
        automaticNames[.participant(from)] = nil
        if suggestedNames[.participant(into)] == nil {
            suggestedNames[.participant(into)] = suggestedNames[.participant(from)]
        }
        suggestedNames[.participant(from)] = nil
    }

    /// Replaces every automatic name at once, since each comes from the whole meeting as it stands.
    mutating func setAutomaticNames(_ automatic: [Int: String]) {
        automaticNames = Dictionary(
            uniqueKeysWithValues: automatic.compactMap { id, name in
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : (TranscriptSpeaker.participant(id), trimmed)
            })
    }

    /// A model's guess at who a voice is; dropped once the user names that speaker themselves.
    mutating func suggest(_ name: String, for speaker: TranscriptSpeaker) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, speaker != .you, speaker != .system, names[speaker] == nil,
            !dismissedSuggestions.contains(speaker), speakers.contains(speaker),
            label(of: speaker) != trimmed
        else { return }
        suggestedNames[speaker] = trimmed
    }

    /// A dismissed guess stays dismissed for that voice, whatever later passes suggest.
    mutating func dismissSuggestion(for speaker: TranscriptSpeaker) {
        suggestedNames[speaker] = nil
        dismissedSuggestions.insert(speaker)
    }

    // MARK: - Speakers the user corrects

    /// Names a speaker everywhere; a name another speaker already has merges the two.
    mutating func rename(_ speaker: TranscriptSpeaker, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let other = self.speaker(named: name), other != speaker {
            merge(speaker, into: other)
        } else if case .named = speaker, name.isEmpty {
            return
        } else {
            names[speaker] = name.isEmpty ? nil : name
            suggestedNames[speaker] = nil
        }
    }

    /// Gives one block to the speaker of that name, or to someone new by it.
    mutating func rename(block id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let target = speaker(named: name) ?? newSpeaker(named: name)
        move(block: id, to: target)
    }

    mutating func move(block id: UUID, to speaker: TranscriptSpeaker) {
        let ids = Set(segmentIDs(ofBlock: id))
        for index in segments.indices where ids.contains(segments[index].id) {
            segments[index].speaker = speaker
        }
        fixedIDs.formUnion(ids)
        guessedIDs.subtract(ids)
        dropBrokenCleanups()
    }

    /// Hands each of the speaker's lines to a neighbour as a guess; false when nobody else spoke.
    @discardableResult
    mutating func remove(_ speaker: TranscriptSpeaker) -> Bool {
        guard speakers.contains(where: { $0 != speaker }) else { return false }
        removed.insert(speaker)
        for index in segments.indices where segments[index].speaker == speaker && segments[index].isFinal {
            guard let guess = neighbour(of: index) else { continue }
            segments[index].speaker = guess
            guessedIDs.insert(segments[index].id)
            fixedIDs.remove(segments[index].id)
        }
        // A guess is cleaned again inside whichever turn the model finds it belongs to.
        let unclean = cleanups.filter { $0.segmentIDs.contains(where: guessedIDs.contains) }
        cleanups.removeAll { $0.segmentIDs.contains(where: guessedIDs.contains) }
        for cleanup in unclean { cleanedIDs.subtract(cleanup.segmentIDs) }
        dropBrokenCleanups()
        return true
    }

    /// One turn of a model's answer: the lines go to that speaker and the text becomes their cleanup.
    /// False, changing nothing, unless they are contiguous uncleaned finals the speaker may have.
    @discardableResult
    mutating func applyTurn(_ ids: [UUID], speaker: TranscriptSpeaker, text: String) -> Bool {
        guard let range = pendingRange(of: ids), !removed.contains(speaker),
            segments[range].allSatisfy({ segment in
                (speaker != .you || segment.source == .microphone)
                    && (!fixedIDs.contains(segment.id) || segment.speaker == speaker)
            })
        else { return false }
        for index in range { segments[index].speaker = speaker }
        guessedIDs.subtract(ids)
        applyCleanup(text, to: ids)
        return isCleaned(ids[0])
    }

    /// Lines a model found to be no one's speech; only short ones, since a longer one says something.
    @discardableResult
    mutating func dismiss(_ ids: [UUID]) -> Bool {
        guard let range = pendingRange(of: ids),
            segments[range].allSatisfy({
                $0.text.split(whereSeparator: \.isWhitespace).count <= Self.dismissibleWords
            })
        else { return false }
        dismissedIDs.formUnion(ids)
        guessedIDs.subtract(ids)
        return true
    }

    /// Lines a model could not answer for keep their speaker and raw text, so none is asked twice.
    mutating func keepRaw(_ ids: [UUID]) {
        let wanted = Set(ids)
        var run: [Segment] = []
        func close() {
            if !run.isEmpty { applyCleanup(run.map(\.text).joined(separator: " "), to: run.map(\.id)) }
            run = []
        }
        for segment in segments {
            guard wanted.contains(segment.id), segment.isFinal, !isCleaned(segment.id),
                !isDismissed(segment.id)
            else {
                close()
                continue
            }
            if let last = run.last, last.speaker != segment.speaker { close() }
            run.append(segment)
        }
        close()
        guessedIDs.subtract(ids)
    }

    /// A model found two labels to be one person; a name the user gave is the one kept.
    @discardableResult
    mutating func mergeSpeakers(_ speaker: TranscriptSpeaker, into other: TranscriptSpeaker) -> Bool {
        let present = speakers
        guard speaker != other, speaker != .you, other != .you, present.contains(speaker),
            present.contains(other), names[speaker] == nil || names[other] == nil
        else { return false }
        if names[speaker] != nil {
            merge(other, into: speaker)
        } else {
            merge(speaker, into: other)
        }
        return true
    }

    /// The segments' indices when they are contiguous finals in order that nothing has cleaned.
    private func pendingRange(of ids: [UUID]) -> Range<Int>? {
        guard let first = ids.first, let start = segments.firstIndex(where: { $0.id == first }),
            start + ids.count <= segments.count
        else { return nil }
        let range = start..<start + ids.count
        guard segments[range].map(\.id) == ids,
            segments[range].allSatisfy({ $0.isFinal && !isCleaned($0.id) && !isDismissed($0.id) })
        else { return nil }
        return range
    }

    /// A longer line carries content, which only the user may take out.
    static let dismissibleWords = 4

    /// The block's segments: consecutive finals of one speaker from the block's first.
    func segmentIDs(ofBlock id: UUID) -> [UUID] {
        guard let start = segments.firstIndex(where: { $0.id == id }) else { return [] }
        let speaker = segments[start].speaker
        // A dismissed line the cleaned rendition hides does not end the block it sits in.
        return segments[start...].prefix { $0.speaker == speaker || isDismissed($0.id) }
            .filter { $0.speaker == speaker }.map(\.id)
    }

    private func speaker(named name: String) -> TranscriptSpeaker? {
        guard !name.isEmpty else { return nil }
        let numbering = participantNumbers()
        return speakers.first {
            label(of: $0, numbering: numbering).compare(name, options: .caseInsensitive) == .orderedSame
        }
    }

    private mutating func newSpeaker(named name: String) -> TranscriptSpeaker {
        defer { nextNamed += 1 }
        names[.named(nextNamed)] = name
        return .named(nextNamed)
    }

    private mutating func merge(_ speaker: TranscriptSpeaker, into other: TranscriptSpeaker) {
        for index in segments.indices where segments[index].speaker == speaker {
            segments[index].speaker = other
        }
        for (alias, target) in aliases where target == speaker { aliases[alias] = other }
        aliases[speaker] = other
        names[speaker] = nil
        automaticNames[speaker] = nil
        suggestedNames[speaker] = nil
    }

    private func resolved(_ speaker: TranscriptSpeaker) -> TranscriptSpeaker {
        var speaker = speaker
        var hops = 0
        while let next = aliases[speaker], hops < aliases.count {
            speaker = next
            hops += 1
        }
        return speaker
    }

    /// The nearest earlier final of someone still here, else the nearest later one.
    private func neighbour(of index: Int) -> TranscriptSpeaker? {
        let own = segments[index].speaker
        func candidate(_ segment: Segment) -> Bool {
            segment.isFinal && segment.speaker != own && !removed.contains(segment.speaker)
        }
        return segments[..<index].last(where: candidate)?.speaker
            ?? segments[(index + 1)...].first(where: candidate)?.speaker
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
            if rendition == .cleaned, isDismissed(segment.id) {
                index += 1
                continue
            }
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

    static func fileName(
        startedAt: Date, extension pathExtension: String = "md", timeZone: TimeZone = .current
    ) -> String {
        "Transcript \(formatter("yyyy-MM-dd HH-mm", timeZone).string(from: startedAt)).\(pathExtension)"
    }

    private func participantNumbers() -> [TranscriptSpeaker: Int] {
        segments.reduce(into: [:]) { numbers, segment in
            guard number(of: segment.speaker, in: [:]) != nil, numbers[segment.speaker] == nil else {
                return
            }
            numbers[segment.speaker] = numbers.count + 1
        }
    }

    private func label(of speaker: TranscriptSpeaker, numbering: [TranscriptSpeaker: Int]) -> String {
        if let name = names[speaker] ?? automaticNames[speaker] { return name }
        return switch speaker {
        case .you: "You"
        case .system: "System"
        case .participant, .named: "Speaker \(number(of: speaker, in: numbering) ?? 1)"
        }
    }

    private func number(of speaker: TranscriptSpeaker, in numbering: [TranscriptSpeaker: Int]) -> Int? {
        switch speaker {
        case .participant, .named: numbering[speaker] ?? numbering.count + 1
        case .you, .system: nil
        }
    }

    /// The raw microphone hears the speakers; what it overheard belongs to the other side.
    private mutating func dropEchoes(near start: Duration) {
        guard filtersEcho else { return }
        let candidates = segments.filter {
            $0.speaker == .you && $0.source == .microphone && $0.isFinal && !isCleaned($0.id)
                && start >= $0.start - TranscriptEcho.lookback
                && start <= $0.start + TranscriptEcho.reach(of: $0)
        }
        for heard in candidates {
            let reach = TranscriptEcho.reach(of: heard)
            let played = segments.filter {
                $0.source == .system && $0.isFinal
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

    /// A cleanup stands only over one speaker's unbroken run, so a moved line un-cleans its run.
    private mutating func dropBrokenCleanups() {
        let positions = Dictionary(
            segments.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let broken = cleanups.filter { cleanup in
            let indices = cleanup.segmentIDs.compactMap { positions[$0] }
            guard indices.count == cleanup.segmentIDs.count, let first = indices.first else { return true }
            return indices != Array(first..<first + indices.count)
                || indices.contains {
                    segments[$0].speaker != segments[first].speaker || isDismissed(segments[$0].id)
                }
        }
        guard !broken.isEmpty else { return }
        cleanups.removeAll { cleanup in broken.contains { $0.segmentIDs == cleanup.segmentIDs } }
        for cleanup in broken { cleanedIDs.subtract(cleanup.segmentIDs) }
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
