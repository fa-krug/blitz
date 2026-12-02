import Foundation

/// One request through the model; whether and where its answer lands is the coordinator's call.
@MainActor
enum TranscriptCleanupRunner {
    /// The turns, dismissals and merges the reply asks for; lines it lost are absent from them.
    static func clean(
        _ request: TranscriptCleanupPrompt.Request, texts: [UUID: String], maxOutputTokens: Int,
        using provider: any AIProvider
    ) async throws -> TranscriptCleanupPrompt.Result {
        let message = AIRequest(
            instructions: TranscriptCleanupPrompt.instructions,
            messages: [AIMessage(role: .user, text: request.message)],
            maxOutputTokens: maxOutputTokens)
        var reply = ""
        for try await event in provider.stream(message) {
            guard case .text(let delta) = event else { continue }
            reply += delta
        }
        return TranscriptCleanupPrompt.result(from: reply, for: request, texts: texts)
    }
}
