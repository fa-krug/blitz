import Foundation

/// A loaded model: one request's samples in, its response out.
protocol HelperModel {
    func answer(_ request: SpeechModelWire.Request, samples: [Float]) throws -> SpeechModelWire.Response
}

extension QwenRecognizer: HelperModel {
    func answer(_ request: SpeechModelWire.Request, samples: [Float]) throws -> SpeechModelWire.Response {
        guard request.job == .transcribe else { throw SpeechInferenceError.incompatibleModel }
        let text = try transcribe(samples, language: request.language)
        return SpeechModelWire.Response(
            id: request.id, status: .result,
            transcription: SpeechModelWire.Transcription(text: text, words: []))
    }
}

extension ParakeetRecognizer: HelperModel {
    func answer(_ request: SpeechModelWire.Request, samples: [Float]) throws -> SpeechModelWire.Response {
        guard request.job == .transcribe else { throw SpeechInferenceError.incompatibleModel }
        return SpeechModelWire.Response(
            id: request.id, status: .result, transcription: try transcribe(samples))
    }
}

extension VoiceSegmenter: HelperModel {
    func answer(_ request: SpeechModelWire.Request, samples: [Float]) throws -> SpeechModelWire.Response {
        guard request.job == .voices else { throw SpeechInferenceError.incompatibleModel }
        return SpeechModelWire.Response(id: request.id, status: .result, voices: try voices(in: samples))
    }
}

extension EchoRemover: HelperModel {
    func answer(_ request: SpeechModelWire.Request, samples: [Float]) throws -> SpeechModelWire.Response {
        guard request.job == .echo, samples.count % 2 == 0 else {
            throw SpeechInferenceError.incompatibleModel
        }
        let half = samples.count / 2
        let cleaned = try clean(
            microphone: samples[..<half], speakers: samples[half...], resets: request.resets)
        return SpeechModelWire.Response(id: request.id, status: .result, samples: cleaned)
    }
}

/// Loads one model at a time and answers each framed request over stdin and stdout.
@main
enum SpeechModelHelper {
    static func main() {
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        guard fcntl(output.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { exit(1) }
        var recognizer: (any HelperModel)?
        var loaded: SpeechModel?
        do {
            while let request = try PipeFraming.read(
                SpeechModelWire.Request.self, from: input, maximum: SpeechModelWire.maximumMessageBytes)
            {
                try SpeechTensor.checkParent()
                guard request.job.sampleCounts.contains(request.sampleCount),
                    request.directory.isFileURL
                else {
                    throw SpeechInferenceError.invalidAudio
                }
                if loaded != request.model {
                    recognizer = nil
                    loaded = nil
                    do {
                        recognizer = try autoreleasepool { () throws -> any HelperModel in
                            try load(request.model, from: request.directory)
                        }
                        loaded = request.model
                    } catch {
                        try PipeFraming.write(
                            SpeechModelWire.Response(id: request.id, status: .failed), to: output,
                            maximum: SpeechModelWire.maximumMessageBytes)
                        continue
                    }
                }
                guard let recognizer else { throw SpeechInferenceError.incompatibleModel }
                try PipeFraming.write(
                    SpeechModelWire.Response(id: request.id, status: .ready), to: output,
                    maximum: SpeechModelWire.maximumMessageBytes)
                guard request.job != .load else {
                    try PipeFraming.write(
                        SpeechModelWire.Response(id: request.id, status: .result), to: output,
                        maximum: SpeechModelWire.maximumMessageBytes)
                    continue
                }
                try autoreleasepool {
                    let data = try PipeFraming.readExactly(
                        request.sampleCount * MemoryLayout<Float>.size, from: input)
                    let samples = [Float](unsafeUninitializedCapacity: request.sampleCount) { buffer, count in
                        data.withUnsafeBytes { bytes in
                            UnsafeMutableRawBufferPointer(buffer).copyMemory(from: bytes)
                        }
                        count = request.sampleCount
                    }
                    guard samples.allSatisfy({ $0.isFinite }) else {
                        throw SpeechInferenceError.invalidAudio
                    }
                    do {
                        try PipeFraming.write(
                            try recognizer.answer(request, samples: samples),
                            to: output, maximum: SpeechModelWire.maximumMessageBytes)
                    } catch {
                        try PipeFraming.write(
                            SpeechModelWire.Response(id: request.id, status: .failed), to: output,
                            maximum: SpeechModelWire.maximumMessageBytes)
                    }
                }
            }
        } catch {
            exit(1)
        }
    }

    private static func load(_ model: SpeechModel, from directory: URL) throws -> any HelperModel {
        switch model {
        case .qwenSmall, .qwenLarge: try QwenRecognizer(directory: directory)
        case .redux, .ultra: try ParakeetRecognizer(directory: directory, model: model)
        case .voices: try VoiceSegmenter(directory: directory)
        case .echo: try EchoRemover(directory: directory)
        }
    }
}
