// The downloaded speech models: catalog, engines, the pipe protocol, word timing, audio windows,
// and the manager and worker against this binary re-run as a stand-in helper.

import Foundation

@main
@MainActor
struct SpeechModelsTest {
    static var failures = 0
    static var passes = 0

    static func check(_ name: String, _ condition: Bool) {
        if condition {
            passes += 1
        } else {
            failures += 1
            print("FAIL: \(name)")
        }
    }

    static func main() async {
        if CommandLine.arguments.contains(FakeHelper.flag) {
            FakeHelper.run()
            exit(0)
        }
        catalog()
        engines()
        languages()
        wire()
        framing()
        parakeetWords()
        audioWindows()
        await manager()
        print("\(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Catalog

    static func catalog() {
        check(
            "four recognisers, Redux first, then the voice and echo models",
            SpeechModel.allCases == [.redux, .ultra, .qwenSmall, .qwenLarge, .voices, .echo]
                && SpeechModel.allCases.filter(\.isRecognizer) == [.redux, .ultra, .qwenSmall, .qwenLarge])
        check(
            "models persist by name",
            SpeechModel.allCases.map(\.rawValue)
                == ["redux", "ultra", "qwen-0.6b", "qwen-1.7b", "voices", "echo"])
        check(
            "the voice model is pyannote's segmentation and WeSpeaker's embedding",
            SpeechModel.voices.requiredFiles
                == ["pyannote_segmentation.mlmodelc", "wespeaker_v2.mlmodelc"]
                && SpeechModel.echo.requiredFiles == ["localvqe-v1.3-4.8M-256ms.mlmodelc"])
        check(
            "a helper model is titled on its own",
            SpeechModel.voices.title == "Voice Model" && SpeechModel.voices.family == nil)
        check(
            "every model is pinned to a full revision",
            SpeechModel.allCases.allSatisfy { $0.revision.count == 40 && !$0.repository.isEmpty })
        check(
            "Parakeet times words and Qwen does not",
            SpeechModel.allCases.filter(\.timesWords) == [.redux, .ultra])
        check(
            "Qwen needs its tokenizer files too",
            SpeechModel.qwenSmall.requiredFiles.isSuperset(of: ["vocab.json", "merges.txt"])
                && !SpeechModel.redux.requiredFiles.contains("vocab.json"))
        check(
            "each model has its own folder",
            Set(SpeechModel.allCases.map(\.folderName)).count == SpeechModel.allCases.count)
    }

    static func engines() {
        check("Apple is the first engine", SpeechEngine.allCases.first == .apple)
        check("Apple downloads nothing", SpeechEngine.apple.model == nil)
        check(
            "every recogniser is an engine of the same name, and nothing else is",
            SpeechModel.allCases.allSatisfy {
                (SpeechEngine(rawValue: $0.rawValue)?.model == $0) == $0.isRecognizer
            })
        check(
            "an engine titles itself after its model",
            SpeechEngine.ultra.title == "Parakeet · Ultra" && SpeechEngine.apple.title == "Apple")
    }

    static func languages() {
        check("a region is ignored", QwenLanguage(localeIdentifier: "de-DE") == .german)
        check("a bare code matches", QwenLanguage(localeIdentifier: "ja") == .japanese)
        check("an unknown language gives no hint", QwenLanguage(localeIdentifier: "eu-ES") == nil)
        check("the hint is the prompt's spelling", QwenLanguage.english.rawValue == "English")
    }

    // MARK: - Protocol

    static func wire() {
        let response = SpeechModelWire.Response(
            id: UUID(), status: .result,
            transcription: .init(text: "hi there", words: [.init(text: "hi", start: 0, end: 0.4)]))
        let decoded = (try? JSONEncoder().encode(response)).flatMap {
            try? JSONDecoder().decode(SpeechModelWire.Response.self, from: $0)
        }
        check("a response round-trips", decoded?.transcription == response.transcription)
        check(
            "only a load carries no samples",
            SpeechModelWire.Job.load.sampleCounts == 0...0
                && SpeechModelWire.Job.transcribe.sampleCounts
                    == 1...SpeechModelWire.maximumSamples)
        let words = (0..<3_000).map { SpeechModelWire.Word(text: " word", start: Double($0), end: 0) }
        let size =
            (try? JSONEncoder().encode(SpeechModelWire.Transcription(text: "", words: words)))?
            .count ?? .max
        check(
            "five minutes of timed words fit a frame",
            size < SpeechModelWire.maximumMessageBytes)
        check(
            "the sample cap is five minutes",
            SpeechModelWire.maximumSamples == 5 * 60 * SpeechModelWire.sampleRate)
        let window = SpeechModelWire.Response(
            id: UUID(), status: .result,
            voices: (0..<3).map { _ in .init(frames: Array(repeating: true, count: 589), embedding: nil) })
        check(
            "a ten-second window's voices fit a frame",
            ((try? JSONEncoder().encode(window))?.count ?? .max) < SpeechModelWire.maximumMessageBytes)
        let echo = SpeechModelWire.Response(
            id: UUID(), status: .result, samples: Array(repeating: -0.123456789, count: 4_096))
        check(
            "an echo call's microphone fits a frame",
            ((try? JSONEncoder().encode(echo))?.count ?? .max) < SpeechModelWire.maximumMessageBytes)
        let request = SpeechModelWire.Request(
            id: UUID(), model: .ultra, directory: URL(fileURLWithPath: "/tmp"), sampleCount: 1,
            language: nil)
        check("a request transcribes unless it says otherwise", request.job == .transcribe && !request.resets)
    }

    static func framing() {
        let pipe = Pipe()
        let request = SpeechModelWire.Request(
            id: UUID(), model: .ultra, directory: URL(fileURLWithPath: "/tmp/m"), sampleCount: 3,
            language: "German")
        try? PipeFraming.write(request, to: pipe.fileHandleForWriting, maximum: 64_000)
        try? pipe.fileHandleForWriting.close()
        let read = try? PipeFraming.read(
            SpeechModelWire.Request.self, from: pipe.fileHandleForReading, maximum: 64_000)
        check(
            "a framed request round-trips",
            read?.id == request.id && read?.model == .ultra && read?.language == "German")
        do {
            let end = try PipeFraming.read(
                SpeechModelWire.Request.self, from: pipe.fileHandleForReading, maximum: 64_000)
            check("a clean end of stream reads as nil", end == nil)
        } catch {
            check("a clean end of stream reads as nil", false)
        }
        check(
            "an oversized frame is refused",
            (try? PipeFraming.encode(String(repeating: "x", count: 100), maximum: 10)) == nil)
    }

    // MARK: - Words and windows

    static func parakeetWords() {
        let words = ParakeetWords.words(
            from: [("▁Hel", 0.0), ("lo", 0.16), ("▁wor", 0.8), ("ld", 0.88), ("!", 0.96)],
            offset: 10)
        check("pieces join into words", words.map(\.text) == [" Hello", " world!"])
        check("a word starts at its first piece, offset", words.first?.start == 10)
        check(
            "a word ends at the next one or a short tail",
            words.first?.end == 10.46 && words.last.map { abs($0.end - 11.26) < 0.0001 } == true)
        check(
            "a plain space marks a word too, as the shipped vocabularies spell it",
            ParakeetWords.words(from: [(" Pull", 0), (" Re", 0.4), ("quest", 0.5)], offset: 0)
                .map(\.text) == [" Pull", " Request"])
        check(
            "a leading piece without a marker still starts a word",
            ParakeetWords.words(from: [("ab", 1)], offset: 0).map(\.text) == ["ab"])
        check("no pieces, no words", ParakeetWords.words(from: [], offset: 0).isEmpty)
    }

    static func audioWindows() {
        let rate = DictationAudioChunks.sampleRate
        var samples = [Float](repeating: 0.5, count: 40 * rate)
        for index in (27 * rate)..<(27 * rate + rate / 2) { samples[index] = 0 }
        let ranges = DictationAudioChunks.ranges(in: samples, maximum: 30 * rate)
        check("long audio splits into windows", ranges.count == 2)
        check(
            "the cut falls in the quiet passage",
            ranges.first.map { (27 * rate...(27 * rate + rate / 2)).contains($0.upperBound) } == true)
        check(
            "windows cover every sample once",
            ranges.first?.lowerBound == 0 && ranges.last?.upperBound == samples.count
                && zip(ranges, ranges.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        check(
            "short audio is one window",
            DictationAudioChunks.ranges(in: [Float](repeating: 1, count: rate), maximum: 30 * rate)
                == [0..<rate])
    }

    // MARK: - Manager and worker

    static func manager() async {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "speech-models-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let models = SpeechModelManager(root: root) {
            try SpeechModelWorker(executable: executable, arguments: [FakeHelper.flag])
        }
        check("nothing is installed in an empty folder", models.installedModels.isEmpty)
        check("Apple is always ready", models.isReady(.apple) && !models.isReady(.redux))

        let samples = [Float](repeating: 0.1, count: 1_600)
        do {
            _ = try await models.transcribe(samples, model: .redux)
            check("a missing model refuses", false)
        } catch {
            check("a missing model refuses", (error as? SpeechModelWire.Failure) == .notInstalled)
        }

        install(.redux, in: root)
        install(.qwenSmall, in: root)
        models.refreshInstalledModels()
        check("installed models are found", models.installedModels == [.redux, .qwenSmall])

        let result = try? await models.transcribe(samples, model: .redux, language: "German")
        check(
            "the helper answers, without Parakeet's language",
            result?.text == "redux 1600 -" && result?.words.count == 1)
        check("the model counts as loaded", models.loadedModels.contains(.redux))

        let qwen = try? await models.transcribe(samples, model: .qwenSmall, language: "German")
        check("Qwen gets its language", qwen?.text == "qwen-0.6b 1600 German")
        check("each model has its own helper", models.loadedModels == [.redux, .qwenSmall])

        async let first = models.transcribe([Float](repeating: 0, count: 10), model: .redux)
        async let second = models.transcribe([Float](repeating: 0, count: 20), model: .redux)
        let both = try? await [first.text, second.text]
        check("requests to one model queue rather than refuse", both == ["redux 10 -", "redux 20 -"])

        install(.voices, in: root)
        install(.echo, in: root)
        models.refreshInstalledModels()
        let voices = try? await models.voices(in: samples)
        check("the voice model answers with voices", voices?.first?.frames.count == 1_600)
        let cleaned = try? await models.removeEcho(
            microphone: [1, 2, 3], speakers: [4, 5, 6], resets: true)
        check("the echo model answers with the microphone alone", cleaned == [1, 2, 3])
        do {
            _ = try await models.removeEcho(microphone: [1, 2], speakers: [1], resets: false)
            check("echo removal needs as many speaker samples", false)
        } catch {
            check("echo removal needs as many speaker samples", true)
        }

        do {
            _ = try await models.transcribe(
                [Float](repeating: 0, count: FakeHelper.failingCount), model: .redux)
            check("a failed transcription throws", false)
        } catch {
            check("a failed transcription throws", (error as? SpeechModelWire.Failure) == .unavailable)
        }
        check("and drops its helper", !models.loadedModels.contains(.redux))
        let again = try? await models.transcribe(samples, model: .redux)
        check("the next request starts a fresh helper", again?.text == "redux 1600 -")

        await models.release(.qwenSmall)
        models.beginUse(.qwenSmall)
        for _ in 0..<250 where !models.loadedModels.contains(.qwenSmall) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        check("a recording loads its model before any request", models.loadedModels.contains(.qwenSmall))
        let held = try? await models.transcribe(samples, model: .qwenSmall)
        check("and the held model answers the request", held?.text == "qwen-0.6b 1600 -")
        models.endUse(.qwenSmall)
        models.endUse(.qwenSmall)
        check("an unmatched end of use is ignored", models.loadedModels.contains(.qwenSmall))

        try? await models.delete(.redux)
        check(
            "removing a model deletes it and its helper",
            !models.isInstalled(.redux) && !models.loadedModels.contains(.redux)
                && !FileManager.default.fileExists(atPath: root.appending(path: "parakeet-redux").path))
        await models.releaseAll()
        check("releasing stops every helper", models.loadedModels.isEmpty)
    }

    static func install(_ model: SpeechModel, in root: URL) {
        let folder = root.appending(path: model.folderName)
        for file in model.requiredFiles {
            let url = folder.appending(path: file)
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: Data())
        }
    }
}

/// Speaks `SpeechModelHelper`'s protocol, answering with what it was asked instead of a transcript.
enum FakeHelper {
    static let flag = "--fake-speech-helper"
    static let failingCount = 7

    static func run() {
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        let maximum = SpeechModelWire.maximumMessageBytes
        while let request = try? PipeFraming.read(
            SpeechModelWire.Request.self, from: input, maximum: maximum)
        {
            try? PipeFraming.write(
                SpeechModelWire.Response(id: request.id, status: .ready), to: output, maximum: maximum)
            let bytes = try? PipeFraming.readExactly(
                request.sampleCount * MemoryLayout<Float>.size, from: input)
            guard request.sampleCount != failingCount else {
                try? PipeFraming.write(
                    SpeechModelWire.Response(id: request.id, status: .failed), to: output,
                    maximum: maximum)
                continue
            }
            if request.job != .transcribe {
                let samples =
                    bytes.map { data in
                        data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                    } ?? []
                var response = SpeechModelWire.Response(id: request.id, status: .result)
                if request.job == .voices {
                    response.voices = [
                        .init(frames: Array(repeating: true, count: samples.count), embedding: [1])
                    ]
                } else if request.resets {
                    response.samples = Array(samples.prefix(samples.count / 2))
                }
                try? PipeFraming.write(response, to: output, maximum: maximum)
                continue
            }
            let text = "\(request.model.rawValue) \(request.sampleCount) \(request.language ?? "-")"
            let transcription = SpeechModelWire.Transcription(
                text: text, words: [.init(text: text, start: 0, end: 0.5)])
            try? PipeFraming.write(
                SpeechModelWire.Response(id: request.id, status: .result, transcription: transcription),
                to: output, maximum: maximum)
        }
    }
}
