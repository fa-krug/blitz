import AVFoundation
import CoreAudio

/// Everything macOS plays except Blitz itself, through a private Core Audio process tap.
@MainActor
final class SystemAudioStream {
    enum Failure: LocalizedError {
        case noOutputDevice
        case tapUnavailable
        case formatUnsupported
        case deviceUnavailable
        case captureUnavailable

        var errorDescription: String? {
            switch self {
            case .noOutputDevice: "No audio output device is available."
            case .tapUnavailable: "Couldn’t listen to system audio."
            case .formatUnsupported: "System audio is in a format Blitz can’t read."
            case .deviceUnavailable: "Couldn’t set up recording of system audio."
            case .captureUnavailable: "Couldn’t start recording system audio."
            }
        }
    }

    /// What has been made so far; `close` undoes it in reverse, whichever step failed.
    private struct Session: Sendable {
        let tap: AudioHardwareTap
        var device: AudioHardwareAggregateDevice?
        var ioProc: AudioDeviceIOProcID?
    }

    private static let name = "Blitz Live Transcript"
    /// Core Audio runs the IO block here; without a queue it runs on the real-time IO thread.
    nonisolated private static let ioQueue = DispatchQueue(
        label: "de.fa-krug.blitz.system-audio", qos: .userInitiated)

    private let onBuffer: @Sendable (AVAudioPCMBuffer) -> Void
    private var session: Session?
    private var isStarting = false

    /// Called on Core Audio's queue with a buffer in the tap's own format, usually stereo.
    init(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        self.onBuffer = onBuffer
    }

    isolated deinit {
        if let session { Self.close(session) }
    }

    var isRunning: Bool { session != nil }

    /// The first start asks for System Audio Recording; a denial is silent, never an error.
    func start() async throws {
        guard session == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let onBuffer = onBuffer
        let name = Self.name
        let opened = try await Task.detached(priority: .userInitiated) {
            try Self.open(named: name, onBuffer: onBuffer)
        }.value
        guard isStarting else {
            await Task.detached { Self.close(opened) }.value
            throw CancellationError()
        }
        session = opened
    }

    /// Safe to call twice, and during `start()`, which then throws `CancellationError`.
    func stop() async {
        isStarting = false
        guard let session else { return }
        self.session = nil
        await Task.detached(priority: .userInitiated) { Self.close(session) }.value
    }

    nonisolated private static func open(
        named name: String, onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) throws -> Session {
        let system = AudioHardwareSystem.shared
        guard let output = try? system.defaultOutputDevice, let outputUID = try? output.uid else {
            throw Failure.noOutputDevice
        }
        let ownProcess = try? system.process(for: getpid())
        let description = CATapDescription(
            stereoGlobalTapButExcludeProcesses: ownProcess.map { [$0.id] } ?? [])
        description.name = name
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard let tap = try? system.makeProcessTap(description: description) else {
            throw Failure.tapUnavailable
        }
        var session = Session(tap: tap)
        do {
            guard var streamDescription = try? tap.format,
                let format = AVAudioFormat(streamDescription: &streamDescription)
            else { throw Failure.formatUnsupported }
            let composition: [String: Any] = [
                kAudioAggregateDeviceNameKey: name,
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [
                    [
                        kAudioSubTapDriftCompensationKey: true,
                        kAudioSubTapUIDKey: description.uuid.uuidString
                    ]
                ]
            ]
            guard let device = try? system.makeAggregateDevice(description: composition) else {
                throw Failure.deviceUnavailable
            }
            session.device = device
            let ioProc = try makeIOProc(on: device, format: format, onBuffer: onBuffer)
            session.ioProc = ioProc
            do { try device.start(IOProcID: ioProc) } catch { throw Failure.captureUnavailable }
            return session
        } catch {
            close(session)
            throw error
        }
    }

    nonisolated private static func makeIOProc(
        on device: AudioHardwareAggregateDevice, format: AVAudioFormat,
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) throws -> AudioDeviceIOProcID {
        let tapBuffers = format.isInterleaved ? 1 : Int(format.channelCount)
        let bytesPerFrame = format.streamDescription.pointee.mBytesPerFrame
        var ioProc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&ioProc, device.id, ioQueue) {
            _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard bytesPerFrame > 0, buffers.count >= tapBuffers else { return }
            // The tap's streams follow any inputs of the output device it is clocked by.
            let tapped = buffers[(buffers.count - tapBuffers)...]
            guard let first = tapped.first else { return }
            let frames = first.mDataByteSize / bytesPerFrame
            guard frames > 0, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)
            else { return }
            copy.frameLength = frames
            let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for (from, to) in zip(tapped, target) {
                guard let data = from.mData, let destination = to.mData else { continue }
                destination.copyMemory(
                    from: data, byteCount: Int(min(from.mDataByteSize, to.mDataByteSize)))
            }
            onBuffer(copy)
        }
        guard status == noErr, let ioProc else { throw Failure.deviceUnavailable }
        return ioProc
    }

    /// Stop, IOProc, aggregate, tap: each is still in use by the one made after it.
    nonisolated private static func close(_ session: Session) {
        let system = AudioHardwareSystem.shared
        if let device = session.device {
            if let ioProc = session.ioProc {
                try? device.stop(IOProcID: ioProc)
                AudioDeviceDestroyIOProcID(device.id, ioProc)
            }
            try? system.destroyAggregateDevice(device)
        }
        try? system.destroyProcessTap(session.tap)
    }
}
