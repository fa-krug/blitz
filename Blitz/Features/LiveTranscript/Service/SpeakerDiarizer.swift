import AVFoundation

/// Tells apart the voices in system audio on this Mac, as a timeline of who spoke when.
@MainActor
final class SpeakerDiarizer {
    /// The voice model's windows land later than the cepstral path's, so a final waits longer.
    private var patience: Duration { voiceModel == nil ? .seconds(3) : .seconds(5) }

    private(set) var timeline = SpeakerTimeline()
    /// The second voice turned out to be the first; the transcript relabels what it showed.
    var onMerge: ((_ from: Int, _ into: Int) -> Void)?
    /// How each voice sounds so far, from the voice model, as it learns.
    var onVoices: (([Int: VoiceEmbedding.Centroid]) -> Void)?
    private let captured: AsyncStream<CapturedBuffer>
    nonisolated private let capturedSink: AsyncStream<CapturedBuffer>.Continuation
    private let maximumVoices: Int
    /// Nil keeps the cepstral path, which needs no download.
    private let voiceModel: SpeechModelManager?
    private var analysis: Task<Void, Never>?
    private var isFinished = false

    init(maximumVoices: Int = SpeakerClusterer.voiceLimit, voiceModel: SpeechModelManager? = nil) {
        self.maximumVoices = maximumVoices
        self.voiceModel = voiceModel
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
        let deliver: @Sendable (Delivery) async -> Void = { [weak self] delivery in
            await self?.apply(delivery)
        }
        let (captured, maximumVoices) = (captured, maximumVoices)
        if let voiceModel {
            let analyze: @Sendable ([Float]) async throws -> [SpeechModelWire.Voice] = { samples in
                try await voiceModel.voices(in: samples)
            }
            analysis = Task.detached(priority: .userInitiated) {
                await Self.track(
                    captured, maximumVoices: maximumVoices, analyze: analyze, deliver: deliver)
            }
        } else {
            analysis = Task.detached(priority: .userInitiated) {
                await Self.analyze(captured, maximumVoices: maximumVoices, deliver: deliver)
            }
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
        let deadline = ContinuousClock.now + patience
        while !isFinished, timeline.settledThrough < event.end + VoiceWindow.duration,
            ContinuousClock.now < deadline
        {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
        return timeline.parts(
            of: event.words, text: event.text, start: event.start, end: event.end, offset: offset)
    }

    private struct Delivery: Sendable {
        var events: [SpeakerClusterer.Event]
        var voices: [Int: VoiceEmbedding.Centroid]?
    }

    private func apply(_ delivery: Delivery) {
        guard analysis != nil else { return }
        for event in delivery.events {
            timeline.apply(event)
            if case .merged(let from, let into) = event { onMerge?(from, into) }
        }
        if let voices = delivery.voices { onVoices?(voices) }
    }

    nonisolated private static func analyze(
        _ captured: AsyncStream<CapturedBuffer>, maximumVoices: Int,
        deliver: @escaping @Sendable (Delivery) async -> Void
    ) async {
        guard var extractor = VoiceFeatureExtractor(), var resampler = monoResampler() else { return }
        var windows = VoiceWindowBuilder()
        var clusterer = SpeakerClusterer(maximumVoices: maximumVoices)
        for await item in captured {
            guard !Task.isCancelled else { return }
            guard let samples = resampler.samples(of: item.buffer) else { continue }
            let events = windows.append(extractor.append(samples)).flatMap { clusterer.add($0) }
            if !events.isEmpty { await deliver(Delivery(events: events)) }
        }
        let tail = windows.finish().flatMap { clusterer.add($0) } + clusterer.finish()
        if !tail.isEmpty { await deliver(Delivery(events: tail)) }
    }

    /// A window that fails is skipped, since the next three see the same audio again.
    nonisolated private static func track(
        _ captured: AsyncStream<CapturedBuffer>, maximumVoices: Int,
        analyze: @escaping @Sendable ([Float]) async throws -> [SpeechModelWire.Voice],
        deliver: @escaping @Sendable (Delivery) async -> Void
    ) async {
        guard var resampler = monoResampler() else { return }
        let rate = Int(VoiceFeatureExtractor.sampleRate)
        let windowSamples = Int(VoiceAnalysis.window / .seconds(1)) * rate
        let stepSamples = Int(VoiceAnalysis.step / .milliseconds(1)) * rate / 1_000
        var tracker = VoiceTracker(maximumVoices: maximumVoices)
        var held: [Float] = []
        var heldStart = 0
        var received = 0
        var nextEnd = stepSamples
        func read(through end: Int) async {
            let start = max(heldStart, end - windowSamples)
            let samples = Array(held[(start - heldStart)..<(end - heldStart)])
            if let voices = try? await analyze(samples), !Task.isCancelled {
                let analysis = VoiceAnalysis(
                    start: .seconds(Double(start) / Double(rate)),
                    length: .seconds(Double(samples.count) / Double(rate)),
                    voices: voices.map { VoiceAnalysis.Voice(frames: $0.frames, embedding: $0.embedding) })
                let events = tracker.add(analysis)
                await deliver(Delivery(events: events, voices: tracker.centroids))
            }
            let keepFrom = max(0, end + stepSamples - windowSamples)
            if keepFrom > heldStart {
                held.removeFirst(keepFrom - heldStart)
                heldStart = keepFrom
            }
        }
        for await item in captured {
            guard !Task.isCancelled else { return }
            guard let samples = resampler.samples(of: item.buffer) else { continue }
            held += samples
            received += samples.count
            while received >= nextEnd {
                await read(through: nextEnd)
                nextEnd += stepSamples
            }
        }
        guard !Task.isCancelled else { return }
        if received > nextEnd - stepSamples { await read(through: received) }
        await deliver(Delivery(events: tracker.finish(), voices: tracker.centroids))
    }

    nonisolated private static func monoResampler() -> AudioResampler? {
        AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: VoiceFeatureExtractor.sampleRate,
            channels: 1, interleaved: false
        ).map { AudioResampler(to: $0) }
    }
}
