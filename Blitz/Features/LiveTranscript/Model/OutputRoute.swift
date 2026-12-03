import Foundation

/// Where the Mac plays sound, as far as it decides whether the microphone can hear the call.
struct OutputRoute: Sendable, Equatable {
    enum Transport: Sendable, Equatable {
        case builtIn
        case bluetooth
        case usb
        /// HDMI, DisplayPort, AirPlay, a virtual or aggregate device: speakers, as far as is known.
        case other
    }

    let name: String
    let uid: String
    let transport: Transport
    /// The built-in output's jack has a headphone plugged in.
    let jackHeadphones: Bool

    /// Headphones keep the call out of the microphone, so there is no echo to take out.
    var isHeadphones: Bool {
        switch transport {
        case .builtIn:
            jackHeadphones || Self.has("headphone", in: uid) || Self.has("headphone", in: name)
        case .bluetooth, .usb:
            Self.matches(Self.headphoneNames, name) && !Self.matches(Self.speakerNames, name)
        case .other:
            false
        }
    }

    /// Wearables by brand or kind; a brand that also sells speakers is caught by the speaker list.
    private static let headphoneNames =
        #"airpods|earpods|beats|quietcomfort|\bqc ?\d|\bw[hf]-|headset|headphone|earbud|\bbuds|earphone"#
    private static let speakerNames = #"speak|\bpill\b|soundlink|soundbar|homepod|sonos|\bflip\b"#

    private static func matches(_ pattern: String, _ name: String) -> Bool {
        name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func has(_ word: String, in text: String) -> Bool {
        text.range(of: word, options: .caseInsensitive) != nil
    }
}
