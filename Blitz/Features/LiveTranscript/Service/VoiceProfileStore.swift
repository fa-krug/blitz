import Foundation

/// Remembered voices, in this build's own Application Support folder; no backup carries them.
@MainActor
final class VoiceProfileStore {
    private let fileURL: URL
    private(set) var profiles: [VoiceProfile] = []
    private var loaded = false

    init(directory: URL = AppPaths.applicationSupport()) {
        fileURL = directory.appendingPathComponent("voice-profiles.json")
    }

    var isEmpty: Bool {
        load()
        return profiles.isEmpty
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([VoiceProfile].self, from: data)
        else { return }
        profiles = decoded
    }

    func remember(_ named: [String: VoiceEmbedding.Centroid]) {
        load()
        let next = VoiceRecognition.remembering(named, in: profiles, at: Date())
        guard next != profiles else { return }
        profiles = next
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
    }

    func forget() {
        profiles = []
        loaded = true
        try? FileManager.default.removeItem(at: fileURL)
    }
}
