import Foundation

/// How much transcript one request carries: fewer, larger requests where the model's window allows.
struct TranscriptAIBudget: Sendable, Equatable {
    /// The lines one request cleans and sorts by speaker.
    let characters: Int
    /// Earlier, already cleaned lines sent along as reference.
    let context: Int
    let outputTokens: Int
    /// While recording, a stretch waits to grow this long unless the talk pauses or it gets old.
    let liveBatch: Int

    /// Apple's on-device model reads about 4,000 tokens, prompt and reply together.
    static let onDevice = TranscriptAIBudget(
        characters: 1_500, context: 600, outputTokens: 1_536, liveBatch: 600)
    /// A hosted model's window is far larger, so a minute or two of talk goes in one request.
    static let hosted = TranscriptAIBudget(
        characters: 8_000, context: 1_500, outputTokens: 4_096, liveBatch: 1_500)
}
