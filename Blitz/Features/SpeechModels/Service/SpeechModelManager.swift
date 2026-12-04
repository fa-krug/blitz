import Foundation

/// The downloaded speech models: which are installed, their downloads, and one helper per model.
@MainActor
@Observable
final class SpeechModelManager {
    typealias Failure = SpeechModelWire.Failure

    /// A helper this long without a request quits, and its model's memory goes with it.
    static let idleRelease: Duration = .seconds(60)

    private(set) var downloading: SpeechModel?
    private(set) var downloadProgress: (received: Int64, total: Int64)?
    private(set) var removing: SpeechModel?
    private(set) var installedModels: Set<SpeechModel> = []
    /// Models whose helper has finished loading them.
    private(set) var loadedModels: Set<SpeechModel> = []
    @ObservationIgnored private var workers: [SpeechModel: SpeechModelWorker] = [:]
    /// The latest request per model; the next waits for it, since a helper answers one at a time.
    @ObservationIgnored private var lanes: [SpeechModel: Task<Void, Never>] = [:]
    @ObservationIgnored private var pending: [SpeechModel: Int] = [:]
    @ObservationIgnored private var releaseTasks: [SpeechModel: Task<Void, Never>] = [:]
    @ObservationIgnored private var downloadTask: Task<Void, Error>?
    @ObservationIgnored private var downloadID: UUID?
    private let root: URL
    private let makeWorker: () throws -> SpeechModelWorker

    init(
        root: URL = AppPaths.caches().appending(path: "SpeechModels"),
        makeWorker: @escaping () throws -> SpeechModelWorker = { try SpeechModelWorker() }
    ) {
        self.root = root
        self.makeWorker = makeWorker
        refreshInstalledModels()
    }

    func isInstalled(_ model: SpeechModel) -> Bool {
        installedModels.contains(model)
    }

    /// An engine is ready when it is Apple's or its model is on disk.
    func isReady(_ engine: SpeechEngine) -> Bool {
        engine.model.map(isInstalled) ?? true
    }

    func refreshInstalledModels() {
        installedModels = Set(
            SpeechModel.allCases.filter { model in
                let directory = directory(for: model)
                return model.requiredFiles.allSatisfy {
                    FileManager.default.fileExists(atPath: directory.appending(path: $0).path)
                }
            })
    }

    func download(_ model: SpeechModel) async throws {
        guard downloading == nil, removing != model else { throw Failure.busy }
        guard !isInstalled(model) else { return }
        downloading = model
        let id = UUID()
        downloadID = id
        let destination = directory(for: model)
        let task = Task.detached(priority: .utility) { [weak self] in
            try await SpeechModelDownloader.download(model, destination: destination) {
                [weak self] received, total in
                Task { @MainActor [weak self] in
                    guard let self, self.downloadID == id else { return }
                    self.downloadProgress = (max(self.downloadProgress?.received ?? 0, received), total)
                }
            }
        }
        downloadTask = task
        defer {
            downloading = nil
            downloadTask = nil
            downloadID = nil
            downloadProgress = nil
        }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        installedModels.insert(model)
    }

    func cancelDownload() {
        downloadID = nil
        downloadTask?.cancel()
    }

    func delete(_ model: SpeechModel) async throws {
        guard pending[model, default: 0] == 0, removing == nil, downloading != model else {
            throw Failure.busy
        }
        removing = model
        defer { removing = nil }
        await release(model)
        let directory = directory(for: model)
        try await Task.detached(priority: .utility) {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }.value
        installedModels.remove(model)
    }

    /// Queued behind the model's earlier requests; a cancelled request stops that model's helper.
    func transcribe(
        _ samples: [Float], model: SpeechModel, language: String? = nil
    ) async throws -> SpeechModelWire.Transcription {
        let response = try await submit(
            samples, model: model, language: model.isQwen ? language : nil, job: .transcribe)
        guard let transcription = response.transcription else { throw Failure.unavailable }
        return transcription
    }

    /// The voices in up to ten seconds of 16 kHz audio, from the voice model.
    func voices(in samples: [Float]) async throws -> [SpeechModelWire.Voice] {
        let response = try await submit(samples, model: .voices, language: nil, job: .voices)
        guard let voices = response.voices else { throw Failure.unavailable }
        return voices
    }

    /// The microphone without what the speakers played; `resets` begins a new recording's state.
    func removeEcho(
        microphone: [Float], speakers: [Float], resets: Bool
    ) async throws -> [Float] {
        guard microphone.count == speakers.count else { throw Failure.unavailable }
        let response = try await submit(
            microphone + speakers, model: .echo, language: nil, job: .echo, resets: resets)
        guard let cleaned = response.samples, cleaned.count == microphone.count else {
            throw Failure.unavailable
        }
        return cleaned
    }

    private func submit(
        _ samples: [Float], model: SpeechModel, language: String?, job: SpeechModelWire.Job,
        resets: Bool = false
    ) async throws -> SpeechModelWire.Response {
        try Task.checkCancellation()
        guard removing != model else { throw Failure.busy }
        guard isInstalled(model) else { throw Failure.notInstalled }
        releaseTasks[model]?.cancel()
        releaseTasks[model] = nil
        pending[model, default: 0] += 1
        let previous = lanes[model]
        let request = Task { [weak self] () throws -> SpeechModelWire.Response in
            await previous?.value
            guard let self else { throw CancellationError() }
            return try await self.run(
                samples, model: model, language: language, job: job, resets: resets)
        }
        lanes[model] = Task { _ = try? await request.value }
        defer {
            pending[model, default: 1] -= 1
            if pending[model] == 0 { scheduleRelease(model) }
        }
        return try await withTaskCancellationHandler {
            try await request.value
        } onCancel: {
            request.cancel()
        }
    }

    /// Loads a model ahead of a recording's first request, and keeps it until `endUse`.
    func beginUse(_ model: SpeechModel) {
        guard isInstalled(model) else { return }
        releaseTasks[model]?.cancel()
        releaseTasks[model] = nil
        pending[model, default: 0] += 1
        guard !loadedModels.contains(model) else { return }
        Task { [weak self] in
            _ = try? await self?.submit([], model: model, language: nil, job: .load)
        }
    }

    func endUse(_ model: SpeechModel) {
        guard let count = pending[model], count > 0 else { return }
        pending[model] = count - 1
        if count == 1 { scheduleRelease(model) }
    }

    func release(_ model: SpeechModel) async {
        releaseTasks[model]?.cancel()
        releaseTasks[model] = nil
        let worker = workers.removeValue(forKey: model)
        loadedModels.remove(model)
        await worker?.stop()
    }

    func releaseAll() async {
        for model in Array(workers.keys) { await release(model) }
    }

    func prepareForTermination() {
        downloadTask?.cancel()
        for worker in workers.values { worker.terminate() }
    }

    private func run(
        _ samples: [Float], model: SpeechModel, language: String?, job: SpeechModelWire.Job,
        resets: Bool
    ) async throws -> SpeechModelWire.Response {
        try Task.checkCancellation()
        do {
            let worker = try workers[model] ?? makeWorker()
            workers[model] = worker
            let request = SpeechModelWire.Request(
                id: UUID(), model: model, directory: directory(for: model),
                sampleCount: samples.count, language: language, job: job, resets: resets)
            return try await worker.run(samples, request: request) { [weak self] in
                guard let self, self.workers[model] === worker else { return }
                self.loadedModels.insert(model)
            }
        } catch {
            await release(model)
            throw error
        }
    }

    private func scheduleRelease(_ model: SpeechModel) {
        releaseTasks[model]?.cancel()
        guard workers[model] != nil else {
            releaseTasks[model] = nil
            return
        }
        releaseTasks[model] = Task { [weak self] in
            try? await Task.sleep(for: Self.idleRelease, tolerance: .seconds(1))
            guard !Task.isCancelled, let self, self.pending[model, default: 0] == 0 else { return }
            await self.release(model)
        }
    }

    private func directory(for model: SpeechModel) -> URL {
        root.appendingPathComponent(model.folderName)
    }
}
