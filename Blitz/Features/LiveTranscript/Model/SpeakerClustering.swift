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
    /// Frames this far below the window's loudest are pauses or breath, not the voice.
    static let speechRange: Float = 20
    static let silence: Float = -65

    private var frames: [VoiceFeatureExtractor.Frame] = []
    private var nextIndex = 0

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
        let loudest = frames.map(\.level).max() ?? Self.silence
        let floor = max(Self.silence, loudest - Self.speechRange)
        let speech = frames.filter { $0.level >= floor }
        guard speech.count >= Self.minimumSpeechFrames else {
            return VoiceWindow(index: nextIndex, voice: nil)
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

    /// Past this a window is a voice not heard before, if the next window agrees; tuned on speech.
    static let newVoice: Float = 0.45
    /// Two voices this close after more listening were one voice all along.
    static let sameVoice: Float = 0.12
    static let maximumVoices = 8
    /// About thirty seconds of frames, so a voice model keeps adapting.
    static let memory: Float = 3_000

    private var voices: [Int: VoiceStats] = [:]
    private var nextVoice = 0
    /// A window that sounded new; one window alone may just straddle a change of speaker.
    private var candidate: VoiceWindow?

    mutating func add(_ window: VoiceWindow) -> [Event] {
        guard let voice = window.voice else {
            return settleCandidate() + [.assigned(window: window.index, speaker: nil)]
        }
        guard let (nearest, distance) = nearest(to: voice) else {
            return [.assigned(window: window.index, speaker: open(voice))]
        }
        if distance < Self.newVoice {
            var events = settleCandidate()
            events.append(.assigned(window: window.index, speaker: join(voice, to: nearest)))
            return events + mergeAlike()
        }
        guard let pending = candidate, let pendingVoice = pending.voice else {
            candidate = window
            return []
        }
        candidate = nil
        guard pendingVoice.distance(to: voice) < Self.newVoice, voices.count < Self.maximumVoices else {
            candidate = window
            return [.assigned(window: pending.index, speaker: nearestVoice(to: pendingVoice))]
        }
        var both = pendingVoice
        both.merge(voice)
        let speaker = open(both)
        return [
            .assigned(window: pending.index, speaker: speaker),
            .assigned(window: window.index, speaker: speaker)
        ]
    }

    mutating func finish() -> [Event] { settleCandidate() }

    private mutating func settleCandidate() -> [Event] {
        guard let pending = candidate, let voice = pending.voice else { return [] }
        candidate = nil
        return [.assigned(window: pending.index, speaker: nearestVoice(to: voice))]
    }

    private func nearest(to voice: VoiceStats) -> (Int, Float)? {
        voices.map { ($0.key, voice.distance(to: $0.value)) }.min { $0.1 < $1.1 }
    }

    private mutating func nearestVoice(to voice: VoiceStats) -> Int {
        guard let (nearest, _) = nearest(to: voice) else { return open(voice) }
        return join(voice, to: nearest)
    }

    private mutating func open(_ voice: VoiceStats) -> Int {
        defer { nextVoice += 1 }
        voices[nextVoice] = voice
        return nextVoice
    }

    private mutating func join(_ voice: VoiceStats, to speaker: Int) -> Int {
        voices[speaker]?.merge(voice)
        voices[speaker]?.cap(at: Self.memory)
        return speaker
    }

    /// The younger voice folds into the older one, whose number the transcript already shows.
    private mutating func mergeAlike() -> [Event] {
        let ids = voices.keys.sorted()
        for (offset, older) in ids.enumerated() {
            for younger in ids.dropFirst(offset + 1) {
                guard let first = voices[older], let second = voices[younger],
                    first.distance(to: second) < Self.sameVoice
                else { continue }
                voices[older]?.merge(second)
                voices[older]?.cap(at: Self.memory)
                voices[younger] = nil
                return [.merged(from: younger, into: older)] + mergeAlike()
            }
        }
        return []
    }
}
