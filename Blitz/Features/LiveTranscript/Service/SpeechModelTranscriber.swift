import AVFoundation

/// One source's live transcript from a downloaded batch model: finals at pauses, previews between.
@MainActor
final class SpeechModelTranscriber: LiveTranscriber {
    let events: AsyncThrowingStream<TranscriberEvent, any Error>
    private let eventSink: AsyncThrowingStream<TranscriberEvent, any Error>.Continuation
    private let captured: AsyncStream<CapturedBuffer>
    nonisolated private let capturedSink: AsyncStream<CapturedBuffer>.Continuation
    private let model: SpeechModel
    private let models: SpeechModelManager
    private let language: String?
    private var analysis: Task<Void, Never>?
    /// Finals and silences in time order; each waits for the one before it.
    private var pendingCuts: [TranscriptChunker.Output] = []
    /// Only the newest; one not started before the next cut is stale and dropped.
    private var offeredPreview: TranscriptChunker.Chunk?
    /// At most one request per source, so a preview never queues behind the model's lane.
    private var request: Task<Void, Never>?
    private var showsPreview = false
    private var isClosed = false
    private var isCancelled = false

    /// `language` is Qwen's hint, nil to let it detect the language itself.
    init(model: SpeechModel, language: String?, models: SpeechModelManager) {
        self.model = model
        self.language = model.isQwen ? language : nil
        self.models = models
        (events, eventSink) = AsyncThrowingStream.makeStream()
        (captured, capturedSink) = AsyncStream.makeStream()
    }

    isolated deinit { cancel() }

    func start(locale: Locale) async throws {
        guard analysis == nil, !isClosed else { return }
        guard models.isInstalled(model) else { throw SpeechModelWire.Failure.notInstalled }
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Double(TranscriptChunker.sampleRate),
                channels: 1, interleaved: false)
        else { throw SpeechModelWire.Failure.unavailable }
        let deliver: @Sendable (TranscriptChunker.Output) async -> Void = { [weak self] output in
            await self?.receive(output)
        }
        // Qwen takes seconds per passage, so a preview would only hold up the next final.
        let previews = !model.isQwen
        analysis = Task.detached(priority: .userInitiated) { [captured] in
            await Self.analyze(captured, format: format, previews: previews, deliver: deliver)
        }
    }

    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        guard let copy = CapturedBuffer(copying: buffer) else { return }
        capturedSink.yield(copy)
    }

    func finish() async {
        guard !isClosed else { return }
        isClosed = true
        offeredPreview = nil
        capturedSink.finish()
        await analysis?.value
        while let request { await request.value }
        eventSink.finish()
        analysis = nil
    }

    /// An in-flight request is left to run, since cancelling one restarts the model's helper.
    func cancel() {
        isClosed = true
        isCancelled = true
        capturedSink.finish()
        analysis?.cancel()
        analysis = nil
        pendingCuts = []
        offeredPreview = nil
        request = nil
        eventSink.finish()
    }

    private func receive(_ output: TranscriptChunker.Output) {
        guard !isCancelled else { return }
        switch output {
        case .final, .silence:
            pendingCuts.append(output)
            offeredPreview = nil
        case .preview(let chunk):
            guard !isClosed else { return }
            offeredPreview = chunk
        }
        pump()
    }

    /// Finals first, so a preview delays one by at most the preview's own request.
    private func pump() {
        while request == nil, !isCancelled {
            if !pendingCuts.isEmpty {
                guard case .final(let chunk) = pendingCuts.removeFirst() else {
                    clearPreview()
                    continue
                }
                request = Task { [weak self] in await self?.transcribe(chunk, isFinal: true) }
            } else if let chunk = offeredPreview {
                offeredPreview = nil
                request = Task { [weak self] in await self?.transcribe(chunk, isFinal: false) }
            } else {
                return
            }
        }
    }

    private func transcribe(_ chunk: TranscriptChunker.Chunk, isFinal: Bool) async {
        let transcription: SpeechModelWire.Transcription
        do {
            transcription = try await models.transcribe(chunk.samples, model: model, language: language)
        } catch {
            guard !isCancelled else { return }
            request = nil
            // A preview's audio comes back as a final, so only a final's failure ends the stream.
            if isFinal { fail(error) } else { pump() }
            return
        }
        guard !isCancelled else { return }
        request = nil
        // A cut made while the preview was out covers its audio, so the preview is already stale.
        if isFinal || pendingCuts.isEmpty {
            if let event = TranscriptChunker.event(from: transcription, of: chunk, isFinal: isFinal) {
                eventSink.yield(event)
                showsPreview = !isFinal
            } else {
                clearPreview()
            }
        }
        pump()
    }

    private func clearPreview() {
        guard showsPreview else { return }
        showsPreview = false
        eventSink.yield(
            TranscriberEvent(text: "", start: .zero, end: .zero, isFinal: false, words: []))
    }

    private func fail(_ error: any Error) {
        isClosed = true
        isCancelled = true
        capturedSink.finish()
        analysis?.cancel()
        pendingCuts = []
        offeredPreview = nil
        eventSink.finish(throwing: error)
    }

    nonisolated private static func analyze(
        _ captured: AsyncStream<CapturedBuffer>, format: AVAudioFormat, previews: Bool,
        deliver: @escaping @Sendable (TranscriptChunker.Output) async -> Void
    ) async {
        var resampler = AudioResampler(to: format)
        var chunker = TranscriptChunker(previews: previews)
        for await item in captured {
            guard !Task.isCancelled else { return }
            guard let converted = resampler.convert(item.buffer),
                let channel = converted.floatChannelData?[0]
            else { continue }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
            for output in chunker.append(samples) { await deliver(output) }
        }
        guard !Task.isCancelled else { return }
        await deliver(chunker.finish())
    }
}
