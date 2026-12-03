import Foundation

/// Audio placed on the session clock by sample index, read back as silence wherever none landed.
struct ReferenceTrack: Sendable {
    private var samples: [Float] = []
    /// Session index of `samples[0]`; nil until the first audio is placed.
    private(set) var start: Int?

    var end: Int { (start ?? 0) + samples.count }

    /// The first call places the audio; later ones follow on from where it ended.
    mutating func append(_ new: [Float], startingAt index: @autoclosure () -> Int) {
        if start == nil { start = index() }
        samples += new
    }

    func slice(from first: Int, count: Int) -> [Float] {
        guard let start else { return [Float](repeating: 0, count: count) }
        return (first..<first + count).map { index in
            let offset = index - start
            return offset >= 0 && offset < samples.count ? samples[offset] : 0
        }
    }

    /// Nothing before this index will be read again.
    mutating func drop(before index: Int) {
        guard let start, index > start else { return }
        let count = min(index - start, samples.count)
        samples.removeFirst(count)
        self.start = start + count
    }
}

/// The echo path's samples on speakers and raw ones on headphones, on one index sequence.
struct MicrophoneDelivery: Sendable {
    private var raw = ReferenceTrack()
    private var processed = ReferenceTrack()
    private(set) var delivered = 0
    /// Raw audio kept for a switch to headphones: well past the echo path's lag.
    static let rawHistory = 32_000

    mutating func appendRaw(_ samples: [Float]) {
        raw.append(samples, startingAt: 0)
    }

    mutating func appendProcessed(_ samples: [Float]) {
        processed.append(samples, startingAt: 0)
    }

    /// What is ready to hand on from the route's own sequence, from where delivery left off.
    mutating func next(onHeadphones: Bool) -> [Float] {
        let source = onHeadphones ? raw : processed
        guard source.end > delivered else { return [] }
        let out = source.slice(from: delivered, count: source.end - delivered)
        delivered = source.end
        raw.drop(before: max(0, delivered - Self.rawHistory))
        processed.drop(before: delivered)
        return out
    }
}
