import AVFoundation
import Speech

/// One source's live transcript: a long-lived `SpeechAnalyzer` fed as the audio arrives.
@MainActor
final class StreamingTranscriber {
    /// A volatile event stands until the next event of this source replaces it; a final one stays.
    struct Event: Sendable, Equatable {
        let text: String
        /// Since this source's first buffer; two sources share a clock only if started together.
        let start: Duration
        let end: Duration
        let isFinal: Bool
    }

    enum Failure: LocalizedError {
        case unsupportedLanguage

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage: "On-device transcription doesn’t support this language."
            }
        }
    }

    /// Ends after `finish()` or `cancel()`, or throws what stopped the analyzer.
    let events: AsyncThrowingStream<Event, any Error>
    private let eventSink: AsyncThrowingStream<Event, any Error>.Continuation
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

    /// Safe from any thread, real-time ones included: it copies and hands off, never converts.
    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        guard let copy = Self.copy(of: buffer) else { return }
        capturedSink.yield(CapturedBuffer(buffer: copy))
    }

    /// Transcribes what is queued, then returns once the last words have arrived as final.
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

    /// Drops whatever has not been transcribed; also ends a `finish()` still waiting.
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

    nonisolated private static func event(from result: SpeechTranscriber.Result) -> Event {
        Event(
            text: String(result.text.characters), start: duration(result.range.start),
            end: duration(result.range.end), isFinal: result.isFinal)
    }

    nonisolated private static func duration(_ time: CMTime) -> Duration {
        time.seconds.isFinite ? .seconds(time.seconds) : .zero
    }

    /// Off the capture threads; a converter is kept per input format, since a resampler has state.
    nonisolated private static func feed(
        _ captured: AsyncStream<CapturedBuffer>,
        into input: AsyncStream<AnalyzerInput>.Continuation, as format: AVAudioFormat
    ) async {
        var converter: AVAudioConverter?
        for await item in captured {
            let source = item.buffer
            if source.format == format {
                input.yield(AnalyzerInput(buffer: source))
                continue
            }
            if converter?.inputFormat != source.format {
                converter = AVAudioConverter(from: source.format, to: format)
                // A stereo tap carries a call panned to either side; dropping one channel loses it.
                converter?.downmix = true
            }
            guard let converter, let converted = convert(source, with: converter) else { continue }
            input.yield(AnalyzerInput(buffer: converted))
        }
        input.finish()
    }

    nonisolated private static func convert(
        _ source: AVAudioPCMBuffer, with converter: AVAudioConverter
    ) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        // Headroom for the frames a resampler held back from the previous buffer.
        let capacity = AVAudioFrameCount((Double(source.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity)
        else { return nil }
        var supplied = false
        var error: NSError?
        // `.noDataNow` rather than end of stream, so the resampler keeps its tail for the next one.
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            guard !supplied else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return source
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }

    nonisolated private static func copy(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0,
            let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength)
        else { return nil }
        copy.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, target) {
            guard let data = from.mData, let destination = to.mData else { continue }
            destination.copyMemory(from: data, byteCount: Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return copy
    }
}

/// Unchecked because each is a fresh copy, touched only by the feeding task once handed off.
private struct CapturedBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}
