import CoreML
import Foundation

/// Up to three voices in a ten-second window, each with its clean frames and its embedding.
final class VoiceSegmenter {
    static let windowSamples = 160_000
    static let frames = 589
    static let dimensions = 256
    /// A segmentation frame's step and width in samples: 16.875 ms and 62 ms at 16 kHz.
    private static let frameHop = 270
    private static let frameWidth = 991
    /// The powerset classes the segmentation scores, as the local voices each one holds.
    private static let classes: [[Int]] = [[], [0], [1], [2], [0, 1], [0, 2], [1, 2]]
    /// Fewer clean frames than this, about a sixth of a second, say nothing about a voice.
    private static let minimumFrames = 10

    private let segmentation: MLModel
    private let embedding: MLModel

    init(directory: URL) throws {
        segmentation = try SpeechTensor.load(
            Self.stem(SpeechModel.segmentationModel), at: directory, units: .cpuAndNeuralEngine)
        embedding = try SpeechTensor.load(
            Self.stem(SpeechModel.embeddingModel), at: directory, units: .cpuAndNeuralEngine)
    }

    func voices(in samples: [Float]) throws -> [SpeechModelWire.Voice] {
        guard !samples.isEmpty, samples.count <= Self.windowSamples else {
            throw SpeechInferenceError.invalidAudio
        }
        let audio = try SpeechTensor.zeros([1, 1, Self.windowSamples])
        audio.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            for (index, sample) in samples.enumerated() { buffer[index] = sample }
        }
        let scores = try SpeechTensor.array(
            "segments", from: try SpeechTensor.predict(segmentation, ["audio": audio]))
        let active = try Self.activity(scores)
        // A frame where two speak blurs both voices, so only frames with one voice describe it.
        let clean = (0..<3).map { voice in
            active.indices.map { frame in active[frame].count == 1 && active[frame].contains(voice) }
        }
        let heard = min(
            Self.frames, (Self.frames * samples.count + Self.windowSamples / 2) / Self.windowSamples)
        return try clean.map { frames in
            let spoken = frames.prefix(heard).indices.filter { frames[$0] }
            guard spoken.count >= Self.minimumFrames else {
                return SpeechModelWire.Voice(frames: frames, embedding: nil)
            }
            return SpeechModelWire.Voice(
                frames: frames, embedding: try embed(Self.clip(of: spoken, in: samples)))
        }
    }

    /// The voice's clean frames end to end: silence in the window skews the embedding's features.
    private static func clip(of frames: [Int], in samples: [Float]) -> [Float] {
        frames.flatMap { frame -> ArraySlice<Float> in
            let start = frame * frameHop + (frameWidth - frameHop) / 2
            let end = min(samples.count, start + frameHop)
            return start < end ? samples[start..<end] : []
        }
    }

    /// The clip looped to fill slot 0, the others left silent, as FluidAudio feeds the model.
    private func embed(_ clip: [Float]) throws -> [Float]? {
        guard !clip.isEmpty else { return nil }
        let waveform = try SpeechTensor.zeros([3, Self.windowSamples])
        waveform.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            for index in 0..<Self.windowSamples { buffer[index] = clip[index % clip.count] }
        }
        let mask = try SpeechTensor.zeros([3, Self.frames])
        mask.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            for frame in 0..<Self.frames { buffer[frame] = 1 }
        }
        let output = try SpeechTensor.array(
            "embedding",
            from: try SpeechTensor.predict(embedding, ["waveform": waveform, "mask": mask]))
        guard output.shape.count == 2, output.shape[1].intValue == Self.dimensions else {
            throw SpeechInferenceError.incompatibleModel
        }
        let vector = (0..<Self.dimensions).map { output[[0, NSNumber(value: $0)]].floatValue }
        let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length.isFinite, length > 0.1 else { return nil }
        return vector.map { $0 / length }
    }

    /// The local voices of each frame: the best-scoring class wins, whatever its scale.
    private static func activity(_ scores: MLMultiArray) throws -> [[Int]] {
        guard scores.shape.count == 3, scores.shape[1].intValue == frames,
            scores.shape[2].intValue == classes.count
        else { throw SpeechInferenceError.incompatibleModel }
        func score(_ frame: Int, _ type: Int) -> Float {
            scores[[0, NSNumber(value: frame), NSNumber(value: type)]].floatValue
        }
        return (0..<frames).map { frame in
            let best = (0..<classes.count).max { score(frame, $0) < score(frame, $1) } ?? 0
            return classes[best]
        }
    }

    private static func stem(_ file: String) -> String {
        String(file.dropLast(".mlmodelc".count))
    }
}
