import Foundation

/// A diagonal Gaussian over cepstral frames: a voice, as far as these features can tell.
struct VoiceStats: Sendable, Equatable {
    private(set) var count: Float = 0
    private var sums: [Float]
    private var squares: [Float]

    init(dimensions: Int = VoiceFeatureExtractor.coefficientCount) {
        sums = Array(repeating: 0, count: dimensions)
        squares = Array(repeating: 0, count: dimensions)
    }

    init(_ frames: [VoiceFeatureExtractor.Frame]) {
        self.init()
        for frame in frames { add(frame.coefficients) }
    }

    mutating func add(_ coefficients: [Float]) {
        count += 1
        for index in sums.indices {
            sums[index] += coefficients[index]
            squares[index] += coefficients[index] * coefficients[index]
        }
    }

    mutating func merge(_ other: VoiceStats) {
        count += other.count
        for index in sums.indices {
            sums[index] += other.sums[index]
            squares[index] += other.squares[index]
        }
    }

    /// Scales the history down, so a long-running voice still follows its own drift.
    mutating func cap(at limit: Float) {
        guard count > limit else { return }
        let scale = limit / count
        count = limit
        for index in sums.indices {
            sums[index] *= scale
            squares[index] *= scale
        }
    }

    /// Symmetric KL divergence per dimension; near zero for one voice, growing with the difference.
    func distance(to other: VoiceStats) -> Float {
        guard count > 0, other.count > 0 else { return .infinity }
        var total: Float = 0
        for index in sums.indices {
            total += Self.divergence(moments(index), other.moments(index))
        }
        return total / Float(2 * sums.count)
    }

    private func moments(_ index: Int) -> (mean: Float, variance: Float) {
        let mean = sums[index] / count
        return (mean, max(squares[index] / count - mean * mean, Self.varianceFloor))
    }

    private static func divergence(
        _ first: (mean: Float, variance: Float), _ second: (mean: Float, variance: Float)
    ) -> Float {
        let difference = first.mean - second.mean
        return first.variance / second.variance + second.variance / first.variance - 2
            + difference * difference * (1 / first.variance + 1 / second.variance)
    }

    private static let varianceFloor: Float = 0.01
}

/// 1.5 s of frames every 0.5 s; a window with too little speech carries no voice.
struct VoiceWindow: Sendable {
    let index: Int
    let voice: VoiceStats?
    /// A reply like "Ja": enough to place among known voices, too little to learn from.
    let isBrief: Bool

    init(index: Int, voice: VoiceStats?, isBrief: Bool = false) {
        self.index = index
        self.voice = voice
        self.isBrief = isBrief
    }

    static let frames = 150
    static let step = 50
    static let duration: Duration = VoiceFeatureExtractor.frameDuration * frames
    static let stride: Duration = VoiceFeatureExtractor.frameDuration * step

    var center: Duration { Self.stride * index + Self.duration / 2 }
    var end: Duration { Self.stride * index + Self.duration }
}

struct VoiceWindowBuilder {
    /// Half a second of speech is the least that says anything about a voice.
    static let minimumSpeechFrames = 50
    /// A short reply still names who said it, as long as the voice is one already heard.
    static let briefSpeechFrames = 20
    /// Frames this far below the window's loudest are pauses or breath, not the voice.
    static let speechRange: Float = 20
    static let silence: Float = -65
    /// Speech stands this far above the noise floor; a call's comfort noise and room tone do not.
    static let aboveNoise: Float = 12
    /// The floor is the quietest stretch of about the last ten seconds, which holds a pause.
    static let floorWindows = 20

    private var frames: [VoiceFeatureExtractor.Frame] = []
    private var nextIndex = 0
    private var recentFloors: [Float] = []

    mutating func append(_ new: [VoiceFeatureExtractor.Frame]) -> [VoiceWindow] {
        frames += new
        var windows: [VoiceWindow] = []
        while frames.count >= VoiceWindow.frames {
            windows.append(window(frames.prefix(VoiceWindow.frames)))
            frames.removeFirst(VoiceWindow.step)
        }
        return windows
    }

    /// The last words may sit in a tail shorter than a window.
    mutating func finish() -> [VoiceWindow] {
        defer { frames = [] }
        guard frames.count > VoiceWindow.frames - VoiceWindow.step else { return [] }
        return [window(frames[...])]
    }

    private mutating func window(_ frames: ArraySlice<VoiceFeatureExtractor.Frame>) -> VoiceWindow {
        defer { nextIndex += 1 }
        let levels = frames.map(\.level).sorted()
        let loudest = levels.last ?? Self.silence
        recentFloors.append(levels.isEmpty ? Self.silence : levels[levels.count / 10])
        if recentFloors.count > Self.floorWindows { recentFloors.removeFirst() }
        let noise = recentFloors.min() ?? Self.silence
        let floor = max(Self.silence, loudest - Self.speechRange, noise + Self.aboveNoise)
        let speech = frames.filter { $0.level >= floor }
        guard speech.count >= Self.briefSpeechFrames else {
            return VoiceWindow(index: nextIndex, voice: nil)
        }
        guard speech.count >= Self.minimumSpeechFrames else {
            return VoiceWindow(index: nextIndex, voice: VoiceStats(Array(speech)), isBrief: true)
        }
        return VoiceWindow(index: nextIndex, voice: VoiceStats(Array(speech)))
    }
}

/// Online clustering of windows into voices, numbered from 0 in the order they are first heard.
struct SpeakerClusterer {
    enum Event: Sendable, Equatable {
        /// Nil when the window holds no speech.
        case assigned(window: Int, speaker: Int?)
        case merged(from: Int, into: Int)
    }

    /// Past this a window is a voice not heard before, if the next windows agree; tuned on speech.
    static let newVoice: Float = 0.45
    /// Two voices this close after more listening were one voice all along.
    static let sameVoice: Float = 0.16
    /// Windows that must agree before a new voice opens: 2.5 s, longer than a turn's ragged start.
    static let confirmingWindows = 3
    /// A voice still this small this long after it opened was one voice's odd moment.
    static let minorWindows = 12
    static let minorAge = 90
    static let voiceLimit = 8
    /// Fewer when the meeting says how many others are on the call.
    let maximumVoices: Int
    /// About thirty seconds of frames, so a voice model keeps adapting.
    static let memory: Float = 3_000

    private struct Voice {
        /// The recent voice, which windows are compared with.
        var stats: VoiceStats
        /// Everything it said, which voices are compared with; a recent model drifts with the talk.
        var whole: VoiceStats
        let opened: Int
        var windows: Int
    }

    private var voices: [Int: Voice] = [:]
    private var nextVoice = 0

    init(maximumVoices: Int = SpeakerClusterer.voiceLimit) {
        self.maximumVoices = max(1, maximumVoices)
    }
    /// Windows that sounded new, waiting for enough of them to agree.
    private var candidates: [VoiceWindow] = []

    mutating func add(_ window: VoiceWindow) -> [Event] {
        guard let voice = window.voice else {
            return settleCandidates() + [.assigned(window: window.index, speaker: nil)]
        }
        if window.isBrief {
            let speaker = nearest(to: voice)?.0
            return settleCandidates() + [.assigned(window: window.index, speaker: speaker)]
        }
        if let (nearest, distance) = nearest(to: voice), distance < Self.newVoice {
            var events = settleCandidates()
            events.append(.assigned(window: window.index, speaker: join(voice, to: nearest)))
            return events + mergeAlike() + foldMinor(at: window.index)
        }
        var events: [Event] = []
        if let pending = pooled(candidates), pending.distance(to: voice) >= Self.newVoice {
            events = settleCandidates()
        }
        candidates.append(window)
        guard candidates.count >= Self.confirmingWindows, voices.count < maximumVoices,
            let stats = pooled(candidates)
        else { return events + (voices.count < maximumVoices ? [] : settleCandidates()) }
        let speaker = open(stats, at: candidates[0].index, windows: candidates.count)
        events += candidates.map { .assigned(window: $0.index, speaker: speaker) }
        candidates = []
        return events
    }

    /// At the end even a young voice that never grew is folded away; nothing more will come.
    mutating func finish() -> [Event] { settleCandidates() + mergeAlike() + foldMinor(at: nil) }

    /// Before any voice has opened, too few agreeing windows say nothing about who spoke.
    private mutating func settleCandidates() -> [Event] {
        defer { candidates = [] }
        return candidates.compactMap { window in
            guard let voice = window.voice else { return nil }
            let speaker = voices.isEmpty ? nil : nearestVoice(to: voice)
            return .assigned(window: window.index, speaker: speaker)
        }
    }

    private func pooled(_ windows: [VoiceWindow]) -> VoiceStats? {
        let stats = windows.compactMap(\.voice)
        guard var pooled = stats.first else { return nil }
        for more in stats.dropFirst() { pooled.merge(more) }
        return pooled
    }

    private func nearest(to voice: VoiceStats, excluding excluded: Int? = nil) -> (Int, Float)? {
        voices.filter { $0.key != excluded }.map { ($0.key, voice.distance(to: $0.value.stats)) }
            .min { $0.1 < $1.1 }
    }

    private mutating func nearestVoice(to voice: VoiceStats) -> Int? {
        guard let (nearest, _) = nearest(to: voice) else { return nil }
        return join(voice, to: nearest)
    }

    private mutating func open(_ stats: VoiceStats, at window: Int, windows: Int) -> Int {
        defer { nextVoice += 1 }
        voices[nextVoice] = Voice(stats: stats, whole: stats, opened: window, windows: windows)
        return nextVoice
    }

    private mutating func join(_ voice: VoiceStats, to speaker: Int) -> Int {
        voices[speaker]?.whole.merge(voice)
        voices[speaker]?.stats.merge(voice)
        voices[speaker]?.stats.cap(at: Self.memory)
        voices[speaker]?.windows += 1
        return speaker
    }

    private mutating func fold(_ younger: Int, into older: Int) -> Event {
        if let folded = voices.removeValue(forKey: younger) {
            voices[older]?.whole.merge(folded.whole)
            voices[older]?.stats.merge(folded.stats)
            voices[older]?.stats.cap(at: Self.memory)
            voices[older]?.windows += folded.windows
        }
        return .merged(from: younger, into: older)
    }

    /// The younger voice folds into the older one, whose number the transcript already shows.
    private mutating func mergeAlike() -> [Event] {
        let ids = voices.keys.sorted()
        for (offset, older) in ids.enumerated() {
            for younger in ids.dropFirst(offset + 1) {
                guard let first = voices[older], let second = voices[younger],
                    first.whole.distance(to: second.whole) < Self.sameVoice
                else { continue }
                return [fold(younger, into: older)] + mergeAlike()
            }
        }
        return []
    }

    /// A voice that never grew is folded into the nearest, so a one-on-one call stays two people.
    private mutating func foldMinor(at window: Int?) -> [Event] {
        let minor = voices.filter { _, voice in
            let isOld = window.map { $0 - voice.opened >= Self.minorAge } ?? true
            return isOld && voice.windows < Self.minorWindows
        }
        return minor.keys.sorted().compactMap { id in
            guard let stats = voices[id]?.stats, let (nearest, _) = nearest(to: stats, excluding: id)
            else { return nil }
            return id < nearest ? fold(nearest, into: id) : fold(id, into: nearest)
        }
    }
}
