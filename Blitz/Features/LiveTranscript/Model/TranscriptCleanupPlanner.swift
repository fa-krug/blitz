import Foundation

/// Picks the next run of one speaker's finals to hand a model, or to keep raw as its own cleanup.
enum TranscriptCleanupPlanner {
    enum Chunk: Equatable {
        case clean([UUID])
        case keep([UUID])
    }

    /// The other speaker's transcriber lags, so a younger segment can still get a result before it.
    static let settle: Duration = .seconds(4)
    /// Silence that ends a turn when the other side has not spoken since.
    static let pause: Duration = .milliseconds(2_500)
    /// A monologue is cleaned in passes rather than held back until the speaker stops.
    static let longRun = 600
    /// Keeps one request, prompt and reply together, well inside the on-device window.
    static let maxChunk = 1_500
    /// Below either floor a passage has nothing for a model to fix, so its raw text stands.
    static let minWords = 3
    static let minCharacters = 15

    static func next(
        in transcript: LiveTranscript, now: Duration, lastHeard: [TranscriptSource: Duration],
        excluding inFlight: Set<UUID>, flush: Bool
    ) -> Chunk? {
        let segments = transcript.segments
        for run in runs(in: transcript, excluding: inFlight) {
            let ready =
                flush
                ? segments[run]
                : readyPart(of: run, in: segments, now: now, lastHeard: lastHeard)
            guard let ready else { continue }
            let chunk = firstChunk(of: ready)
            let text = joined(chunk)
            let words = text.split(whereSeparator: \.isWhitespace).count
            let ids = chunk.map(\.id)
            return words < minWords || text.count < minCharacters ? .keep(ids) : .clean(ids)
        }
        return nil
    }

    /// Maximal stretches of one speaker's eligible finals that nothing else interrupts.
    private static func runs(
        in transcript: LiveTranscript, excluding inFlight: Set<UUID>
    ) -> [Range<Int>] {
        let segments = transcript.segments
        var runs: [Range<Int>] = []
        var start: Int?
        for (index, segment) in segments.enumerated() {
            let eligible =
                segment.isFinal && !transcript.isCleaned(segment.id) && !inFlight.contains(segment.id)
            if let open = start, eligible, segments[open].speaker == segment.speaker { continue }
            if let open = start { runs.append(open..<index) }
            start = eligible ? index : nil
        }
        if let open = start { runs.append(open..<segments.endIndex) }
        return runs
    }

    /// A chunk always ends on a settled segment, so nothing can later land inside it.
    private static func readyPart(
        of run: Range<Int>, in segments: [LiveTranscript.Segment], now: Duration,
        lastHeard: [TranscriptSource: Duration]
    ) -> ArraySlice<LiveTranscript.Segment>? {
        let speaker = segments[run.lowerBound].speaker
        let settled = segments[run].prefix { now - $0.start >= settle }
        let turnChanged = segments[run.upperBound...].contains { $0.speaker != speaker }
        let stillSpeaking = segments.contains { $0.speaker.source == speaker.source && !$0.isFinal }
        let paused =
            !stillSpeaking && (lastHeard[speaker.source].map { now - $0 >= pause } ?? true)
        if settled.count == run.count, turnChanged || paused { return settled }
        if !settled.isEmpty, joined(settled).count >= longRun { return settled }
        return nil
    }

    /// Splits at segment boundaries into near-equal parts, so no tail is left too short to clean.
    private static func firstChunk(
        of run: ArraySlice<LiveTranscript.Segment>
    ) -> ArraySlice<LiveTranscript.Segment> {
        let total = joined(run).count
        guard total > maxChunk else { return run }
        let parts = (total + maxChunk - 1) / maxChunk
        let target = total / parts
        var length = -1
        var end = run.startIndex
        while end < run.endIndex {
            let grown = length + 1 + run[end].text.count
            if end > run.startIndex, grown > maxChunk || length >= target { break }
            length = grown
            end += 1
        }
        return run[run.startIndex..<end]
    }

    private static func joined(_ segments: ArraySlice<LiveTranscript.Segment>) -> String {
        segments.map(\.text).joined(separator: " ")
    }
}
