import Foundation

/// A downloadable Core ML speech model, pinned to one repository revision.
enum SpeechModel: String, CaseIterable, Identifiable, Codable, Sendable {
    struct ParakeetConfiguration: Sendable {
        let joint: String
        let blankToken: Int
        let encoderUsesGPU: Bool
    }
    enum Family: String, CaseIterable, Identifiable {
        case parakeet = "Parakeet", qwen = "Qwen"
        var id: Self { self }
        var summary: String {
            self == .parakeet
                ? "Fast and memory-efficient" : "More languages, but slower"
        }
    }
    case redux
    case ultra
    case qwenSmall = "qwen-0.6b"
    case qwenLarge = "qwen-1.7b"
    case voices
    case echo

    var id: Self { self }
    var title: String { family.map { "\($0.rawValue) · \(variantTitle)" } ?? variantTitle }
    var variantTitle: String {
        switch self {
        case .ultra: "Ultra"
        case .redux: "Redux"
        case .qwenSmall: "0.6B"
        case .qwenLarge: "1.7B"
        case .voices: "Voice Model"
        case .echo: "Echo Model"
        }
    }

    /// A model that turns speech into text, which is what an engine picker offers.
    var isRecognizer: Bool { family != nil }

    var summary: String {
        switch self {
        case .redux: "Lightweight and efficient."
        case .ultra: "Higher accuracy, larger download."
        case .qwenSmall: "Smaller and faster."
        case .qwenLarge: "Higher accuracy, more memory."
        case .voices: "Tells the call’s voices apart by how each one sounds."
        case .echo: "Takes what your speakers play out of your microphone."
        }
    }

    /// Nil for a model that recognises no speech.
    var family: Family? {
        switch self {
        case .ultra, .redux: .parakeet
        case .qwenSmall, .qwenLarge: .qwen
        case .voices, .echo: nil
        }
    }
    var isQwen: Bool { family == .qwen }
    /// Parakeet times every word, which Live Transcript's speaker split needs; Qwen does not.
    var timesWords: Bool { family == .parakeet }
    var parakeetConfiguration: ParakeetConfiguration? {
        switch self {
        case .ultra, .redux:
            .init(joint: "JointDecisionv3", blankToken: 8192, encoderUsesGPU: self == .redux)
        case .qwenSmall, .qwenLarge, .voices, .echo: nil
        }
    }
    var coverage: String {
        switch self {
        case .ultra, .redux: "25 languages"
        case .qwenSmall, .qwenLarge: "30 languages and 22 Chinese dialects"
        case .voices, .echo: "any language"
        }
    }
    var folderName: String {
        switch self {
        case .ultra, .redux: "parakeet-\(rawValue)"
        case .qwenSmall, .qwenLarge: rawValue
        case .voices: "speaker-voices"
        case .echo: "echo-removal"
        }
    }
    var approximateInstalledMegabytes: Int {
        switch self {
        case .ultra: 632
        case .redux: 220
        case .qwenSmall: 940
        case .qwenLarge: 2352
        case .voices: 13
        case .echo: 20
        }
    }

    /// pyannote's segmentation and WeSpeaker's embedding, as FluidAudio's diarizer runs them.
    static let segmentationModel = "pyannote_segmentation.mlmodelc"
    static let embeddingModel = "wespeaker_v2.mlmodelc"
    /// LocalVQE's 256 ms variant: sixteen 16 ms hops a call, its recurrent state carried between.
    static let echoModel = "localvqe-v1.3-4.8M-256ms.mlmodelc"

    var components: Set<String> {
        if isQwen { return ["encoder.mlmodelc", "decoder.mlmodelc", "embedding.mlmodelc", "config.json"] }
        if self == .voices { return [Self.segmentationModel, Self.embeddingModel] }
        if self == .echo { return [Self.echoModel] }
        guard let configuration = parakeetConfiguration else { return [] }
        return [
            "Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc",
            configuration.joint + ".mlmodelc", "parakeet_vocab.json"
        ]
    }

    var requiredFiles: Set<String> { components.union(isQwen ? ["vocab.json", "merges.txt"] : []) }

    var repository: String {
        switch self {
        case .ultra, .redux: "FluidInference/\(folderName)-coreml"
        case .qwenSmall: "UniMocha/Qwen3-ASR-0.6B-CoreML-INT8"
        case .qwenLarge: "UniMocha/Qwen3-ASR-1.7B-CoreML-INT8"
        case .voices: "FluidInference/speaker-diarization-coreml"
        case .echo: "FluidInference/localvqe-coreml"
        }
    }

    var revision: String {
        switch self {
        case .ultra: "95eaa59a39d4394f047a4dc5cce480388a60d1b6"
        case .redux: "8c5ef97a29cd120dc76b354b3f22b7fec3b486f9"
        case .qwenSmall: "27b7a26835d7c2cd1cf774b4c490eb5519ca71a0"
        case .qwenLarge: "06312fbac1383cd22e1000c28b017634e03251a2"
        case .voices: "7eab74f3463c736418d0eb10296261ae581146c9"
        case .echo: "4205430781c240397073d6f7bf676fb4c732fc12"
        }
    }
}
