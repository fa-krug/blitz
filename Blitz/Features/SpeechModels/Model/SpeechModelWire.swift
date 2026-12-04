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

    /// What a request asks of the model: what its samples are and what comes back.
    enum Job: String, Codable, Sendable {
        /// The samples are speech; a transcription comes back.
        case transcribe
        /// Up to ten seconds of a call; who speaks in each frame and how each one sounds.
        case voices
        /// The microphone's samples, then as many the speakers played; state carries between calls.
        case echo
        /// No samples: the model loads, so a recording's first request finds it ready.
        case load

        /// The sample counts a request of this job may carry.
        var sampleCounts: ClosedRange<Int> {
            self == .load ? 0...0 : 1...SpeechModelWire.maximumSamples
        }
    }

    struct Request: Codable, Sendable {
        let id: UUID
        let model: SpeechModel
        let directory: URL
        let sampleCount: Int
        let language: String?
        var job: Job = .transcribe
        /// An echo request that begins a new recording, so no state from the last one carries over.
        var resets = false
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

    /// One of the up to three voices the segmentation finds in a window.
    struct Voice: Codable, Sendable, Equatable {
        /// One per segmentation frame: speaking alone there, so the frame tells this voice apart.
        let frames: [Bool]
        /// Unit length; nil when too few frames were clean to say how the voice sounds.
        let embedding: [Float]?
    }

    struct Response: Codable, Sendable {
        enum Status: String, Codable { case ready, result, failed }
        let id: UUID
        let status: Status
        var transcription: Transcription?
        var voices: [Voice]?
        /// An echo request's microphone, as many samples as were sent.
        var samples: [Float]?
    }
}
