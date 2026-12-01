import Accelerate
import Foundation

/// Mel-cepstral coefficients of 16 kHz mono audio, one frame per 10 ms, which differ by voice.
struct VoiceFeatureExtractor {
    struct Frame: Sendable {
        let coefficients: [Float]
        /// dBFS of the frame before pre-emphasis, which would lift hiss towards the voice.
        let level: Float
    }

    static let sampleRate = 16_000.0
    static let frameLength = 400
    static let hop = 160
    static let frameDuration: Duration = .milliseconds(10)
    /// c0 is loudness rather than voice, so the cepstrum starts at c1.
    static let coefficientCount = 19
    private static let fftSize = 512
    private static let melBands = 40
    private static let lowestFrequency = 80.0
    private static let highestFrequency = 7_600.0
    private static let preEmphasis: Float = 0.97

    private let dft: vDSP.DiscreteFourierTransform<Float>
    private let window: [Float]
    private let filters: [[Float]]
    private let cosines: [[Float]]
    private var pending: [Float] = []
    private var raw: [Float] = []
    private var lastSample: Float = 0

    init?() {
        guard
            let dft = try? vDSP.DiscreteFourierTransform(
                count: Self.fftSize, direction: .forward, transformType: .complexReal,
                ofType: Float.self)
        else { return nil }
        self.dft = dft
        window = vDSP.window(
            ofType: Float.self, usingSequence: .hamming, count: Self.frameLength, isHalfWindow: false)
        filters = Self.melFilters()
        cosines = (1...Self.coefficientCount).map { coefficient in
            (0..<Self.melBands).map { band in
                Float(cos(Double.pi * Double(coefficient) * (Double(band) + 0.5) / Double(Self.melBands)))
            }
        }
    }

    /// Keeps the tail that does not fill a frame yet for the next call.
    mutating func append(_ samples: [Float]) -> [Frame] {
        pending.reserveCapacity(pending.count + samples.count)
        raw += samples
        for sample in samples {
            pending.append(sample - Self.preEmphasis * lastSample)
            lastSample = sample
        }
        var frames: [Frame] = []
        var offset = 0
        while offset + Self.frameLength <= pending.count {
            frames.append(
                frame(
                    pending[offset..<offset + Self.frameLength],
                    raw: raw[offset..<offset + Self.frameLength]))
            offset += Self.hop
        }
        pending.removeFirst(offset)
        raw.removeFirst(offset)
        return frames
    }

    private func frame(_ samples: ArraySlice<Float>, raw: ArraySlice<Float>) -> Frame {
        let windowed = vDSP.multiply(samples, window)
        let level = 10 * log10(vDSP.meanSquare(vDSP.multiply(raw, window)) + 1e-12)
        let half = Self.fftSize / 2
        // A real transform takes even samples as the real part and odd ones as the imaginary part.
        var even = [Float](repeating: 0, count: half)
        var odd = [Float](repeating: 0, count: half)
        for index in 0..<Self.frameLength {
            if index.isMultiple(of: 2) {
                even[index / 2] = windowed[index]
            } else {
                odd[index / 2] = windowed[index]
            }
        }
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        dft.transform(
            inputReal: even, inputImaginary: odd, outputReal: &real, outputImaginary: &imaginary)
        // Bin 0's imaginary slot holds the Nyquist term, which no filter reaches.
        var power = vDSP.add(vDSP.square(real), vDSP.square(imaginary))
        power[0] = real[0] * real[0]
        let mel = filters.map { log(vDSP.dot($0, power) + 1e-10) }
        let coefficients = cosines.map { vDSP.dot($0, mel) }
        return Frame(coefficients: coefficients, level: level)
    }

    private static func melFilters() -> [[Float]] {
        func mel(_ hertz: Double) -> Double { 2_595 * log10(1 + hertz / 700) }
        func hertz(_ mel: Double) -> Double { 700 * (pow(10, mel / 2_595) - 1) }
        let bins = fftSize / 2
        let low = mel(lowestFrequency)
        let high = mel(highestFrequency)
        let edges = (0...melBands + 1).map {
            hertz(low + (high - low) * Double($0) / Double(melBands + 1)) * Double(fftSize) / sampleRate
        }
        return (0..<melBands).map { band in
            let (left, center, right) = (edges[band], edges[band + 1], edges[band + 2])
            return (0..<bins).map { bin in
                let position = Double(bin)
                if position <= left || position >= right { return 0 }
                return Float(
                    position < center
                        ? (position - left) / (center - left) : (right - position) / (right - center))
            }
        }
    }
}
