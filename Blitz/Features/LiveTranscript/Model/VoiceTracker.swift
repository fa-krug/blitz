import Foundation

/// A voice embedding's arithmetic: unit vectors compared by cosine distance.
enum VoiceEmbedding {
    /// 0 for one direction, 1 for unrelated, 2 for opposite; both must be unit length.
    static func distance(_ first: [Float], _ second: [Float]) -> Float {
        guard first.count == second.count, !first.isEmpty else { return 2 }
        var dot: Float = 0
        for index in first.indices { dot += first[index] * second[index] }
        return 1 - dot
    }

    static func normalized(_ vector: [Float]) -> [Float]? {
        let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length.isFinite, length > 0 else { return nil }
        return vector.map { $0 / length }
    }

    /// A weighted sum of unit vectors, which describes a voice better the more it has heard.
    struct Centroid: Sendable, Equatable {
        private(set) var sum: [Float]
        private(set) var seconds: Float

        init(_ embedding: [Float], seconds: Float) {
            sum = embedding.map { $0 * seconds }
            self.seconds = seconds
        }

        var direction: [Float] { normalized(sum) ?? sum }

        mutating func add(_ embedding: [Float], seconds: Float) {
            guard embedding.count == sum.count else { return }
            for index in sum.indices { sum[index] += embedding[index] * seconds }
            self.seconds += seconds
        }

        mutating func add(_ other: Centroid) {
            guard other.sum.count == sum.count else { return }
            for index in sum.indices { sum[index] += other.sum[index] }
            seconds += other.seconds
        }

        /// Scales the history down, so a long talk still follows the voice's own drift.
        mutating func cap(at limit: Float) {
            guard seconds > limit else { return }
            let scale = limit / seconds
            sum = sum.map { $0 * scale }
            seconds = limit
        }
    }
}

/// One window of the voice model's answer: up to three voices, each with its clean frames.
struct VoiceAnalysis: Sendable {
    struct Voice: Sendable {
        let frames: [Bool]
        let embedding: [Float]?

        var cleanFrames: Int { frames.lazy.filter { $0 }.count }
    }

    /// Where the window starts on the diarizer's clock.
    let start: Duration
    /// How much audio it held, ten seconds once the recording is that long.
    let length: Duration
    let voices: [Voice]

    /// pyannote's segmentation frames: 62 ms wide, every 16.875 ms.
    static let frameStep: Duration = .microseconds(16_875)
    static let frameWidth: Duration = .microseconds(61_938)
    static let window: Duration = .seconds(10)
    /// How often a window is read; each stretch of audio is seen in four windows.
    static let step: Duration = .milliseconds(2_500)

    func frameCenter(_ frame: Int) -> Duration {
        start + Self.frameStep * frame + Self.frameWidth / 2
    }
}

/// The voice model's voices across overlapping windows, onto the cepstral path's half-second cells.
struct VoiceTracker {
    /// pyannote 3.1's own threshold: a window this close to a voice is that voice.
    static let sameVoice: Float = 0.7045
    /// Only a window this close teaches a voice, so a stranger's moment never drags it away.
    static let learning: Float = 0.5
    /// And only one this much nearer it than any other: a blend of two people teaches neither.
    static let learningMargin: Float = 0.2
    /// Voices this close were one heard twice; two people through a call's codec sat 0.45 apart.
    static let merging: Float = 0.35
    /// Speech shorter than this is too little to tell a voice by.
    static let matchSeconds: Float = 0.4
    static let learnSeconds: Float = 2
    /// A new voice needs this much clean speech of its own in one window.
    static let openSeconds: Float = 2
    /// About a minute of speech, so a voice model keeps adapting.
    static let memory: Float = 60
    /// A voice that said less than this by a minute after it opened was another's odd moment.
    static let minorSeconds: Float = 6
    static let minorAge: Duration = .seconds(60)
    /// A cell needs this many clean frames, a tenth of a second, to name its voice.
    static let cellFrames = 6

    struct Voice: Sendable {
        var centroid: VoiceEmbedding.Centroid
        let opened: Duration
        /// Seconds it spoke alone, each counted once though four windows see it.
        var heard: Float = 0
    }

    let maximumVoices: Int
    private(set) var voices: [Int: Voice] = [:]
    private var nextVoice = 0
    private var latest: Duration = .zero

    init(maximumVoices: Int = SpeakerClusterer.voiceLimit) {
        self.maximumVoices = max(1, maximumVoices)
    }

    /// A later window that sees a cell with more context decides it again; its first second waits.
    mutating func add(_ analysis: VoiceAnalysis) -> [SpeakerClusterer.Event] {
        let counted = latest
        latest = max(latest, analysis.start + analysis.length)
        let speakers = assign(analysis)
        count(analysis, speakers: speakers, after: counted)
        var events = cells(of: analysis, speakers: speakers)
        events += mergeAlike()
        events += foldMinor(at: latest)
        return events
    }

    /// At the end every voice that said little folds, however recently it opened.
    mutating func finish() -> [SpeakerClusterer.Event] {
        mergeAlike() + foldMinor(at: nil)
    }

    /// How each voice sounds, weighted by how long it spoke, for matching remembered voices.
    var centroids: [Int: VoiceEmbedding.Centroid] {
        voices.mapValues { VoiceEmbedding.Centroid($0.centroid.direction, seconds: $0.heard) }
    }

    private struct Match {
        let local: Int
        let voice: Int
        let distance: Float
    }

    /// One local voice per tracked voice, the closest pairs first.
    private mutating func assign(_ analysis: VoiceAnalysis) -> [Int: Int] {
        let usable = analysis.voices.indices.compactMap { index -> (Int, [Float], Float)? in
            let voice = analysis.voices[index]
            let seconds = Self.seconds(voice.cleanFrames)
            guard seconds >= Self.matchSeconds, let embedding = voice.embedding else { return nil }
            return (index, embedding, seconds)
        }
        var pairs: [Match] = []
        for (local, embedding, _) in usable {
            for (id, voice) in voices {
                pairs.append(
                    Match(
                        local: local, voice: id,
                        distance: VoiceEmbedding.distance(embedding, voice.centroid.direction)))
            }
        }
        pairs.sort { $0.distance == $1.distance ? $0.voice < $1.voice : $0.distance < $1.distance }
        var assigned: [Int: Int] = [:]
        var taken: Set<Int> = []
        for pair in pairs where pair.distance < Self.sameVoice {
            guard assigned[pair.local] == nil, !taken.contains(pair.voice) else { continue }
            assigned[pair.local] = pair.voice
            taken.insert(pair.voice)
        }
        for (local, embedding, seconds) in usable {
            if let voice = assigned[local] {
                let distance = VoiceEmbedding.distance(embedding, voices[voice]?.centroid.direction ?? [])
                let rival = voices.filter { $0.key != voice }
                    .map { VoiceEmbedding.distance(embedding, $0.value.centroid.direction) }.min() ?? 2
                if seconds >= Self.learnSeconds, distance < Self.learning,
                    rival - distance >= Self.learningMargin
                {
                    learn(embedding, seconds, voice)
                }
            } else if seconds >= Self.openSeconds {
                if voices.count < maximumVoices {
                    assigned[local] = open(embedding, seconds: seconds, at: analysis.start)
                } else if let nearest = nearest(to: embedding, excluding: taken) {
                    // The meeting has no one else to be, so the nearest is the best guess.
                    assigned[local] = nearest
                    taken.insert(nearest)
                }
            }
        }
        return assigned
    }

    /// Only the audio no earlier window reached, so a voice's speech is not counted four times.
    private mutating func count(_ analysis: VoiceAnalysis, speakers: [Int: Int], after counted: Duration) {
        let end = analysis.start + analysis.length
        for (local, voice) in analysis.voices.enumerated() {
            guard let speaker = speakers[local] else { continue }
            let fresh = voice.frames.indices.filter { frame in
                let center = analysis.frameCenter(frame)
                return voice.frames[frame] && center >= counted && center < end
            }
            voices[speaker]?.heard += Self.seconds(fresh.count)
        }
    }

    private func cells(of analysis: VoiceAnalysis, speakers: [Int: Int]) -> [SpeakerClusterer.Event] {
        let trusted = analysis.start == .zero ? Duration.zero : .seconds(1)
        let first = VoiceWindow.index(nearest: analysis.start + trusted)
        let last = VoiceWindow.index(nearest: analysis.start + analysis.length) - 1
        guard first <= last else { return [] }
        var counts: [Int: [Int: Int]] = [:]
        for (local, voice) in analysis.voices.enumerated() {
            for (frame, clean) in voice.frames.enumerated() where clean {
                let center = analysis.frameCenter(frame)
                guard center < analysis.start + analysis.length else { break }
                let cell = VoiceWindow.index(nearest: center)
                guard (first...last).contains(cell) else { continue }
                counts[cell, default: [:]][local, default: 0] += 1
            }
        }
        return (first...last).map { cell in
            let best = counts[cell]?.filter { $0.value >= Self.cellFrames }
                .max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
            return .assigned(window: cell, speaker: best.flatMap { speakers[$0.key] })
        }
    }

    private mutating func open(_ embedding: [Float], seconds: Float, at time: Duration) -> Int {
        defer { nextVoice += 1 }
        voices[nextVoice] = Voice(
            centroid: VoiceEmbedding.Centroid(embedding, seconds: seconds), opened: time)
        return nextVoice
    }

    private mutating func learn(_ embedding: [Float], _ seconds: Float, _ voice: Int) {
        voices[voice]?.centroid.add(embedding, seconds: seconds)
        voices[voice]?.centroid.cap(at: Self.memory)
    }

    private func nearest(to embedding: [Float], excluding excluded: Set<Int> = []) -> Int? {
        voices.filter { !excluded.contains($0.key) }
            .min {
                let (a, b) = (
                    VoiceEmbedding.distance(embedding, $0.value.centroid.direction),
                    VoiceEmbedding.distance(embedding, $1.value.centroid.direction)
                )
                return a == b ? $0.key < $1.key : a < b
            }?.key
    }

    private mutating func fold(_ younger: Int, into older: Int) -> SpeakerClusterer.Event {
        if let folded = voices.removeValue(forKey: younger) {
            voices[older]?.centroid.add(folded.centroid)
            voices[older]?.centroid.cap(at: Self.memory)
            voices[older]?.heard += folded.heard
        }
        return .merged(from: younger, into: older)
    }

    private mutating func mergeAlike() -> [SpeakerClusterer.Event] {
        var events: [SpeakerClusterer.Event] = []
        while let (older, younger) = closestPair(below: Self.merging) {
            events.append(fold(younger, into: older))
        }
        return events
    }

    /// Centroid linkage: the closest two first, as pyannote's agglomerative step joins them.
    private func closestPair(below threshold: Float) -> (Int, Int)? {
        let ids = voices.keys.sorted()
        var best: (Int, Int, Float)?
        for (offset, older) in ids.enumerated() {
            for younger in ids.dropFirst(offset + 1) {
                guard let first = voices[older], let second = voices[younger] else { continue }
                let distance = VoiceEmbedding.distance(
                    first.centroid.direction, second.centroid.direction)
                if distance < threshold, distance < best?.2 ?? .infinity {
                    best = (older, younger, distance)
                }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    private mutating func foldMinor(at now: Duration?) -> [SpeakerClusterer.Event] {
        let minor = voices.filter { _, voice in
            let isOld = now.map { $0 - voice.opened >= Self.minorAge } ?? true
            return isOld && voice.heard < Self.minorSeconds
        }
        var events: [SpeakerClusterer.Event] = []
        for id in minor.keys.sorted() {
            guard let voice = voices[id], voices.count > 1,
                let nearest = nearest(to: voice.centroid.direction, excluding: [id])
            else { continue }
            events.append(id < nearest ? fold(nearest, into: id) : fold(id, into: nearest))
        }
        return events
    }

    private static func seconds(_ frames: Int) -> Float {
        Float(frames) * Float(VoiceAnalysis.frameStep / .seconds(1))
    }
}

extension VoiceWindow {
    /// The window whose centre is nearest the time, on the half-second grid both paths share.
    static func index(nearest time: Duration) -> Int {
        Int(((time - duration / 2) / stride).rounded())
    }
}
