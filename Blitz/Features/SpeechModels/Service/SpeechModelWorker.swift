import Foundation

/// One running `SpeechModelHelper`, which holds a loaded model until it is stopped.
final class SpeechModelWorker: Sendable {
    private let process: Process
    private let input: FileHandle
    private let output: FileHandle
    private let exit: ProcessExit
    private let queue = DispatchQueue(label: "de.fa-krug.blitz.speech-model-worker", qos: .userInitiated)

    init(executable: URL = SpeechModelWorker.executable, arguments: [String] = []) throws {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw POSIXError(.EIO)
        }
        self.exit = try process.runObservingExit()
        self.process = process
        self.input = input.fileHandleForWriting
        self.output = output.fileHandleForReading
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
    }

    static var executable: URL {
        Bundle.main.bundleURL.appending(path: "Contents/Helpers/SpeechModelHelper")
    }

    /// The helper's answer to one request; a result that is not one throws.
    func run(
        _ samples: [Float], request: SpeechModelWire.Request,
        onReady: @escaping @MainActor @Sendable () -> Void
    ) async throws -> SpeechModelWire.Response {
        try Task.checkCancellation()
        guard samples.count == request.sampleCount,
            (1...SpeechModelWire.maximumSamples).contains(samples.count)
        else {
            throw SpeechModelWire.Failure.unavailable
        }
        let timeout = 60 + samples.count / SpeechModelWire.sampleRate * 2
        let deadline = Task.detached(priority: .utility) {
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            self.terminate()
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            let responses = AsyncThrowingStream<SpeechModelWire.Response, Error>(
                bufferingPolicy: .bufferingOldest(2)
            ) { continuation in
                queue.async {
                    do {
                        try PipeFraming.write(
                            request, to: self.input, maximum: SpeechModelWire.maximumMessageBytes)
                        guard
                            let ready = try PipeFraming.read(
                                SpeechModelWire.Response.self, from: self.output,
                                maximum: SpeechModelWire.maximumMessageBytes),
                            ready.id == request.id, ready.status == .ready
                        else {
                            throw SpeechModelWire.Failure.unavailable
                        }
                        continuation.yield(ready)
                        try samples.withUnsafeBytes { try self.input.write(contentsOf: $0) }
                        guard
                            let result = try PipeFraming.read(
                                SpeechModelWire.Response.self, from: self.output,
                                maximum: SpeechModelWire.maximumMessageBytes),
                            result.id == request.id, result.status == .result
                        else {
                            throw SpeechModelWire.Failure.unavailable
                        }
                        continuation.yield(result)
                        continuation.finish()
                    } catch {
                        self.terminate()
                        continuation.finish(throwing: error)
                    }
                }
            }
            var result: SpeechModelWire.Response?
            for try await response in responses {
                if response.status == .ready { await onReady() }
                if response.status == .result { result = response }
            }
            try Task.checkCancellation()
            guard let result else { throw SpeechModelWire.Failure.unavailable }
            return result
        } onCancel: {
            self.terminate()
        }
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    func stop() async {
        terminate()
        await withCheckedContinuation { continuation in
            queue.async {
                self.exit.wait()
                try? self.input.close()
                try? self.output.close()
                continuation.resume()
            }
        }
    }
}
