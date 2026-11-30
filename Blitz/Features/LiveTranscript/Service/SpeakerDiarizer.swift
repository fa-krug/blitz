import AVFoundation

/// Tells apart the voices in system audio on this Mac, as a timeline of who spoke when.
@MainActor
final class SpeakerDiarizer {
    /// A final waits this long at most for its windows, in case the audio stopped arriving.
    private static let patience: Duration = .seconds(3)

    private(set) var timeline = SpeakerTimeline()
    /// The second voice turned out to be the first; the transcript relabels what it showed.
    var onMerge: ((_ from: Int, _ into: Int) -> Void)?
    private let captured: AsyncStream<CapturedBuffer>
    nonisolated private let capturedSink: AsyncStream<CapturedBuffer>.Continuation
    private var analysis: Task<Void, Never>?
    private var isFinished = false

    init() {
        (captured, capturedSink) = AsyncStream.makeStream()
    }

    isolated deinit { cancel() }

    /// The voice speaking most recently, for words not yet final.
    var currentSpeaker: TranscriptSpeaker {
        timeline.latestSpeaker.map(TranscriptSpeaker.participant) ?? .system
    }

    /// Start it before the audio does, so its clock begins with the transcriber's first buffer.
    func start() {
        guard analysis == nil, !isFinished else { return }
        let deliver: @Sendable ([SpeakerClusterer.Event]) async -> Void = { [weak self] events in
            await self?.apply(events)
        }
        analysis = Task.detached(priority: .userInitiated) { [captured] in
            await Self.analyze(captured, deliver: deliver)
        }
    }

    /// Safe from any thread, real-time ones included: it copies and hands off.
    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        guard let copy = CapturedBuffer(copying: buffer) else { return }
        capturedSink.yield(copy)
    }

    /// Analyzes what is queued, so every final waiting on its windows can be split.
    func finish() async {
        capturedSink.finish()
        await analysis?.value
        isFinished = true
    }

    func cancel() {
        capturedSink.finish()
        analysis?.cancel()
        analysis = nil
        isFinished = true
    }

    /// Waits until the windows around the result are settled, then splits it by voice.
    func parts(of event: TranscriberEvent, offset: Duration) async -> [LiveTranscript.Part] {
        let deadline = ContinuousClock.now + Self.patience
        while !isFinished, timeline.settledThrough < event.end + VoiceWindow.duration,
            ContinuousClock.now < deadline
        {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
        return timeline.parts(
            of: event.words, text: event.text, start: event.start, end: event.end, offset: offset)
    }

    private func apply(_ events: [SpeakerClusterer.Event]) {
        guard analysis != nil else { return }
        for event in events {
            timeline.apply(event)
            if case .merged(let from, let into) = event { onMerge?(from, into) }
        }
    }

    nonisolated private static func analyze(
        _ captured: AsyncStream<CapturedBuffer>,
        deliver: @escaping @Sendable ([SpeakerClusterer.Event]) async -> Void
    ) async {
        guard var extractor = VoiceFeatureExtractor(),
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: VoiceFeatureExtractor.sampleRate,
                channels: 1, interleaved: false)
        else { return }
        var resampler = AudioResampler(to: format)
        var windows = VoiceWindowBuilder()
        var clusterer = SpeakerClusterer()
        for await item in captured {
            guard !Task.isCancelled else { return }
            guard let converted = resampler.convert(item.buffer),
                let channel = converted.floatChannelData?[0]
            else { continue }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
            let events = windows.append(extractor.append(samples)).flatMap { clusterer.add($0) }
            if !events.isEmpty { await deliver(events) }
        }
        let tail = windows.finish().flatMap { clusterer.add($0) } + clusterer.finish()
        if !tail.isEmpty { await deliver(tail) }
    }
}
