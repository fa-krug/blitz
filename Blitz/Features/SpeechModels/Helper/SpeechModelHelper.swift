import Foundation

protocol SpeechRecognizer {
    func transcribe(_ samples: [Float], language: String?) throws -> SpeechModelWire.Transcription
}

extension QwenRecognizer: SpeechRecognizer {
    func transcribe(_ samples: [Float], language: String?) throws -> SpeechModelWire.Transcription {
        SpeechModelWire.Transcription(text: try transcribe(samples, language: language), words: [])
    }
}

extension ParakeetRecognizer: SpeechRecognizer {
    func transcribe(_ samples: [Float], language: String?) throws -> SpeechModelWire.Transcription {
        try transcribe(samples)
    }
}

/// Loads one model at a time and answers each framed request over stdin and stdout.
@main
enum SpeechModelHelper {
    static func main() {
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        guard fcntl(output.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { exit(1) }
        var recognizer: (any SpeechRecognizer)?
        var loaded: SpeechModel?
        do {
            while let request = try PipeFraming.read(
                SpeechModelWire.Request.self, from: input, maximum: SpeechModelWire.maximumMessageBytes)
            {
                try SpeechTensor.checkParent()
                guard (1...SpeechModelWire.maximumSamples).contains(request.sampleCount),
                    request.directory.isFileURL
                else {
                    throw SpeechInferenceError.invalidAudio
                }
                if loaded != request.model {
                    recognizer = nil
                    loaded = nil
                    do {
                        recognizer = try autoreleasepool { () throws -> any SpeechRecognizer in
                            request.model.isQwen
                                ? try QwenRecognizer(directory: request.directory)
                                : try ParakeetRecognizer(directory: request.directory, model: request.model)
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
                        let transcription = try recognizer.transcribe(samples, language: request.language)
                        try PipeFraming.write(
                            SpeechModelWire.Response(
                                id: request.id, status: .result, transcription: transcription),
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
}
