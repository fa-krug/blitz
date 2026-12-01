import Accelerate
import Foundation

/// Cuts one source's 16 kHz audio into finals at pauses for a batch model, and offers previews.
struct TranscriptChunker: Sendable {
    /// A stretch of audio, placed by its first sample on the source's clock.
    struct Chunk: Sendable, Equatable {
        let start: Int
        let samples: [Float]

        var end: Int { start + samples.count }
        var startTime: Duration { TranscriptChunker.time(of: start) }
        var endTime: Duration { TranscriptChunker.time(of: end) }
    }

    enum Output: Sendable, Equatable {
        case final(Chunk)
        /// A cut with nothing worth sending; it only ends a preview still showing.
        case silence
        case preview(Chunk)
    }

    static let sampleRate = DictationAudioChunks.sampleRate
    /// `endsInPause` needs this much before it sees a pause at all.
    static let minimumFinalSamples = DictationAudioChunks.minimumLiveSamples
    /// Parakeet reads 15 s at a time, so a forced cut stays one window and bounds a final's delay.
    static let maximumFinalSamples = 12 * sampleRate
    /// How often the open audio is looked at, so a long stretch is not rescanned per buffer.
    static let checkSamples = sampleRate / 4
    static let previewSamples = 3 * sampleRate / 2
    static let minimumPreviewSamples = sampleRate
    /// −50 dBFS over 200 ms: under a voice, over a quiet room's microphone and a silent tap.
    static let silenceLevel: Float = 1e-5
    /// Speech stands 12 dB over the noise floor; a call's comfort noise or room tone does not.
    static let aboveNoise: Float = 15.85
    /// The floor follows the quietest 200 ms, creeping up 1% a window when the room gets louder.
    static let noiseRise: Float = 1.01
    /// Kept around the voiced stretch so a soft first or last syllable is not clipped.
    static let voicePadding = 3 * sampleRate / 10
    private static let window = sampleRate / 5

    let previews: Bool
    private(set) var open: [Float] = []
    /// Where `open` begins on the source's clock; finalized samples are dropped.
    private(set) var start = 0
    private var checked = 0
    private var previewed = 0
    /// Starts 6 dB under the silence level, so speech from the first moment still counts.
    private var noise = silenceLevel / 4
    private var measured = 0

    /// What counts as voiced now: over the silence level and clear of the noise floor.
    var threshold: Float { max(Self.silenceLevel, noise * Self.aboveNoise) }

    init(previews: Bool) {
        self.previews = previews
    }

    static func time(of sample: Int) -> Duration {
        .seconds(Double(sample) / Double(sampleRate))
    }

    mutating func append(_ samples: [Float]) -> [Output] {
        open.append(contentsOf: samples)
        trackNoise()
        guard open.count - checked >= Self.checkSamples else { return [] }
        var outputs: [Output] = []
        if let cut = Self.cut(in: open, threshold: threshold) { outputs.append(take(through: cut)) }
        checked = open.count
        if previews, Self.previewIsDue(open: open.count, sincePreview: open.count - previewed),
            let span = Self.voicedSpan(in: open, 0..<open.count, threshold: threshold)
        {
            previewed = open.count
            outputs.append(.preview(chunk(span)))
        }
        return outputs
    }

    /// Everything still open, as the last final.
    mutating func finish() -> Output {
        take(through: open.count)
    }

    /// At a pause once long enough, at the quietest late moment once too long, or all of a silence.
    static func cut(in open: [Float], threshold: Float = silenceLevel) -> Int? {
        if open.count >= maximumFinalSamples {
            return DictationAudioChunks.liveCut(in: open, from: 0, to: open.count)
        }
        guard open.count >= minimumFinalSamples else { return nil }
        guard voicedSpan(in: open, 0..<open.count, threshold: threshold) != nil else {
            return open.count
        }
        guard DictationAudioChunks.endsInPause(in: open, from: 0, to: open.count) else { return nil }
        return DictationAudioChunks.liveCut(in: open, from: 0, to: open.count)
    }

    static func previewIsDue(open: Int, sincePreview: Int) -> Bool {
        open >= minimumPreviewSamples && sincePreview >= previewSamples
    }

    /// From the first to the last loud window, padded; nil when all of it is silence.
    static func voicedSpan(
        in samples: [Float], _ range: Range<Int>, threshold: Float = silenceLevel
    ) -> Range<Int>? {
        var first: Int?
        var last: Int?
        var offset = range.lowerBound
        while offset < range.upperBound {
            let end = min(offset + window, range.upperBound)
            if vDSP.meanSquare(samples[offset..<end]) > threshold {
                first = first ?? offset
                last = end
            }
            offset = end
        }
        guard let first, let last else { return nil }
        return max(range.lowerBound, first - voicePadding)..<min(range.upperBound, last + voicePadding)
    }

    /// The model's reply on the source's clock; nil when it heard nothing.
    static func event(
        from transcription: SpeechModelWire.Transcription, of chunk: Chunk, isFinal: Bool
    ) -> TranscriberEvent? {
        let text = transcription.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let words = transcription.words.map {
            TranscriptWord(
                text: $0.text, start: chunk.startTime + .seconds($0.start),
                end: chunk.startTime + .seconds($0.end))
        }
        return TranscriberEvent(
            text: text, start: words.first?.start ?? chunk.startTime,
            end: words.last?.end ?? chunk.endTime, isFinal: isFinal, words: words)
    }

    private mutating func take(through cut: Int) -> Output {
        let span = Self.voicedSpan(in: open, 0..<cut, threshold: threshold)
        let output: Output =
            if let span, span.count >= DictationAudioChunks.minimumSpeechSamples {
                .final(chunk(span))
            } else {
                .silence
            }
        open.removeFirst(cut)
        start += cut
        measured = max(0, measured - cut)
        checked = 0
        previewed = 0
        return output
    }

    private mutating func trackNoise() {
        while measured + Self.window <= open.count {
            let level = vDSP.meanSquare(open[measured..<measured + Self.window])
            noise = min(noise * Self.noiseRise, level)
            measured += Self.window
        }
    }

    private func chunk(_ span: Range<Int>) -> Chunk {
        Chunk(start: start + span.lowerBound, samples: Array(open[span]))
    }
}
