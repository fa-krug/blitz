import Foundation

/// The pipe protocol between Blitz and `SpeechModelHelper`: JSON control frames, then raw samples.
nonisolated enum SpeechModelWire {
    enum Failure: LocalizedError {
        case notInstalled, busy, unavailable

        var errorDescription: String? {
            switch self {
            case .notInstalled: "Download the selected speech model first."
            case .busy: "Wait for the speech model to finish."
            case .unavailable: "The speech model couldn’t process the recording."
            }
        }
    }

    static let sampleRate = 16_000
    static let maximumSamples = sampleRate * 60 * 5
    /// A five-minute result with a time for every word still fits.
    static let maximumMessageBytes = 512_000

    struct Request: Codable, Sendable {
        let id: UUID
        let model: SpeechModel
        let directory: URL
        let sampleCount: Int
        let language: String?
    }

    /// Seconds from the start of the samples sent; the text keeps its leading space.
    struct Word: Codable, Sendable, Equatable {
        let text: String
        let start: Double
        let end: Double
    }

    struct Transcription: Codable, Sendable, Equatable {
        let text: String
        /// Empty for a model that does not time its words.
        let words: [Word]
    }

    struct Response: Codable, Sendable {
        enum Status: String, Codable { case ready, result, failed }
        let id: UUID
        let status: Status
        var transcription: Transcription?
    }
}
