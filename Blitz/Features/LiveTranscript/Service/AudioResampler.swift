import AVFoundation

/// One stream's conversion to a fixed format; a resampler carries state, so keep one per stream.
struct AudioResampler {
    let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) {
        self.format = format
    }

    /// The buffer at the resampler's rate, as plain samples of its first channel.
    mutating func samples(of buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let converted = convert(buffer), let channel = converted.floatChannelData?[0] else {
            return nil
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
    }

    mutating func convert(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if source.format == format { return source }
        if converter?.inputFormat != source.format {
            converter = AVAudioConverter(from: source.format, to: format)
            // A stereo tap carries a call panned to either side; dropping one channel loses it.
            converter?.downmix = true
        }
        guard let converter else { return nil }
        return Self.convert(source, with: converter)
    }

    private static func convert(
        _ source: AVAudioPCMBuffer, with converter: AVAudioConverter
    ) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        // Headroom for the frames a resampler held back from the previous buffer.
        let capacity = AVAudioFrameCount((Double(source.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity)
        else { return nil }
        var supplied = false
        var error: NSError?
        // `.noDataNow` rather than end of stream, so the resampler keeps its tail for the next one.
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            guard !supplied else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return source
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }
}

/// Unchecked because each is a fresh copy, touched only by the task it was handed to.
struct CapturedBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer

    /// Safe on a real-time thread; the source is only valid for the callback that delivered it.
    init?(copying source: AVAudioPCMBuffer) {
        guard source.frameLength > 0,
            let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength)
        else { return nil }
        copy.frameLength = source.frameLength
        let from = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: source.audioBufferList))
        let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (origin, target) in zip(from, to) {
            guard let data = origin.mData, let destination = target.mData else { continue }
            destination.copyMemory(
                from: data, byteCount: Int(min(origin.mDataByteSize, target.mDataByteSize)))
        }
        buffer = copy
    }
}
