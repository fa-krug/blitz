import AVFoundation

/// The default microphone through voice processing, so the speakers it overhears are cancelled.
@MainActor
final class MicrophoneStream {
    enum Failure: LocalizedError {
        case microphoneUnavailable
        case voiceProcessingUnavailable
        case captureUnavailable

        var errorDescription: String? {
            switch self {
            case .microphoneUnavailable: "No microphone is available."
            case .voiceProcessingUnavailable: "Couldn’t turn on echo cancellation for the microphone."
            case .captureUnavailable: "Couldn’t start recording from the microphone."
            }
        }
    }

    private let onBuffer: @Sendable (AVAudioPCMBuffer) -> Void
    private var engine: AVAudioEngine?

    /// Called on an audio thread with a mono buffer that is only valid for the call.
    init(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        self.onBuffer = onBuffer
    }

    var isRunning: Bool { engine != nil }

    /// Expects the caller to have settled the microphone grant first.
    func start() throws {
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        do { try input.setVoiceProcessingEnabled(true) } catch {
            throw Failure.voiceProcessingUnavailable
        }
        input.voiceProcessingOtherAudioDuckingConfiguration =
            AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                enableAdvancedDucking: false, duckingLevel: .min)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
            let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)
        else { throw Failure.microphoneUnavailable }
        input.installTap(
            onBus: 0, bufferSize: 4096, format: format,
            block: Self.tap(delivering: mono, to: onBuffer))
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
        delivering mono: AVAudioFormat, to onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard buffer.format.channelCount > 1 else {
                onBuffer(buffer)
                return
            }
            // Voice processing widens the input; only its first channel carries the voice.
            let frames = buffer.frameLength
            guard frames > 0, let voice = buffer.floatChannelData?[0],
                let channel = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: frames),
                let target = channel.floatChannelData?[0]
            else { return }
            channel.frameLength = frames
            target.update(from: voice, count: Int(frames))
            onBuffer(channel)
        }
    }
}
