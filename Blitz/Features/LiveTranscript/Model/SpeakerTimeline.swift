import Foundation

/// A recognised word and when it was said, on its own source's clock.
struct TranscriptWord: Sendable, Equatable {
    /// As the recogniser spelled it, leading space included.
    let text: String
    let start: Duration
    let end: Duration
}

/// Who spoke in each window of system audio, and the split of a final result into its speakers.
struct SpeakerTimeline: Sendable {
    /// A word takes the voice of the nearest window centre no further than this from it.
    static let reach: Duration = .seconds(1)
    /// A shorter stretch of one voice between others is the window blur at a turn, not a turn.
    static let shortestTurn: Duration = .milliseconds(1_200)
    /// A change of voice mid-sentence moves to a sentence's end at most this far away.
    static let sentenceReach: Duration = .seconds(1)

    private var speakers: [Int: Int] = [:]
    private var settled: Set<Int> = []
    private var frontier = -1
    private var latestWindow = -1
    /// The voice of the latest window with speech, for words still being recognised.
    private(set) var latestSpeaker: Int?

    /// Every window up to here is settled, so a word before it will not change voice.
    var settledThrough: Duration {
        frontier < 0 ? .zero : VoiceWindow(index: frontier, voice: nil).end
    }

    mutating func apply(_ event: SpeakerClusterer.Event) {
        switch event {
        case .assigned(let window, let speaker):
            settled.insert(window)
            if let speaker {
                speakers[window] = speaker
                if window >= latestWindow { (latestWindow, latestSpeaker) = (window, speaker) }
            }
            while settled.contains(frontier + 1) { frontier += 1 }
        case .merged(let from, let into):
            for (window, speaker) in speakers where speaker == from { speakers[window] = into }
            if latestSpeaker == from { latestSpeaker = into }
        }
    }

    func speaker(at time: Duration) -> Int? {
        let step = VoiceWindow.stride
        let firstCenter = VoiceWindow.duration / 2
        let nearestIndex = Int(((time - firstCenter) / step).rounded())
        let reachInWindows = Int((Self.reach / step).rounded(.up))
        var best: (speaker: Int, distance: Duration)?
        for index in nearestIndex - reachInWindows...nearestIndex + reachInWindows {
            guard let speaker = speakers[index] else { continue }
            let offset = VoiceWindow(index: index, voice: nil).center - time
            let distance = offset < .zero ? .zero - offset : offset
            guard distance <= Self.reach, distance < best?.distance ?? .seconds(Int.max) else {
                continue
            }
            best = (speaker, distance)
        }
        return best?.speaker
    }

    /// A reply too brief to carry a voice is still someone on the call: whoever spoke nearest it.
    private func nearestSpeaker(to time: Duration) -> Int? {
        speakers.min { first, second in
            let a = VoiceWindow(index: first.key, voice: nil).center - time
            let b = VoiceWindow(index: second.key, voice: nil).center - time
            let (left, right) = (a < .zero ? .zero - a : a, b < .zero ? .zero - b : b)
            return left == right ? first.key < second.key : left < right
        }?.value
    }

    /// Nil-voiced words lean on their neighbours; with no voice anywhere the result is `.system`.
    func parts(
        of words: [TranscriptWord], text: String, start: Duration, end: Duration, offset: Duration
    ) -> [LiveTranscript.Part] {
        guard !words.isEmpty else {
            let middle = (start + end) / 2
            let speaker = (self.speaker(at: middle) ?? nearestSpeaker(to: middle))
                .map(TranscriptSpeaker.participant)
            return [
                LiveTranscript.Part(
                    speaker: speaker ?? .system, start: start + offset, text: text, end: end + offset)
            ]
        }
        var turns = Self.turns(words.map { (word: $0, speaker: speaker(at: ($0.start + $0.end) / 2)) })
        if turns.count == 1, turns[0].speaker == nil {
            turns[0].speaker = nearestSpeaker(to: (start + end) / 2)
        }
        Self.alignToSentences(&turns)
        Self.absorbShortTurns(&turns)
        Self.alignToSentences(&turns)
        return turns.map { turn in
            LiveTranscript.Part(
                speaker: turn.speaker.map(TranscriptSpeaker.participant) ?? .system,
                start: turn.words[0].start + offset,
                text: turn.words.map(\.text).joined(), end: (turn.words.last?.end ?? end) + offset)
        }
    }

    private struct Turn {
        var speaker: Int?
        var words: [TranscriptWord]

        var duration: Duration { (words.last?.end ?? .zero) - (words.first?.start ?? .zero) }
    }

    private static func turns(_ labelled: [(word: TranscriptWord, speaker: Int?)]) -> [Turn] {
        let known = labelled.compactMap(\.speaker)
        var current = known.first
        var turns: [Turn] = []
        for (word, speaker) in labelled {
            current = speaker ?? current
            if let last = turns.last, last.speaker == current {
                turns[turns.count - 1].words.append(word)
            } else {
                turns.append(Turn(speaker: current, words: [word]))
            }
        }
        return turns
    }

    /// Folds the shortest blip into its longer neighbour until every turn stands on its own.
    private static func absorbShortTurns(_ turns: inout [Turn]) {
        while turns.count > 1,
            let shortest = turns.indices.min(by: { turns[$0].duration < turns[$1].duration }),
            turns[shortest].duration < shortestTurn
        {
            let before = shortest > 0 ? shortest - 1 : nil
            let after = shortest + 1 < turns.count ? shortest + 1 : nil
            let target: Int
            switch (before, after) {
            case (let before?, let after?):
                target = turns[before].duration >= turns[after].duration ? before : after
            case (let before?, nil): target = before
            case (nil, let after?): target = after
            case (nil, nil): return
            }
            if target < shortest {
                turns[target].words += turns[shortest].words
            } else {
                turns[target].words.insert(contentsOf: turns[shortest].words, at: 0)
            }
            turns.remove(at: shortest)
            if target < shortest, shortest < turns.count, turns[shortest].speaker == turns[target].speaker {
                turns[target].words += turns.remove(at: shortest).words
            } else if target > shortest, shortest > 0, turns[shortest - 1].speaker == turns[shortest].speaker
            {
                turns[shortest - 1].words += turns.remove(at: shortest).words
            }
        }
    }

    /// A recogniser punctuates where the voice changes, so a change mid-sentence is window blur.
    private static func alignToSentences(_ turns: inout [Turn]) {
        for index in turns.indices.dropLast() {
            let (before, after) = (turns[index].words, turns[index + 1].words)
            guard let last = before.last, !endsSentence(last), let first = after.first else { continue }
            let forward = after.dropLast().firstIndex(where: endsSentence)
                .map { (count: $0 + 1, span: after[$0].end - first.start) }
            let backward = before.lastIndex(where: endsSentence)
                .map { (count: before.count - $0 - 1, span: last.end - before[$0 + 1].start) }
            switch (forward, backward) {
            case (let forward?, _) where forward.span <= sentenceReach
                && forward.span <= backward.map({ $0.span }) ?? forward.span:
                turns[index].words += after.prefix(forward.count)
                turns[index + 1].words.removeFirst(forward.count)
            case (_, let backward?) where backward.span <= sentenceReach:
                turns[index + 1].words.insert(contentsOf: before.suffix(backward.count), at: 0)
                turns[index].words.removeLast(backward.count)
            default: continue
            }
        }
    }

    private static func endsSentence(_ word: TranscriptWord) -> Bool {
        word.text.trimmingCharacters(in: .whitespaces).last.map { ".?!…".contains($0) } ?? false
    }
}
