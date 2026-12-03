import AVFoundation
import Synchronization

/// The microphone less the speakers' echo: Blitz's filter, then the echo model when downloaded.
@MainActor
final class EchoCancellingStream {
    /// The tap goes this much early on the clock, so a late arrival still leaves a positive delay.
    nonisolated private static let lead: Duration = .milliseconds(100)

    private enum Input: @unchecked Sendable {
        case near(AVAudioPCMBuffer, arrived: ContinuousClock.Instant)
        case far(AVAudioPCMBuffer, arrived: ContinuousClock.Instant)
    }

    typealias RemoveEcho =
        @Sendable (_ microphone: [Float], _ speakers: [Float], _ resets: Bool)
        async throws -> [Float]

    private let input: AsyncStream<Input>
    nonisolated private let inputSink: AsyncStream<Input>.Continuation
    private let onCleaned: @Sendable (AVAudioPCMBuffer) -> Void
    private let removeEcho: RemoveEcho?
    /// Read by the processing task between buffers, set from the main actor as the route changes.
    private final class Flag: Sendable {
        let value = Atomic(false)
    }

    nonisolated private let headphones = Flag()
    private var processing: Task<Void, Never>?

    /// Called off the main actor with 16 kHz mono buffers, as many samples as the microphone gave.
    init(removeEcho: RemoveEcho? = nil, onCleaned: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        self.removeEcho = removeEcho
        self.onCleaned = onCleaned
        (input, inputSink) = AsyncStream.makeStream()
    }

    isolated deinit { cancel() }

    func start() {
        guard processing == nil else { return }
        processing = Task.detached(priority: .userInitiated) { [input, onCleaned, removeEcho, headphones] in
            await Self.process(
                input, removeEcho: removeEcho,
                onHeadphones: { headphones.value.load(ordering: .relaxed) },
                onCleaned: onCleaned)
        }
    }

    /// Headphones keep the call out of the microphone, which then goes on untouched.
    nonisolated func setHeadphones(_ on: Bool) {
        headphones.value.store(on, ordering: .relaxed)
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

    /// A call that fails ends the model's part for the session; the filter's output goes on alone.
    private struct EchoStage {
        let remove: RemoveEcho?
        private var speakers = ReferenceTrack()
        private var pending: [Float] = []
        private var pendingStart = 0
        private var resets = true
        private var failed = false

        init(remove: RemoveEcho?) { self.remove = remove }

        /// Kept only for the model, which reads it a call at a time.
        mutating func place(_ samples: [Float], startingAt index: Int) {
            guard remove != nil, !failed else { return }
            speakers.append(samples, startingAt: index)
        }

        mutating func append(_ samples: [Float], onHeadphones: Bool) async -> [Float] {
            guard let remove, !failed else {
                defer { pending = [] }
                return pending + samples
            }
            pending += samples
            var out: [Float] = []
            while pending.count >= Self.call {
                out += await run(Array(pending.prefix(Self.call)), remove, onHeadphones: onHeadphones)
                pending.removeFirst(Self.call)
                pendingStart += Self.call
                speakers.drop(before: pendingStart - Self.reach)
            }
            return out
        }

        mutating func finish() async -> [Float] {
            guard let remove, !failed, !pending.isEmpty else { return pending }
            let count = pending.count
            let padded = pending + [Float](repeating: 0, count: Self.call - count)
            let out = await run(padded, remove, onHeadphones: false)
            pending = []
            return Array(out.prefix(count))
        }

        private mutating func run(
            _ microphone: [Float], _ remove: RemoveEcho, onHeadphones: Bool
        ) async -> [Float] {
            guard !onHeadphones, !failed else {
                resets = true
                return microphone
            }
            let reference = speakers.slice(from: pendingStart, count: microphone.count)
            do {
                let cleaned = try await remove(microphone, reference, resets)
                resets = false
                return cleaned
            } catch {
                failed = true
                return microphone
            }
        }

        static let call = 4_096
        /// The model finds the echo up to about a second behind what was played.
        static let reach = 16_000
    }

    nonisolated private static func process(
        _ input: AsyncStream<Input>, removeEcho: RemoveEcho?, onHeadphones: @Sendable () -> Bool,
        onCleaned: @Sendable (AVAudioPCMBuffer) -> Void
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
        var stage = EchoStage(remove: removeEcho)
        var delivery = MicrophoneDelivery()
        func deliver() {
            let samples = delivery.next(onHeadphones: onHeadphones())
            guard !samples.isEmpty, let buffer = Self.buffer(samples, in: format) else { return }
            onCleaned(buffer)
        }
        func placeFar(_ samples: [Float], began: ContinuousClock.Instant) {
            guard let nearOrigin else { return }
            let first =
                farIndex
                ?? Int(((began - nearOrigin - lead) / .seconds(1)) * Double(EchoCanceller.sampleRate))
            canceller.appendReference(samples, startingAt: first)
            stage.place(samples, startingAt: first)
            farIndex = first + samples.count
        }
        for await item in input {
            guard !Task.isCancelled else { return }
            switch item {
            case .near(let buffer, let arrived):
                guard let samples = nearResampler.samples(of: buffer) else { continue }
                // A buffer arrives once full, so its first sample was captured a buffer earlier.
                nearOrigin = nearOrigin ?? arrived - Self.duration(of: buffer)
                for far in waitingFar { placeFar(far.samples, began: far.began) }
                waitingFar = []
                delivery.appendRaw(samples)
                let filtered = canceller.appendNear(samples)
                delivery.appendProcessed(await stage.append(filtered, onHeadphones: onHeadphones()))
                deliver()
            case .far(let buffer, let arrived):
                guard let samples = farResampler.samples(of: buffer) else { continue }
                let began = arrived - Self.duration(of: buffer)
                guard nearOrigin != nil else {
                    waitingFar.append((samples, began))
                    continue
                }
                placeFar(samples, began: began)
            }
        }
        guard !Task.isCancelled else { return }
        let filtered = canceller.finish()
        delivery.appendProcessed(await stage.append(filtered, onHeadphones: onHeadphones()))
        delivery.appendProcessed(await stage.finish())
        deliver()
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
