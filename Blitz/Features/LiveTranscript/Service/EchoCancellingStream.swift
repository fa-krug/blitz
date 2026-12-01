import AVFoundation

/// The microphone with the speakers' echo taken out, using the system tap as the reference.
@MainActor
final class EchoCancellingStream {
    /// The tap goes this much early on the clock, so a late arrival still leaves a positive delay.
    nonisolated private static let lead: Duration = .milliseconds(100)

    private enum Input: @unchecked Sendable {
        case near(AVAudioPCMBuffer, arrived: ContinuousClock.Instant)
        case far(AVAudioPCMBuffer, arrived: ContinuousClock.Instant)
    }

    private let input: AsyncStream<Input>
    nonisolated private let inputSink: AsyncStream<Input>.Continuation
    private let onCleaned: @Sendable (AVAudioPCMBuffer) -> Void
    private var processing: Task<Void, Never>?

    /// Called off the main actor with 16 kHz mono buffers, as many samples as the microphone gave.
    init(onCleaned: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        self.onCleaned = onCleaned
        (input, inputSink) = AsyncStream.makeStream()
    }

    isolated deinit { cancel() }

    func start() {
        guard processing == nil else { return }
        processing = Task.detached(priority: .userInitiated) { [input, onCleaned] in
            await Self.process(input, onCleaned: onCleaned)
        }
    }

    /// Safe on a real-time thread: it copies and hands off.
    nonisolated func appendNear(_ buffer: AVAudioPCMBuffer) {
        guard let copy = CapturedBuffer(copying: buffer) else { return }
        inputSink.yield(.near(copy.buffer, arrived: .now))
    }

    nonisolated func appendFar(_ buffer: AVAudioPCMBuffer) {
        guard let copy = CapturedBuffer(copying: buffer) else { return }
        inputSink.yield(.far(copy.buffer, arrived: .now))
    }

    /// Runs what is queued through, so the last words reach the transcriber before it finishes.
    func finish() async {
        inputSink.finish()
        await processing?.value
        processing = nil
    }

    func cancel() {
        inputSink.finish()
        processing?.cancel()
        processing = nil
    }

    nonisolated private static func process(
        _ input: AsyncStream<Input>, onCleaned: @Sendable (AVAudioPCMBuffer) -> Void
    ) async {
        guard var canceller = EchoCanceller(),
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Double(EchoCanceller.sampleRate),
                channels: 1, interleaved: false)
        else { return }
        var nearResampler = AudioResampler(to: format)
        var farResampler = AudioResampler(to: format)
        var nearOrigin: ContinuousClock.Instant?
        var waitingFar: [(samples: [Float], began: ContinuousClock.Instant)] = []
        var farIndex: Int?
        func deliver(_ samples: [Float]) {
            guard !samples.isEmpty, let buffer = Self.buffer(samples, in: format) else { return }
            onCleaned(buffer)
        }
        for await item in input {
            guard !Task.isCancelled else { return }
            switch item {
            case .near(let buffer, let arrived):
                guard let samples = Self.samples(of: buffer, through: &nearResampler) else { continue }
                // A buffer arrives once full, so its first sample was captured a buffer earlier.
                nearOrigin = nearOrigin ?? arrived - Self.duration(of: buffer)
                for far in waitingFar {
                    place(far.samples, began: far.began, origin: nearOrigin, index: &farIndex, in: &canceller)
                }
                waitingFar = []
                deliver(canceller.appendNear(samples))
            case .far(let buffer, let arrived):
                guard let samples = Self.samples(of: buffer, through: &farResampler) else { continue }
                let began = arrived - Self.duration(of: buffer)
                guard nearOrigin != nil else {
                    waitingFar.append((samples, began))
                    continue
                }
                place(samples, began: began, origin: nearOrigin, index: &farIndex, in: &canceller)
            }
        }
        guard !Task.isCancelled else { return }
        deliver(canceller.finish())
    }

    /// The tap's first sample is placed on the microphone's clock by when it was captured.
    nonisolated private static func place(
        _ samples: [Float], began: ContinuousClock.Instant, origin: ContinuousClock.Instant?,
        index: inout Int?, in canceller: inout EchoCanceller
    ) {
        guard let origin else { return }
        let first =
            index
            ?? Int(((began - origin - lead) / .seconds(1)) * Double(EchoCanceller.sampleRate))
        canceller.appendReference(samples, startingAt: first)
        index = first + samples.count
    }

    nonisolated private static func samples(
        of buffer: AVAudioPCMBuffer, through resampler: inout AudioResampler
    ) -> [Float]? {
        guard let converted = resampler.convert(buffer), let channel = converted.floatChannelData?[0]
        else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
    }

    nonisolated private static func duration(of buffer: AVAudioPCMBuffer) -> Duration {
        .seconds(Double(buffer.frameLength) / buffer.format.sampleRate)
    }

    nonisolated private static func buffer(_ samples: [Float], in format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        return buffer
    }
}
