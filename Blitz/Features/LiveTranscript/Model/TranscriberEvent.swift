import Foundation

/// A volatile event stands until the next event of its source replaces it; a final one stays.
struct TranscriberEvent: Sendable, Equatable {
    let text: String
    /// Since this source's first buffer; two sources share a clock only if started together.
    let start: Duration
    let end: Duration
    let isFinal: Bool
    /// Each word's own time, so a final can be split between the voices that said it.
    let words: [TranscriptWord]
}
