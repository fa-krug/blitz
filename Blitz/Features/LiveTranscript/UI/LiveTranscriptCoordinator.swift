import AppKit
import UniformTypeIdentifiers

/// Owns Live Transcript: the consent gate, one recording at a time, and the window showing it.
@MainActor
@Observable
final class LiveTranscriptCoordinator {
    enum Phase {
        case idle, starting, recording, stopping, stopped

        /// Capturing or about to, which is when Stop rather than Start is the command on offer.
        var isActive: Bool { self == .starting || self == .recording }
    }

    private let settings: AppSettings
    private let appIndex: AppIndex
    private let speechModels: SpeechModelManager
    private let calendar: CalendarStore
    private let voiceProfiles: VoiceProfileStore
    /// Dialogs and the HUD, so both stay owned by `AppCore`.
    private unowned let core: AppCore
    @ObservationIgnored private lazy var window = LiveTranscriptWindowController(coordinator: self)

    private(set) var phase: Phase = .idle {
        didSet { applyListed() }
    }
    private(set) var transcript = LiveTranscript() {
        didSet { transcriptRevision &+= 1 }
    }
    /// Bumped on every change, so the view follows new words without comparing transcripts.
    private(set) var transcriptRevision = 0
    /// When capture began; every timestamp in the transcript counts from here.
    private(set) var startedAt: Date?
    /// Set as capture ends, so the window's clock stops with it.
    private(set) var duration: Duration?
    /// The language being transcribed, as the reader's own language names it.
    private(set) var localeName: String?
    /// What the window shows, and what Copy and Save write.
    private(set) var rendition: LiveTranscript.Rendition = .cleaned
    /// The chunk the model is reading now.
    private(set) var cleaningIDs: Set<UUID> = []
    /// A pass over everything left, from the button or after Stop, rather than the live trickle.
    private(set) var isCleaningUp = false
    /// The block whose speaker the user is renaming, moving or removing.
    private(set) var editingBlockID: UUID?
    /// This session keeps its audio, which Save Recording offers once it stops.
    private(set) var keepsRecording = false
    /// The finished recording's temporary file, until the session is let go.
    private(set) var recording: URL?

    /// A new value per session, so a cancelled or superseded run can never write the transcript.
    @ObservationIgnored private var token = UUID()
    /// What was last copied or saved, so closing asks only when something would be lost.
    @ObservationIgnored private var keptText: String?
    @ObservationIgnored private var recordingSaved = false
    @ObservationIgnored private var you: (any LiveTranscriber)?
    @ObservationIgnored private var system: (any LiveTranscriber)?
    @ObservationIgnored private var microphone: MicrophoneStream?
    @ObservationIgnored private var systemAudio: SystemAudioStream?
    @ObservationIgnored private var diarizer: SpeakerDiarizer?
    @ObservationIgnored private var echoCancelling: EchoCancellingStream?
    @ObservationIgnored private var recorder: SessionRecorder?
    @ObservationIgnored private var readers: [Task<Void, Never>] = []
    @ObservationIgnored private var enableTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var stopTask: Task<Void, Never>?
    @ObservationIgnored private var closeTask: Task<Void, Never>?
    @ObservationIgnored private var showsProgress = false
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?
    /// Replaced on every cancel, so a worker that was let go can never apply text.
    @ObservationIgnored private var cleanupGeneration = UUID()
    /// Set by a session's first failure, which ends cleaning while recording for that session.
    @ObservationIgnored private var cleanupFailed = false
    /// Recorded time of each source's latest result, which tells the planner a turn has paused.
    @ObservationIgnored private var lastHeard: [TranscriptSource: Duration] = [:]
    /// Lines a reply left out once; left out again, they keep their raw text.
    @ObservationIgnored private var retriedIDs: Set<UUID> = []
    /// The invitation of the meeting underway as recording began.
    @ObservationIgnored private var invited: MeetingParticipants?
    /// The call app's participant list, once it has held still long enough to trust.
    @ObservationIgnored private var roster: MeetingParticipants?
    /// How each of the call's voices sounds, from the voice model; kept until the session goes.
    @ObservationIgnored private var voices: [Int: VoiceEmbedding.Centroid] = [:]
    /// Watches the output route and the call's participant list while recording.
    @ObservationIgnored private var watchers: [Task<Void, Never>] = []

    init(
        settings: AppSettings, appIndex: AppIndex, speechModels: SpeechModelManager,
        calendar: CalendarStore, voiceProfiles: VoiceProfileStore, core: AppCore
    ) {
        self.settings = settings
        self.appIndex = appIndex
        self.speechModels = speechModels
        self.calendar = calendar
        self.voiceProfiles = voiceProfiles
        self.core = core
    }

    var canExport: Bool { !transcript.isEmpty }

    var offersCleanUp: Bool { settings.aiEnabled }

    var canCleanUp: Bool {
        settings.aiEnabled && transcript.hasUncleanedFinalText && !isCleaningUp
            && phase != .starting && phase != .stopping
    }

    /// Recorded time so far, or in all once stopped; nil before capture begins.
    func elapsed(at now: Date) -> Duration? {
        duration ?? startedAt.map { .seconds(max(0, now.timeIntervalSince($0))) }
    }

    // MARK: - Feature switch

    /// The switch funnels here, because turning it on is consent to the microphone and system audio.
    func setEnabled(_ enabled: Bool) {
        guard enabled else {
            enableTask?.cancel()
            enableTask = nil
            guard settings.liveTranscriptEnabled else { return }
            settings.liveTranscriptEnabled = false
            return
        }
        guard !settings.liveTranscriptEnabled, enableTask == nil else { return }
        NSApp.activateOverFrontmost()
        enableTask = Task { [weak self] in
            guard let self else { return }
            defer { enableTask = nil }
            guard
                await core.confirm(
                    title: "Enable Live Transcript?",
                    message:
                        "Blitz records your microphone and system audio only while a live "
                        + "transcript runs, and transcribes them on this Mac. Audio stays in "
                        + "memory, and nothing is saved unless you save it.",
                    symbol: "waveform.badge.mic", confirmTitle: "Continue", tone: .neutral,
                    confirmRole: .standard),
                !Task.isCancelled
            else { return }
            guard await Permissions.requestMicrophoneAccess(), !Task.isCancelled else {
                core.showMessage("Allow Blitz to use the microphone in System Settings", tone: .danger)
                return
            }
            settings.liveTranscriptEnabled = true
        }
    }

    /// Run from `AppCore`'s settings sink, so Settings and settings.json take the same path.
    func applyEnabled() {
        appIndex.setCommandsVisible(
            [.startLiveTranscript, .stopLiveTranscript], settings.liveTranscriptEnabled)
        applyListed()
        guard !settings.liveTranscriptEnabled else { return }
        discard()
    }

    /// Start and Stop are one command at a time, so the launcher never offers the one that no-ops.
    private func applyListed() {
        let active = phase.isActive
        appIndex.setCommandsListed([.startLiveTranscript], !active)
        appIndex.setCommandsListed([.stopLiveTranscript], active)
    }

    // MARK: - Sessions

    func start() {
        guard settings.liveTranscriptEnabled, phase == .idle || phase == .stopped, startTask == nil,
            closeTask == nil
        else { return }
        token = UUID()
        let current = token
        startTask = Task { [weak self] in
            await self?.begin(current)
            guard let self, token == current else { return }
            startTask = nil
        }
    }

    private func begin(_ current: UUID) async {
        // Read once, so a change mid-recording waits for the next session.
        let engine = settings.liveTranscriptEngine
        // Only a language picked in Settings: a system default would mislead mixed-language speech.
        let languageHint = settings.dictationLanguage.flatMap { QwenLanguage(localeIdentifier: $0)?.rawValue }
        if let model = engine.model, !speechModels.isReady(engine) {
            core.showMessage("Download \(model.title) in Settings › Live Transcript first", tone: .danger)
            return
        }
        if hasUnkeptWork {
            window.show()
            guard
                await core.confirm(
                    title: "Discard transcript?",
                    message: "The last transcript hasn’t been copied or saved.",
                    symbol: "waveform.badge.mic", confirmTitle: "Discard"),
                token == current
            else { return }
        }
        guard await microphoneGranted(), token == current else { return }
        let locale = await Self.locale(choice: settings.dictationLanguage, engine: engine)
        guard token == current else { return }
        guard let locale else {
            core.showMessage("Live transcription doesn’t support this language.", tone: .danger)
            return
        }
        resetSession()
        localeName = DictationLanguage.name(of: locale, in: .current)
        phase = .starting
        var downloads = false
        if engine.model == nil {
            downloads = await DictationTranscriber.status(of: locale) != .installed
        }
        guard token == current else { return }
        if downloads {
            showsProgress = true
            core.showProgress("Downloading speech model…") { [weak self] in
                guard let self, token == current else { return }
                showsProgress = false
                discard()
            }
        }
        let you = makeTranscriber(for: engine, hint: languageHint)
        let system = makeTranscriber(for: engine, hint: languageHint)
        let invitation = calendar.invitees(at: Date())
        invited = MeetingParticipants.preferred(
            calendar: invitation.map { MeetingParticipants(others: $0.others, source: .calendar) },
            roster: nil)
        let diarizer = SpeakerDiarizer(
            maximumVoices: invited?.voiceLimit ?? SpeakerClusterer.voiceLimit,
            voiceModel: speechModels.isInstalled(.voices) ? speechModels : nil)
        // On speakers the microphone hears the call too; the tap says exactly what was played.
        let echoCancelling = EchoCancellingStream(removeEcho: echoRemover()) { [you] in you.append($0) }
        let recorder = settings.liveTranscriptKeepsRecording ? SessionRecorder() : nil
        let microphone = MicrophoneStream { [echoCancelling, recorder] in
            echoCancelling.appendNear($0)
            recorder?.appendNear($0)
        }
        let systemAudio = SystemAudioStream { [system, diarizer, echoCancelling, recorder] in
            system.append($0)
            diarizer.append($0)
            echoCancelling.appendFar($0)
            recorder?.appendFar($0)
        }
        (self.you, self.system, self.microphone, self.systemAudio) = (you, system, microphone, systemAudio)
        self.diarizer = diarizer
        self.echoCancelling = echoCancelling
        self.recorder = recorder
        keepsRecording = recorder != nil
        diarizer.onMerge = { [weak self] from, into in
            guard let self, token == current else { return }
            transcript.relabel(participant: from, as: into)
            voices[from] = nil
        }
        diarizer.onVoices = { [weak self] heard in
            guard let self, token == current else { return }
            voices = heard
            nameVoices()
        }
        do {
            // Both models are ready before any audio flows, so neither source queues a backlog.
            try await you.start(locale: locale)
            try await system.start(locale: locale)
            guard token == current else { return }
            hideProgress()
            diarizer.start()
            echoCancelling.start()
            recorder?.start()
            try microphone.start()
            let began = Date()
            try await systemAudio.start()
            guard token == current else { return }
            // Each analyzer counts from its own first buffer; the tap's starts a moment later.
            let systemOffset = Duration.seconds(Date().timeIntervalSince(began))
            startedAt = began
            readers = [
                read(you, from: .microphone, offset: .zero, token: current),
                read(system, from: .system, offset: systemOffset, token: current)
            ]
            phase = .recording
            watchers = [
                watchRoute(echoCancelling, token: current),
                watchRoster(excluding: invitation?.me, token: current)
            ]
            window.show()
            applyCleanupSettings()
        } catch {
            guard token == current else { return }
            discard()
            if !(error is CancellationError) {
                core.showMessage(error.localizedDescription, tone: .danger)
            }
        }
    }

    /// A downloaded model is not bound to Apple's languages, so it takes the choice as it stands.
    private static func locale(choice: String?, engine: SpeechEngine) async -> Locale? {
        if let locale = await DictationTranscriber.locale(choice: choice) { return locale }
        guard engine.model != nil else { return nil }
        return Locale(identifier: choice ?? Locale.preferredLanguages.first ?? "")
    }

    private func makeTranscriber(for engine: SpeechEngine, hint: String?) -> any LiveTranscriber {
        guard let model = engine.model else { return StreamingTranscriber() }
        return SpeechModelTranscriber(model: model, language: hint, models: speechModels)
    }

    /// Asked for only if Dictation never did; a refusal points at System Settings.
    private func microphoneGranted() async -> Bool {
        switch Permissions.microphoneAccess() {
        case .granted: return true
        case .notDetermined: if await Permissions.requestMicrophoneAccess() { return true }
        case .denied: break
        }
        if await core.reportFailure(
            title: "Microphone access is off",
            message: "Allow Blitz to use the microphone in Privacy & Security to record a transcript.",
            symbol: "mic", recovery: "Open System Settings…")
        {
            Permissions.openMicrophoneSettings()
        }
        return false
    }

    private func read(
        _ transcriber: any LiveTranscriber, from source: TranscriptSource, offset: Duration,
        token current: UUID
    ) -> Task<Void, Never> {
        Task { [weak self] in
            do {
                for try await event in transcriber.events {
                    guard let self, token == current else { return }
                    lastHeard[source] = elapsed(at: Date()) ?? .zero
                    let parts = await parts(of: event, from: source, offset: offset)
                    guard token == current else { return }
                    transcript.apply(parts, isFinal: event.isFinal, from: source)
                }
            } catch {
                guard let self, token == current, phase == .recording else { return }
                finishRecording()
                core.showMessage(error.localizedDescription, tone: .danger)
            }
        }
    }

    /// A system final waits for its voices; words still settling take whoever spoke last.
    private func parts(
        of event: TranscriberEvent, from source: TranscriptSource, offset: Duration
    ) async -> [LiveTranscript.Part] {
        let start = event.start + offset
        let end = event.end + offset
        switch source {
        case .microphone:
            return [LiveTranscript.Part(speaker: .you, start: start, text: event.text, end: end)]
        case .system:
            guard let diarizer else {
                return [LiveTranscript.Part(speaker: .system, start: start, text: event.text, end: end)]
            }
            guard event.isFinal else {
                return [
                    LiveTranscript.Part(
                        speaker: diarizer.currentSpeaker, start: start, text: event.text, end: end)
                ]
            }
            return await diarizer.parts(of: event, offset: offset)
        }
    }

    /// The launcher's Stop command: the text so far is finalized and the window stays open.
    func stop() {
        switch phase {
        case .starting: discard()
        case .recording: finishRecording()
        case .idle, .stopping, .stopped:
            core.showMessage("No live transcript is running", tone: .neutral)
        }
    }

    private func finishRecording() {
        guard phase == .recording else { return }
        duration = elapsed(at: Date())
        phase = .stopping
        let current = token
        let (you, system, microphone, systemAudio) = (you, system, microphone, systemAudio)
        let (diarizer, readers, echoCancelling, recorder) = (diarizer, readers, echoCancelling, recorder)
        stopWatching()
        stopTask = Task { [weak self] in
            microphone?.stop()
            await systemAudio?.stop()
            let recorded = await recorder?.finish() ?? false
            await echoCancelling?.finish()
            if let you, let system {
                async let youFinished: Void = you.finish()
                async let systemFinished: Void = system.finish()
                async let voicesFinished: Void? = diarizer?.finish()
                _ = await (youFinished, systemFinished, voicesFinished)
            }
            for reader in readers { await reader.value }
            guard let self, token == current else { return }
            transcript.dropVolatile()
            nameVoices()
            if recorded { recording = recorder?.url }
            releaseSession()
            stopTask = nil
            phase = .stopped
            // Close asks about the text as it stands, so no pass may rewrite it meanwhile.
            guard closeTask == nil, wantsLiveCleanupSetting, !cleanupFailed,
                transcript.hasUncleanedFinalText
            else { return }
            isCleaningUp = true
            wakeCleanup()
        }
    }

    // MARK: - AI cleanup

    func toggleRendition() {
        rendition = rendition == .cleaned ? .original : .cleaned
    }

    /// Cleans everything not yet cleaned, taking over from the live worker rather than racing it.
    func cleanUp() {
        guard canCleanUp else { return }
        rendition = .cleaned
        isCleaningUp = true
        wakeCleanup()
    }

    /// Run from `AppCore`'s settings sinks and as recording begins; starts or stops live cleanup.
    func applyCleanupSettings() {
        guard settings.aiEnabled else {
            cancelCleanup()
            return
        }
        if wantsLiveCleanup {
            if cleanupTask == nil { startCleanupWorker() }
        } else if !isCleaningUp {
            cancelCleanup()
        }
    }

    private var wantsLiveCleanupSetting: Bool {
        settings.liveTranscriptAutoCleanup && settings.aiEnabled
    }

    private var wantsLiveCleanup: Bool {
        wantsLiveCleanupSetting && phase == .recording && !cleanupFailed
    }

    /// A worker mid-request reads the new flags at its next step; a sleeping one is restarted.
    private func wakeCleanup() {
        guard cleanupTask == nil || cleaningIDs.isEmpty else { return }
        startCleanupWorker()
    }

    private func startCleanupWorker() {
        cleanupTask?.cancel()
        cleanupGeneration = UUID()
        cleaningIDs = []
        let (session, generation) = (token, cleanupGeneration)
        cleanupTask = Task { [weak self] in
            await self?.runCleanup(session: session, generation: generation)
        }
    }

    private func cancelCleanup() {
        cleanupTask?.cancel()
        cleanupTask = nil
        cleanupGeneration = UUID()
        cleaningIDs = []
        isCleaningUp = false
    }

    private func isCurrentCleanup(_ session: UUID, _ generation: UUID) -> Bool {
        token == session && cleanupGeneration == generation
    }

    /// One stretch at a time; readiness is partly time, so an idle live worker polls the planner.
    private func runCleanup(session: UUID, generation: UUID) async {
        defer {
            if cleanupGeneration == generation {
                cleanupTask = nil
                cleaningIDs = []
                isCleaningUp = false
            }
        }
        while isCurrentCleanup(session, generation), !Task.isCancelled {
            let mode: TranscriptCleanupPlanner.Mode =
                isCleaningUp ? .flush : wantsLiveCleanup ? .live : .guessesOnly
            let lines = TranscriptCleanupPlanner.next(
                in: transcript, now: elapsed(at: Date()) ?? .zero, lastHeard: lastHeard,
                excluding: cleaningIDs, mode: mode, budget: aiBudget)
            if let lines {
                guard await clean(lines, session: session, generation: generation) else { return }
            } else if mode == .flush {
                isCleaningUp = false
            } else if mode == .live {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            } else {
                return
            }
        }
    }

    /// Hosted models take far more per request than Apple's on-device one.
    private var aiBudget: TranscriptAIBudget {
        core.aiSettings.liveTranscriptCleanupRoute == .appleIntelligence ? .onDevice : .hosted
    }

    /// One request sorts the lines into turns and cleans them; false when the worker must stop.
    private func clean(_ ids: [UUID], session: UUID, generation: UUID) async -> Bool {
        let budget = aiBudget
        guard
            let request = TranscriptCleanupPrompt.request(
                for: ids, in: transcript, context: budget.context,
                vocabulary: TranscriptCleanupPrompt.vocabulary(from: settings.liveTranscriptVocabulary),
                participants: participants?.others ?? [])
        else { return false }
        let texts = Dictionary(
            transcript.segments.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        cleaningIDs = Set(ids)
        do {
            let provider = try core.liveTranscriptCleanupProvider()
            let result = try await TranscriptCleanupRunner.clean(
                request, texts: texts, maxOutputTokens: budget.outputTokens, using: provider)
            guard isCurrentCleanup(session, generation) else { return false }
            cleaningIDs = []
            apply(result, to: ids)
            return true
        } catch {
            guard isCurrentCleanup(session, generation), !Task.isCancelled else { return false }
            cleaningIDs = []
            reportCleanupFailure(error)
            return false
        }
    }

    /// A line the reply lost goes round once more, then keeps its raw text so nothing loops.
    private func apply(_ result: TranscriptCleanupPrompt.Result, to ids: [UUID]) {
        var answered: Set<UUID> = []
        for turn in result.turns
        where transcript.applyTurn(turn.ids, speaker: turn.speaker, text: turn.text) {
            answered.formUnion(turn.ids)
        }
        for dismissed in result.dismissed where transcript.dismiss(dismissed) {
            answered.formUnion(dismissed)
        }
        for merge in result.merges { transcript.mergeSpeakers(merge.speaker, into: merge.into) }
        for name in result.names { transcript.suggest(name.name, for: name.speaker) }
        let lost = ids.filter { !answered.contains($0) }
        transcript.keepRaw(lost.filter(retriedIDs.contains))
        retriedIDs.formUnion(lost)
    }

    /// A full pass always says why it stopped; the live worker says so once per session.
    private func reportCleanupFailure(_ error: any Error) {
        if isCleaningUp || !cleanupFailed {
            core.showMessage(error.localizedDescription, tone: .danger)
        }
        cleanupFailed = true
    }

    // MARK: - Who is speaking

    private var participants: MeetingParticipants? {
        MeetingParticipants.preferred(calendar: invited, roster: roster)
    }

    /// Present only once its model is downloaded; the helper process runs it.
    private func echoRemover() -> EchoCancellingStream.RemoveEcho? {
        guard speechModels.isInstalled(.echo) else { return nil }
        let models = speechModels
        return { microphone, speakers, resets in
            try await models.removeEcho(microphone: microphone, speakers: speakers, resets: resets)
        }
    }

    /// Run whenever the voices, the roster or the recording's end change who could be who.
    private func nameVoices() {
        let heard = transcript.speakers.compactMap { speaker -> Int? in
            if case .participant(let id) = speaker { id } else { nil }
        }
        if settings.liveTranscriptRemembersVoices { voiceProfiles.load() }
        let recognized =
            settings.liveTranscriptRemembersVoices
            ? VoiceRecognition.matches(voices: voices, profiles: voiceProfiles.profiles) : [:]
        transcript.setAutomaticNames(
            ParticipantNaming.names(voices: heard, recognized: recognized, participants: participants))
    }

    /// Headphones carry no echo to remove, and the text filter would only drop the user's words.
    private func watchRoute(
        _ echoCancelling: EchoCancellingStream, token current: UUID
    ) -> Task<Void, Never> {
        Task { [weak self] in
            var last: Bool?
            while !Task.isCancelled {
                let headphones = OutputRouteReader.current()?.isHeadphones ?? false
                if headphones != last {
                    guard let self, token == current else { return }
                    last = headphones
                    echoCancelling.setHeadphones(headphones)
                    transcript.filtersEcho = !headphones
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    /// A list that changes is still filling in or being scrolled; only a steady one names anyone.
    private func watchRoster(excluding me: String?, token current: UUID) -> Task<Void, Never> {
        let user = Set([NSFullUserName(), me].compactMap { $0?.lowercased() })
        return Task { [weak self] in
            var candidate: [String]?
            var since = ContinuousClock.now
            while !Task.isCancelled {
                let apps = MeetingRosterReader.callApps()
                var listed: [String]?
                if !apps.isEmpty {
                    listed = await Task.detached(priority: .utility) {
                        MeetingRosterReader.others(in: apps, excluding: user)
                    }.value
                }
                guard let self, token == current, !Task.isCancelled else { return }
                if let listed, listed != candidate {
                    candidate = listed
                    since = .now
                } else if let listed, since + ParticipantNaming.steadyRoster <= .now {
                    roster = MeetingParticipants(others: listed, source: .roster)
                }
                nameVoices()
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }

    private func stopWatching() {
        for watcher in watchers { watcher.cancel() }
        watchers = []
    }

    /// Only names the user gave or accepted; a guess must never teach the next recording.
    private func rememberVoices() {
        guard settings.liveTranscriptRemembersVoices, !voices.isEmpty else { return }
        var named: [String: VoiceEmbedding.Centroid] = [:]
        for (speaker, name) in transcript.names {
            guard case .participant(let id) = speaker, let centroid = voices[id] else { continue }
            if named[name] == nil { named[name] = centroid } else { named[name]?.add(centroid) }
        }
        if !named.isEmpty { voiceProfiles.remember(named) }
    }

    func forgetVoices() {
        guard !voiceProfiles.isEmpty else {
            core.showMessage("No voices are remembered", tone: .neutral)
            return
        }
        Task {
            guard
                await core.confirm(
                    title: "Forget remembered voices?",
                    message: "Live Transcript stops naming voices it learned in earlier transcripts.",
                    symbol: "person.wave.2", confirmTitle: "Forget")
            else { return }
            voiceProfiles.forget()
            core.showMessage("Voices forgotten")
        }
    }

    // MARK: - Speakers

    func editSpeaker(of blockID: UUID) {
        editingBlockID = editingBlockID == blockID ? nil : blockID
    }

    func endSpeakerEdit() {
        editingBlockID = nil
    }

    /// Everyone the block could be handed to, with what the transcript calls them.
    var speakerChoices: [(speaker: TranscriptSpeaker, label: String)] {
        transcript.speakers.map { ($0, transcript.label(of: $0)) }
    }

    /// AI's guess at who a voice is, shown beside its label until the user decides.
    func suggestedName(for speaker: TranscriptSpeaker) -> String? {
        transcript.suggestedNames[speaker]
    }

    func dismissSuggestion(for speaker: TranscriptSpeaker) {
        transcript.dismissSuggestion(for: speaker)
    }

    func renameSpeaker(_ speaker: TranscriptSpeaker, to name: String) {
        transcript.rename(speaker, to: name)
        editingBlockID = nil
    }

    func renameBlock(_ blockID: UUID, to name: String) {
        transcript.rename(block: blockID, to: name)
        editingBlockID = nil
    }

    func moveBlock(_ blockID: UUID, to speaker: TranscriptSpeaker) {
        transcript.move(block: blockID, to: speaker)
        editingBlockID = nil
    }

    /// Each line goes to a neighbour at once; with AI on, the model then decides them in turn.
    func removeSpeaker(_ speaker: TranscriptSpeaker) {
        editingBlockID = nil
        guard transcript.remove(speaker) else {
            core.showMessage("Nobody else is in the transcript", tone: .neutral)
            return
        }
        if settings.aiEnabled { wakeCleanup() }
    }

    /// Escape first leaves a speaker edit, and only then closes the window.
    func escape() {
        guard editingBlockID == nil else {
            editingBlockID = nil
            return
        }
        close()
    }

    // MARK: - The window

    func copy() {
        guard canExport else { return }
        let text = transcript.plainText(rendition)
        guard Paster.copyPlainText(text) else {
            core.showMessage("Couldn’t copy the transcript", tone: .danger)
            return
        }
        keptText = text
        core.showMessage("Transcript copied")
    }

    /// Saves what is there now, even mid-recording; later words make it unsaved again.
    func save() {
        guard canExport, let startedAt else { return }
        let text = transcript.plainText(rendition)
        let markdown = transcript.markdown(
            startedAt: startedAt, duration: elapsed(at: Date()) ?? .zero, rendition: rendition)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LiveTranscript.fileName(startedAt: startedAt)
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        NSApp.activateOverFrontmost()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(markdown.utf8).write(to: url, options: .atomic)
        } catch {
            core.showMessage("The transcript could not be saved.", tone: .danger)
            return
        }
        keptText = text
        core.showMessage("Transcript saved")
    }

    /// A new chat with the shown rendition attached as its Markdown file; it keeps nothing.
    func askAI() {
        guard canExport, settings.aiEnabled, let startedAt else { return }
        let markdown = transcript.markdown(
            startedAt: startedAt, duration: elapsed(at: Date()) ?? .zero, rendition: rendition)
        core.aiChatCoordinator.startChat(
            attachingText: markdown, named: LiveTranscript.fileName(startedAt: startedAt))
    }

    /// Offered once the recording stopped, since the file is complete only then.
    func saveRecording() {
        guard let recording, let startedAt else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LiveTranscript.fileName(startedAt: startedAt, extension: "m4a")
        panel.allowedContentTypes = [.mpeg4Audio]
        NSApp.activateOverFrontmost()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            // The panel already asked about replacing it.
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: recording, to: url)
        } catch {
            core.showMessage("The recording could not be saved.", tone: .danger)
            return
        }
        recordingSaved = true
        core.showMessage("Recording saved")
    }

    /// The close button, ⌘W and Escape: a running transcript is finished first, then kept or let go.
    func close() {
        guard closeTask == nil else { return }
        closeTask = Task { [weak self] in
            guard let self else { return }
            defer { closeTask = nil }
            cancelCleanup()
            if phase == .starting { discard() }
            finishRecording()
            await stopTask?.value
            if hasUnkeptWork {
                guard
                    await core.confirm(
                        title: "Discard transcript?",
                        message: "It hasn’t been copied or saved.",
                        symbol: "waveform.badge.mic", confirmTitle: "Discard")
                else { return }
            }
            discard()
        }
    }

    // MARK: - Teardown

    /// Quitting mid-recording drops the text; the tap and its private device die with the process.
    func prepareForTermination() {
        enableTask?.cancel()
        discard()
    }

    /// Either rendition counts as kept, since both carry every word that was said.
    private var hasUnkeptWork: Bool {
        let unkeptText =
            !transcript.isEmpty && keptText != transcript.plainText(.original)
            && keptText != transcript.plainText(.cleaned)
        return unkeptText || (recording != nil && !recordingSaved)
    }

    /// Stops everything at once, unfinished words included, and puts the window away empty.
    private func discard() {
        token = UUID()
        startTask?.cancel()
        startTask = nil
        stopTask?.cancel()
        stopTask = nil
        for reader in readers { reader.cancel() }
        stopWatching()
        microphone?.stop()
        you?.cancel()
        system?.cancel()
        diarizer?.cancel()
        echoCancelling?.cancel()
        recorder?.cancel()
        if let systemAudio { Task { await systemAudio.stop() } }
        releaseSession()
        hideProgress()
        window.hide()
        resetSession()
        localeName = nil
        phase = .idle
    }

    private func resetSession() {
        cancelCleanup()
        rememberVoices()
        transcript = LiveTranscript()
        keptText = nil
        startedAt = nil
        duration = nil
        rendition = .cleaned
        editingBlockID = nil
        cleanupFailed = false
        lastHeard = [:]
        retriedIDs = []
        keepsRecording = false
        recording = nil
        recordingSaved = false
        invited = nil
        roster = nil
        voices = [:]
        SessionRecorder.removeAll()
    }

    private func releaseSession() {
        you = nil
        system = nil
        microphone = nil
        systemAudio = nil
        diarizer = nil
        echoCancelling = nil
        recorder = nil
        readers = []
    }

    private func hideProgress() {
        guard showsProgress else { return }
        showsProgress = false
        core.hideProgress()
    }
}
