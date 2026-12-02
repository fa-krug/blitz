import Foundation

/// Both captures on the microphone's clock as stereo frames: the microphone left, the tap right.
struct RecordingAligner {
    /// Frames the tap may trail the microphone by before they are written without it.
    let lag: Int
    private var left: [Float] = []
    private var right: [Float] = []
    /// Frames already handed out, which is where `left[0]` and `right[0]` sit on the clock.
    private(set) var written = 0

    init(lag: Int) {
        self.lag = max(0, lag)
    }

    /// The microphone drives the clock, so only it releases frames.
    mutating func appendLeft(_ samples: [Float]) -> (left: [Float], right: [Float]) {
        left.append(contentsOf: samples)
        return take(left.count - lag)
    }

    /// Samples of the tap starting at `index` on the microphone's clock; any already written drop.
    mutating func appendRight(_ samples: [Float], at index: Int) {
        let skipped = max(0, written - index)
        guard skipped < samples.count else { return }
        let offset = index + skipped - written
        let end = offset + samples.count - skipped
        if right.count < end { right.append(contentsOf: repeatElement(0, count: end - right.count)) }
        right.replaceSubrange(offset..<end, with: samples[skipped...])
    }

    /// Everything held, the shorter side padded with silence.
    mutating func finish() -> (left: [Float], right: [Float]) {
        take(max(left.count, right.count))
    }

    private mutating func take(_ count: Int) -> (left: [Float], right: [Float]) {
        guard count > 0 else { return ([], []) }
        if left.count < count { left.append(contentsOf: repeatElement(0, count: count - left.count)) }
        if right.count < count { right.append(contentsOf: repeatElement(0, count: count - right.count)) }
        let taken = (Array(left.prefix(count)), Array(right.prefix(count)))
        left.removeFirst(count)
        right.removeFirst(count)
        written += count
        return taken
    }
}
