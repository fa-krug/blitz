import Foundation

/// One passage through the model; whether and where its answer lands is the coordinator's call.
@MainActor
enum TranscriptCleanupRunner {
    /// Nil when the reply cannot be the passage, so the caller keeps the raw text.
    static func clean(
        passage: String, speaker: TranscriptSpeaker, context: String?,
        using provider: any AIProvider
    ) async throws -> String? {
        let message = TranscriptCleanupPrompt.message(
            passage: passage, speaker: speaker, context: context)
        let request = AIRequest(
            instructions: TranscriptCleanupPrompt.instructions,
            messages: [AIMessage(role: .user, text: message)],
            maxOutputTokens: TranscriptCleanupPrompt.maxOutputTokens)
        var reply = ""
        for try await event in provider.stream(request) {
            guard case .text(let delta) = event else { continue }
            reply += delta
        }
        return TranscriptCleanupPrompt.cleaned(from: reply, original: passage)
    }
}
