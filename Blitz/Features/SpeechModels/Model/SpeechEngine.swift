import Foundation

/// What transcribes a feature's audio: Apple's model built into macOS, or a downloaded one.
enum SpeechEngine: String, CaseIterable, Identifiable, Sendable {
    case apple
    case redux
    case ultra
    case qwenSmall = "qwen-0.6b"
    case qwenLarge = "qwen-1.7b"

    var id: Self { self }

    /// Nil for Apple's, which macOS fetches and keeps on its own.
    var model: SpeechModel? { SpeechModel(rawValue: rawValue) }

    var title: String { model?.title ?? "Apple" }

    var summary: String { model?.summary ?? "Built into macOS, with nothing extra to download." }
}
