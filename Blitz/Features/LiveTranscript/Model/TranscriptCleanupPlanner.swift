import Foundation

/// Picks the next stretch of finals a model cleans and sorts by speaker in one request.
enum TranscriptCleanupPlanner {
    enum Mode: Sendable {
        /// The recording runs, so only settled lines whose turn is over are ready.
        case live
        /// Everything not yet cleaned, after Stop or from the button.
        case flush
        /// Only lines whose speaker was removed, which the user is waiting on.
        case guessesOnly
    }

    /// The other speaker's transcriber lags, so a younger segment can still get a result before it.
    static let settle: Duration = .seconds(4)
    /// Silence that ends a turn when the other side has not spoken since.
    static let pause: Duration = .milliseconds(2_500)
    /// A monologue is cleaned in passes rather than held back until the speaker stops.
    static let longRun = 600
    /// A stretch still short this long after its first line goes anyway, so the panel catches up.
    static let maxWait: Duration = .seconds(30)

    /// Contiguous uncleaned finals in transcript order; guessed lines come first, whatever the mode.
    static func next(
        in transcript: LiveTranscript, now: Duration, lastHeard: [TranscriptSource: Duration],
        excluding inFlight: Set<UUID>, mode: Mode, budget: TranscriptAIBudget
    ) -> [UUID]? {
        let segments = transcript.segments
        func pending(_ segment: LiveTranscript.Segment) -> Bool {
            segment.isFinal && !transcript.isCleaned(segment.id) && !transcript.isDismissed(segment.id)
                && !inFlight.contains(segment.id)
        }
        if let guess = segments.firstIndex(where: { transcript.guessedIDs.contains($0.id) && pending($0) }) {
            var start = guess
            while start > segments.startIndex, pending(segments[start - 1]) { start -= 1 }
            return stretch(in: segments, from: start, budget: budget, isPending: pending) { _ in true }
                .map { $0.map(\.id) }
        }
        guard mode != .guessesOnly, let start = segments.firstIndex(where: pending) else { return nil }
        guard mode == .live else {
            return stretch(in: segments, from: start, budget: budget, isPending: pending) { _ in true }
                .map { $0.map(\.id) }
        }
        guard
            var lines = stretch(
                in: segments, from: start, budget: budget, isPending: pending,
                isReady: { now - $0.start >= settle })
        else { return nil }
        let length = joined(lines).count
        if length > budget.characters - longRun { return lines.map(\.id) }
        let end = start + lines.count
        let last = lines[lines.count - 1]
        let source = last.source
        let turnChanged = segments[end...].contains { $0.speaker != last.speaker }
        let stillSpeaking = segments.contains { $0.source == source && !$0.isFinal }
        let paused = !stillSpeaking && (lastHeard[source].map { now - $0 >= pause } ?? true)
        if !turnChanged, !paused {
            // The last turn goes on, so it waits unless it is already a long one.
            let trailing = lines.reversed().prefix { $0.speaker == last.speaker }.count
            if trailing < lines.count || joined(lines).count < longRun { lines.removeLast(trailing) }
        }
        guard let first = lines.first else { return nil }
        let quiet =
            !segments.contains { !$0.isFinal }
            && lastHeard.values.allSatisfy { now - $0 >= pause }
        guard joined(lines).count >= budget.liveBatch || now - first.start >= maxWait || quiet
        else { return nil }
        return lines.map(\.id)
    }

    /// From the start while lines are pending and ready, cut at the budget but never empty.
    private static func stretch(
        in segments: [LiveTranscript.Segment], from start: Int, budget: TranscriptAIBudget,
        isPending: (LiveTranscript.Segment) -> Bool, isReady: (LiveTranscript.Segment) -> Bool
    ) -> [LiveTranscript.Segment]? {
        var lines: [LiveTranscript.Segment] = []
        var length = 0
        for segment in segments[start...] {
            guard isPending(segment), isReady(segment) else { break }
            if !lines.isEmpty, length + segment.text.count > budget.characters { break }
            lines.append(segment)
            length += segment.text.count + 1
        }
        return lines.isEmpty ? nil : lines
    }

    private static func joined(_ segments: [LiveTranscript.Segment]) -> String {
        segments.map(\.text).joined(separator: " ")
    }
}
