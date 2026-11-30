import AVFoundation

/// One source's transcription as its audio arrives, by Apple's analyzer or a downloaded model.
@MainActor
protocol LiveTranscriber: AnyObject, Sendable {
    /// Ends after `finish()` or `cancel()`, or throws what stopped the transcription.
    var events: AsyncThrowingStream<TranscriberEvent, any Error> { get }
    /// Audio appended before it returns waits in memory, so start it before the audio.
    func start(locale: Locale) async throws
    /// Safe from any thread, real-time ones included: it copies and hands off.
    nonisolated func append(_ buffer: AVAudioPCMBuffer)
    /// Transcribes what is queued, then returns once the last words have arrived as final.
    func finish() async
    /// Drops whatever has not been transcribed; also ends a `finish()` still waiting.
    func cancel()
}
