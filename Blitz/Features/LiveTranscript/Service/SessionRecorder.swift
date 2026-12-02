import AVFoundation

/// The session's audio in a temporary lossless file: the microphone as captured left, the tap right.
@MainActor
final class SessionRecorder {
    nonisolated private static let sampleRate = 16_000
    /// How long the microphone's audio waits for the tap's before it is written without it.
    nonisolated private static let lag = sampleRate / 2

    private enum Input: @unchecked Sendable {
        case near(AVAudioPCMBuffer, arrived: ContinuousClock.Instant)
        case far(AVAudioPCMBuffer, arrived: ContinuousClock.Instant)
    }

    let url: URL
    private let input: AsyncStream<Input>
    nonisolated private let inputSink: AsyncStream<Input>.Continuation
    private var writing: Task<Bool, Never>?

    /// Keyed by bundle id, since a Dev build and an installed one share the user's temp folder.
    nonisolated static var folder: URL {
        URL.temporaryDirectory.appending(
            path: "\(Bundle.main.bundleIdentifier ?? "de.fa-krug.blitz").live-transcript",
            directoryHint: .isDirectory)
    }

    /// Every recording a session left, a crashed one's included.
    nonisolated static func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }

    init() {
        url = Self.folder.appending(path: "\(UUID().uuidString).m4a", directoryHint: .notDirectory)
        (input, inputSink) = AsyncStream.makeStream()
    }

    isolated deinit { cancel() }

    func start() {
        guard writing == nil else { return }
        writing = Task.detached(priority: .utility) { [input, url] in
            await Self.write(input, to: url)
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

    /// Writes what is queued and closes the file; false when there is no recording to offer.
    func finish() async -> Bool {
        inputSink.finish()
        let written = await writing?.value ?? false
        writing = nil
        return written
    }

    func cancel() {
        inputSink.finish()
        writing?.cancel()
        writing = nil
    }

    nonisolated private static func write(_ input: AsyncStream<Input>, to url: URL) async -> Bool {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2, AVEncoderBitDepthHintKey: 16
        ]
        guard
            let mono = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1,
                interleaved: false),
            let stereo = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 2,
                interleaved: false),
            (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true))
                != nil,
            let file = try? AVAudioFile(
                forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32,
                interleaved: false)
        else { return false }
        var aligner = RecordingAligner(lag: lag)
        var nearResampler = AudioResampler(to: mono)
        var farResampler = AudioResampler(to: mono)
        var nearOrigin: ContinuousClock.Instant?
        var waitingFar: [(samples: [Float], began: ContinuousClock.Instant)] = []
        var farIndex: Int?
        var failed = false
        func place(_ samples: [Float], began: ContinuousClock.Instant, origin: ContinuousClock.Instant) {
            let first = farIndex ?? Int(((began - origin) / .seconds(1)) * Double(sampleRate))
            aligner.appendRight(samples, at: first)
            farIndex = first + samples.count
        }
        func save(_ frames: (left: [Float], right: [Float])) {
            guard !failed, !frames.left.isEmpty,
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: stereo, frameCapacity: AVAudioFrameCount(frames.left.count)),
                let channels = buffer.floatChannelData
            else { return }
            buffer.frameLength = AVAudioFrameCount(frames.left.count)
            frames.left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress!, count: $0.count) }
            frames.right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress!, count: $0.count) }
            do { try file.write(from: buffer) } catch { failed = true }
        }
        for await item in input {
            guard !Task.isCancelled else { break }
            switch item {
            case .near(let buffer, let arrived):
                guard let samples = Self.samples(of: buffer, through: &nearResampler) else { continue }
                // A buffer arrives once full, so its first sample was captured a buffer earlier.
                let origin = nearOrigin ?? arrived - Self.duration(of: buffer)
                nearOrigin = origin
                for far in waitingFar { place(far.samples, began: far.began, origin: origin) }
                waitingFar = []
                save(aligner.appendLeft(samples))
            case .far(let buffer, let arrived):
                guard let samples = Self.samples(of: buffer, through: &farResampler) else { continue }
                let began = arrived - Self.duration(of: buffer)
                guard let nearOrigin else {
                    waitingFar.append((samples, began))
                    continue
                }
                place(samples, began: began, origin: nearOrigin)
            }
        }
        if !Task.isCancelled { save(aligner.finish()) }
        file.close()
        return !failed && !Task.isCancelled && aligner.written > 0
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
}
