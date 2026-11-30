import AVFoundation

/// The default microphone, raw: voice processing here would silence it for the call app's own.
@MainActor
final class MicrophoneStream {
    enum Failure: LocalizedError {
        case microphoneUnavailable
        case captureUnavailable

        var errorDescription: String? {
            switch self {
            case .microphoneUnavailable: "No microphone is available."
            case .captureUnavailable: "Couldn’t start recording from the microphone."
            }
        }
    }

    private let onBuffer: @Sendable (AVAudioPCMBuffer) -> Void
    private var engine: AVAudioEngine?

    /// Called on an audio thread with a buffer in the input's own format, valid only for the call.
    init(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        self.onBuffer = onBuffer
    }

    var isRunning: Bool { engine != nil }

    /// Expects the caller to have settled the microphone grant first.
    func start() throws {
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw Failure.microphoneUnavailable
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(to: onBuffer))
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw Failure.captureUnavailable
        }
        self.engine = engine
    }

    func stop() {
        guard let engine else { return }
        self.engine = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }

    /// Built nonisolated: a closure formed on the main actor would trap on the audio thread.
    nonisolated private static func tap(
        to onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in onBuffer(buffer) }
    }
}
