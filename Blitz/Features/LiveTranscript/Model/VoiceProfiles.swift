import Foundation

/// A voice the user named in an earlier recording, kept to name it again in the next one.
struct VoiceProfile: Codable, Sendable, Equatable {
    let name: String
    /// Unit length, from the voice model.
    var embedding: [Float]
    var seconds: Float
    var updated: Date
}

/// A match must be close and clearly the closest, and a remembered voice names one voice at most.
enum VoiceRecognition {
    /// Cosine similarity a voice needs with a remembered one, and its lead over the next.
    static let similarity: Float = 0.62
    static let margin: Float = 0.08
    /// Less speech than this says too little to name anyone by.
    static let seconds: Float = 4
    /// How much a new recording moves a remembered voice; the rest is everything heard before.
    static let update: Float = 0.3
    static let profileLimit = 200

    static func matches(
        voices: [Int: VoiceEmbedding.Centroid], profiles: [VoiceProfile]
    ) -> [Int: String] {
        var best: [Int: (profile: Int, similarity: Float)] = [:]
        for (voice, centroid) in voices where centroid.seconds >= seconds {
            let direction = centroid.direction
            let ranked = profiles.indices.map { index in
                (index, 1 - VoiceEmbedding.distance(direction, profiles[index].embedding))
            }.sorted { $0.1 > $1.1 }
            guard let first = ranked.first, first.1 >= similarity,
                ranked.count < 2 || first.1 - ranked[1].1 >= margin
            else { continue }
            best[voice] = (first.0, first.1)
        }
        var named: [Int: String] = [:]
        for (voice, match) in best {
            let rival = best.contains { other in
                other.key != voice && other.value.profile == match.profile
                    && (other.value.similarity, -other.key) > (match.similarity, -voice)
            }
            if !rival { named[voice] = profiles[match.profile].name }
        }
        return named
    }

    /// The user's names for this recording's voices, folded into what was remembered.
    static func remembering(
        _ named: [String: VoiceEmbedding.Centroid], in profiles: [VoiceProfile], at now: Date
    ) -> [VoiceProfile] {
        var profiles = profiles
        for (name, centroid) in named.sorted(by: { $0.key < $1.key }) where centroid.seconds >= seconds {
            let direction = centroid.direction
            if let index = profiles.firstIndex(where: {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) {
                let old = profiles[index].embedding
                let blended = zip(old, direction).map { (1 - update) * $0 + update * $1 }
                profiles[index].embedding = VoiceEmbedding.normalized(blended) ?? direction
                profiles[index].seconds += centroid.seconds
                profiles[index].updated = now
            } else {
                profiles.append(
                    VoiceProfile(name: name, embedding: direction, seconds: centroid.seconds, updated: now))
            }
        }
        return Array(profiles.sorted { $0.updated > $1.updated }.prefix(profileLimit))
    }
}
