import Foundation

/// What a live chunk adds once the overlap before its cut is taken off.
enum DictationLiveText {
    /// A timed model's words are trimmed by time, since the overlap is often worded differently.
    static func chunk(
        _ transcription: SpeechModelWire.Transcription, after boundary: Double
    ) -> (text: String, isTrimmed: Bool) {
        guard !transcription.words.isEmpty else { return (transcription.text, false) }
        // A word straddling the cut goes to the side its middle falls on.
        let kept = transcription.words.filter { ($0.start + $0.end) / 2 >= boundary }
        return (kept.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines), true)
    }

    /// Spacing and case from what live insertion pasted, for an app that hides its caret.
    static func context(after pasted: String) -> DictationTextFormatter.Context? {
        pasted.isEmpty ? nil : DictationTextFormatter.Context(before: pasted[...], after: "")
    }
}
