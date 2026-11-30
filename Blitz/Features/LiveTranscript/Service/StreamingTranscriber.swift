import AVFoundation
import Speech

/// One source's live transcript: a long-lived `SpeechAnalyzer` fed as the audio arrives.
@MainActor
final class StreamingTranscriber: LiveTranscriber {
    enum Failure: LocalizedError {
        case unsupportedLanguage

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage: "On-device transcription doesn’t support this language."
            }
        }
    }

    let events: AsyncThrowingStream<TranscriberEvent, any Error>
    private let eventSink: AsyncThrowingStream<TranscriberEvent, any Error>.Continuation
    private let captured: AsyncStream<CapturedBuffer>
    nonisolated private let capturedSink: AsyncStream<CapturedBuffer>.Continuation
    private var analyzer: SpeechAnalyzer?
    private var feeding: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var isClosed = false

    init() {
        (events, eventSink) = AsyncThrowingStream.makeStream()
        (captured, capturedSink) = AsyncStream.makeStream()
    }

    isolated deinit { cancel() }

    /// Fetches a missing model first; audio appended meanwhile waits in memory, so start it first.
    func start(locale: Locale) async throws {
        guard analyzer == nil, !isClosed else { return }
        let module = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults],
            attributeOptions: [.audioTimeRange])
        do {
            if let request = try await DictationTranscriber.installation(for: locale) {
                try await request.downloadAndInstall()
            }
            try checkOpen()
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
            else { throw Failure.unsupportedLanguage }
            try checkOpen()
            let analyzer = SpeechAnalyzer(
                modules: [module],
                options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .lingering))
            let (input, inputSink) = AsyncStream.makeStream(of: AnalyzerInput.self)
            let reading = Task.detached(priority: .userInitiated) { [eventSink] in
                do {
                    for try await result in module.results {
                        eventSink.yield(Self.event(from: result))
                    }
                    eventSink.finish()
                } catch {
                    eventSink.finish(throwing: error)
                }
            }
            do {
                try await analyzer.start(inputSequence: input)
                try checkOpen()
            } catch {
                reading.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
            self.analyzer = analyzer
            self.reading = reading
            feeding = Task.detached(priority: .userInitiated) { [captured] in
                await Self.feed(captured, into: inputSink, as: format)
            }
        } catch {
            cancel()
            throw error
        }
    }

    /// Never converts here, since the caller may be a real-time thread.
    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        guard let copy = CapturedBuffer(copying: buffer) else { return }
        capturedSink.yield(copy)
    }

    func finish() async {
        guard !isClosed else { return }
        isClosed = true
        capturedSink.finish()
        await feeding?.value
        if let analyzer {
            do { try await analyzer.finalizeAndFinishThroughEndOfInput() } catch {
                eventSink.finish(throwing: error)
            }
        }
        await reading?.value
        eventSink.finish()
        analyzer = nil
        feeding = nil
        reading = nil
    }

    func cancel() {
        isClosed = true
        capturedSink.finish()
        feeding?.cancel()
        reading?.cancel()
        eventSink.finish()
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
        feeding = nil
        reading = nil
    }

    private func checkOpen() throws {
        if isClosed { throw CancellationError() }
    }

    nonisolated private static func event(from result: SpeechTranscriber.Result) -> TranscriberEvent {
        TranscriberEvent(
            text: String(result.text.characters), start: duration(result.range.start),
            end: duration(result.range.end), isFinal: result.isFinal, words: words(of: result))
    }

    /// A run without a time, such as the space between words, joins the word before it.
    nonisolated private static func words(of result: SpeechTranscriber.Result) -> [TranscriptWord] {
        var words: [TranscriptWord] = []
        for run in result.text.runs {
            let text = String(result.text[run.range].characters)
            if let range = run.audioTimeRange {
                words.append(
                    TranscriptWord(text: text, start: duration(range.start), end: duration(range.end)))
            } else if let last = words.popLast() {
                words.append(TranscriptWord(text: last.text + text, start: last.start, end: last.end))
            } else {
                let start = duration(result.range.start)
                words.append(TranscriptWord(text: text, start: start, end: start))
            }
        }
        return words
    }

    nonisolated private static func duration(_ time: CMTime) -> Duration {
        time.seconds.isFinite ? .seconds(time.seconds) : .zero
    }

    /// Off the capture threads; a converter is kept per input format, since a resampler has state.
    nonisolated private static func feed(
        _ captured: AsyncStream<CapturedBuffer>,
        into input: AsyncStream<AnalyzerInput>.Continuation, as format: AVAudioFormat
    ) async {
        var resampler = AudioResampler(to: format)
        for await item in captured {
            guard let converted = resampler.convert(item.buffer) else { continue }
            input.yield(AnalyzerInput(buffer: converted))
        }
        input.finish()
    }
}
