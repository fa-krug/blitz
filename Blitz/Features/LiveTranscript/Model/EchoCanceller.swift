import Accelerate
import Foundation

/// Takes out of the microphone what the speakers played, with the system tap as the reference.
struct EchoCanceller {
    static let sampleRate = 16_000
    static let blockSize = 256
    /// 192 ms of echo after the aligned delay: a laptop's reverberant tail.
    static let partitions = 12
    /// The longest speaker-to-microphone delay looked for.
    static let maximumDelay = 12_800
    /// Before a delay is measured, the tap is assumed this far ahead of its echo.
    static let initialDelay = 2_400
    /// The aligned delay sits this far into the filter, so a wobbling estimate stays inside it.
    static let delayMargin = 480
    /// Microphone audio waits at most this long for the tap before going through unfiltered.
    static let referencePatience = 8_000

    private static let fftSize = 2 * blockSize
    private static let half = blockSize
    /// Over this the tap is playing something, and the filter learns from it.
    private static let activeLevel: Float = 1e-6
    private static let stepSize: Float = 0.5
    /// The leftover echo is overestimated this much, since letting some through costs words.
    private static let residualEcho: Float = 2
    /// The deepest a band is turned down: enough to sink an echo below recognition.
    private static let gainFloor: Float = 0.06
    /// What is left under this share of the echo just removed is echo too: nobody here is talking.
    private static let nearSpeech: Float = 0.25
    /// The microphone stands 3 dB over the predicted echo once someone here talks over it.
    private static let overEcho: Float = 2
    /// Once someone here talks, 320 ms stay open, so a word's soft end is not cut.
    private static let hangover = 20
    /// Blocks held back so a word's first syllable opens with it, before the evidence built up.
    private static let lookahead = 5
    /// A distorting speaker leaves more than the filter can model; talk stands this far over it.
    private static let overLeftover: Float = 9

    private let forward: vDSP.DiscreteFourierTransform<Float>
    private let inverse: vDSP.DiscreteFourierTransform<Float>
    private let window: [Float]
    private var delays: DelayEstimator

    private var near: [Float] = []
    /// Session index of `near[0]`.
    private var nearStart = 0
    /// The last second of microphone blocks, which the delay is measured on.
    private var nearHistory: [Float] = []
    private var sinceEstimate = 0
    private var reference: [Float] = []
    /// Session index of `reference[0]`; nil until the tap's first audio is placed.
    private var referenceStart: Int?
    private(set) var delay: Int

    private var history: [Spectrum]
    private var foreground: [Spectrum]
    private var background: [Spectrum]
    private var foregroundError: Float = 0
    private var backgroundError: Float = 0
    /// Set once the filter takes 10 dB off; before that every remainder is echo still to learn.
    private var trained = false
    private var microphoneLevel: Float = 0
    private var remainderLevel: Float = 0
    /// How much of the predicted echo the filter leaves behind, measured while only the call talks.
    private var leakage: Float = 1
    private var constrained = 0

    private var previousError = [Float](repeating: 0, count: blockSize)
    private var previousEcho = [Float](repeating: 0, count: blockSize)
    private var overlap = [Float](repeating: 0, count: blockSize)
    private var echoPower: Spectrum
    private var gains: Spectrum
    private var openBlocks = 0
    /// The overlap-add hands out the previous block, so its mute decision waits one block too.
    private var mutesPrevious = false
    /// Smoothed over a few blocks, since one block's ratio swings with every syllable.
    private var heardRemainder: Float = 0
    private var heardEcho: Float = 0
    /// The usual remainder over the echo removed, in dB: a low quantile while the call plays.
    private var leftover: Float = -6
    private var held: [(samples: [Float], isOpen: Bool)] = []
    private var received = 0
    private var delivered = 0

    init?() {
        guard
            let forward = try? vDSP.DiscreteFourierTransform(
                count: Self.fftSize, direction: .forward, transformType: .complexReal,
                ofType: Float.self),
            let inverse = try? vDSP.DiscreteFourierTransform(
                count: Self.fftSize, direction: .inverse, transformType: .complexReal,
                ofType: Float.self),
            let delays = DelayEstimator()
        else { return nil }
        self.forward = forward
        self.inverse = inverse
        self.delays = delays
        delay = Self.initialDelay
        window = (0..<Self.fftSize).map {
            sqrt(0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(Self.fftSize)))
        }
        history = Array(repeating: .zero, count: Self.partitions)
        foreground = history
        background = history
        echoPower = .zero
        gains = Spectrum(repeating: 1)
    }

    /// The tap's audio, placed on the session clock once by its first sample's index.
    mutating func appendReference(_ samples: [Float], startingAt index: @autoclosure () -> Int) {
        if referenceStart == nil { referenceStart = index() }
        reference += samples
        let keep = Self.maximumDelay + Self.partitions * Self.blockSize + 4 * Self.blockSize
        if reference.count > keep + Self.referencePatience {
            let drop = reference.count - keep
            reference.removeFirst(drop)
            referenceStart? += drop
        }
    }

    /// The microphone's audio; returns as many cleaned samples as whole blocks allow, in order.
    mutating func appendNear(_ samples: [Float]) -> [Float] {
        near += samples
        received += samples.count
        var output: [Float] = []
        while near.count >= Self.blockSize, referenceCovers(nearStart + Self.blockSize) {
            output += process(Array(near.prefix(Self.blockSize)))
            near.removeFirst(Self.blockSize)
            nearStart += Self.blockSize
        }
        return deliver(output)
    }

    /// Never more than came in, so the output keeps the microphone's sample count.
    private mutating func deliver(_ output: [Float]) -> [Float] {
        let kept = Array(output.prefix(received - delivered))
        delivered += kept.count
        return kept
    }

    /// Whatever is still waiting, run through as if the tap had gone quiet.
    mutating func finish() -> [Float] {
        var output: [Float] = []
        while !near.isEmpty {
            let count = min(Self.blockSize, near.count)
            let block = Array(near.prefix(count)) + [Float](repeating: 0, count: Self.blockSize - count)
            output += process(block)
            near.removeFirst(count)
            nearStart += count
        }
        output += held.flatMap { $0.isOpen ? $0.samples : [Float](repeating: 0, count: Self.blockSize) }
        held = []
        return deliver(output)
    }

    /// The tap is late or silent; past the patience the microphone goes on without it.
    private func referenceCovers(_ end: Int) -> Bool {
        if near.count > Self.referencePatience { return true }
        guard let referenceStart else { return false }
        return referenceStart + reference.count >= end - aligned
    }

    private var aligned: Int { max(0, delay - Self.delayMargin) }

    private func referenceSamples(from start: Int, count: Int) -> [Float] {
        guard let referenceStart else { return [Float](repeating: 0, count: count) }
        return (start..<start + count).map { index in
            let offset = index - referenceStart
            return offset >= 0 && offset < reference.count ? reference[offset] : 0
        }
    }

    private mutating func process(_ block: [Float]) -> [Float] {
        measureDelay(after: block)
        let start = nearStart - aligned
        let frame = referenceSamples(from: start - Self.blockSize, count: Self.fftSize)
        history.removeLast()
        history.insert(transform(frame), at: 0)
        let active = vDSP.meanSquare(frame[Self.blockSize...]) > Self.activeLevel

        let foregroundEcho = echo(through: foreground)
        let backgroundEcho = echo(through: background)
        let error = vDSP.subtract(block, foregroundEcho)
        let backgroundResidual = vDSP.subtract(block, backgroundEcho)
        foregroundError = 0.7 * foregroundError + 0.3 * vDSP.meanSquare(error)
        backgroundError = 0.7 * backgroundError + 0.3 * vDSP.meanSquare(backgroundResidual)
        if active {
            // Someone talking here would be learned too, so the learner slows until they stop.
            microphoneLevel = 0.95 * microphoneLevel + 0.05 * vDSP.meanSquare(block)
            remainderLevel = 0.95 * remainderLevel + 0.05 * vDSP.meanSquare(error)
            trained = trained || microphoneLevel > 10 * remainderLevel
            let predicted = vDSP.meanSquare(foregroundEcho)
            // A stale filter leaves a loud remainder too; only a microphone over its echo is talk.
            let talking =
                trained && vDSP.meanSquare(error) >= Self.nearSpeech * predicted
                && vDSP.meanSquare(block) >= Self.overEcho * predicted
            adaptBackground(toward: backgroundResidual, slowly: talking)
            if !talking, predicted > Self.activeLevel {
                leakage = 0.9 * leakage + 0.1 * min(1, vDSP.meanSquare(error) / predicted)
            }
            if backgroundError < (talking ? 0.3 : 0.6) * foregroundError {
                foreground = background
                foregroundError = backgroundError
            } else if foregroundError < 0.3 * backgroundError {
                background = foreground
                backgroundError = foregroundError
            }
        }
        return suppress(error, echo: foregroundEcho, active: active)
    }

    /// Every quarter second, the last second of microphone against the tap up to the longest delay.
    private mutating func measureDelay(after block: [Float]) {
        nearHistory += block
        if nearHistory.count > DelayEstimator.span { nearHistory.removeFirst(nearHistory.count - DelayEstimator.span) }
        sinceEstimate += 1
        guard sinceEstimate >= DelayEstimator.everyBlocks, nearHistory.count == DelayEstimator.span
        else { return }
        sinceEstimate = 0
        let end = nearStart + Self.blockSize
        let tap = referenceSamples(
            from: end - DelayEstimator.span - Self.maximumDelay,
            count: DelayEstimator.span + Self.maximumDelay)
        guard let measured = delays.estimate(near: nearHistory, reference: tap),
            abs(measured - delay) > Self.delayMargin / 2
        else { return }
        delay = measured
        reset()
    }

    private mutating func reset() {
        foreground = Array(repeating: .zero, count: Self.partitions)
        background = foreground
        foregroundError = 0
        backgroundError = 0
        trained = false
        microphoneLevel = 0
        remainderLevel = 0
        leakage = 1
    }

    private func echo(through filter: [Spectrum]) -> [Float] {
        var sum = Spectrum.zero
        for (weights, input) in zip(filter, history) { sum.add(weights.multiplied(by: input)) }
        return Array(inverseTransform(sum)[Self.blockSize...])
    }

    /// Partitioned-block NLMS, normalised by the tap's power across the filter's span.
    private mutating func adaptBackground(toward residual: [Float], slowly: Bool) {
        let error = transform([Float](repeating: 0, count: Self.blockSize) + residual)
        var power = Spectrum.zero
        for input in history { power.add(input.power) }
        let regularisation = power.mean * 0.01 + 1e-6
        let step = error.scaled(by: power.reciprocals(plus: regularisation))
            .scaled(Self.stepSize / (slowly ? 8 : 1))
        for index in background.indices {
            background[index].add(history[index].conjugated.multiplied(by: step))
        }
        // One partition a block is kept causal, which a frequency-domain update would let drift.
        let partition = constrained % Self.partitions
        var impulse = inverseTransform(background[partition])
        for index in Self.blockSize..<Self.fftSize { impulse[index] = 0 }
        background[partition] = transform(impulse)
        constrained += 1
    }

    /// A Wiener-like gain per band against the echo the filter predicted, overlap-added back.
    private mutating func suppress(_ error: [Float], echo: [Float], active: Bool) -> [Float] {
        let errorFrame = vDSP.multiply(previousError + error, window)
        let echoFrame = vDSP.multiply(previousEcho + echo, window)
        previousError = error
        previousEcho = echo
        let errorSpectrum = transform(errorFrame)
        let echoEstimate = transform(echoFrame).power.scaled(Self.residualEcho * leakage)
        echoPower = echoPower.decayed(toward: echoEstimate)
        let target = active || echoPower.mean > 1e-9
            ? errorSpectrum.power.gains(against: echoPower, floor: Self.gainFloor)
            : Spectrum(repeating: 1)
        gains = gains.smoothed(toward: target)
        let frame = vDSP.multiply(inverseTransform(errorSpectrum.scaled(by: gains)), window)
        let output = vDSP.add(overlap, frame[..<Self.blockSize])
        overlap = Array(frame[Self.blockSize...])
        held.append((output, !mutesPrevious))
        mutesPrevious = mutes(error: error, echo: echo)
        if !mutesPrevious {
            for index in held.indices { held[index].isOpen = true }
        }
        guard held.count > Self.lookahead else { return [] }
        let (samples, isOpen) = held.removeFirst()
        return isOpen ? samples : [Float](repeating: 0, count: Self.blockSize)
    }

    /// Only the call's leftover goes silent: a model hears words of its own in a faint remainder.
    private mutating func mutes(error: [Float], echo: [Float]) -> Bool {
        let removed = vDSP.meanSquare(echo)
        // The room rings on after the tap's words, so a pause in the call is still echo.
        guard removed > Self.activeLevel else {
            openBlocks = Self.hangover
            return false
        }
        heardRemainder = 0.8 * heardRemainder + 0.2 * vDSP.meanSquare(error)
        heardEcho = 0.8 * heardEcho + 0.2 * removed
        let ratio = 10 * log10(max(heardRemainder / heardEcho, 1e-6))
        leftover += ratio > leftover ? 0.02 : -0.2
        if ratio >= max(10 * log10(Self.nearSpeech), leftover + Self.overLeftover) {
            openBlocks = Self.hangover
            return false
        }
        openBlocks = max(0, openBlocks - 1)
        return openBlocks == 0
    }

    private func transform(_ samples: [Float]) -> Spectrum {
        var even = [Float](repeating: 0, count: Self.half)
        var odd = even
        for index in 0..<Self.half {
            even[index] = samples[2 * index]
            odd[index] = samples[2 * index + 1]
        }
        var spectrum = Spectrum.zero
        forward.transform(
            inputReal: even, inputImaginary: odd, outputReal: &spectrum.real,
            outputImaginary: &spectrum.imaginary)
        return spectrum
    }

    private func inverseTransform(_ spectrum: Spectrum) -> [Float] {
        var even = [Float](repeating: 0, count: Self.half)
        var odd = even
        inverse.transform(
            inputReal: spectrum.real, inputImaginary: spectrum.imaginary, outputReal: &even,
            outputImaginary: &odd)
        var samples = [Float](repeating: 0, count: Self.fftSize)
        let scale = 1 / Float(2 * Self.fftSize)
        for index in 0..<Self.half {
            samples[2 * index] = even[index] * scale
            samples[2 * index + 1] = odd[index] * scale
        }
        return samples
    }
}

/// A real transform's packed spectrum: bin 0 holds DC in `real` and Nyquist in `imaginary`.
private struct Spectrum {
    var real: [Float]
    var imaginary: [Float]

    static let zero = Spectrum(repeating: 0)

    init(repeating value: Float) {
        real = [Float](repeating: value, count: EchoCanceller.blockSize)
        imaginary = real
    }

    var conjugated: Spectrum {
        var result = self
        result.imaginary = vDSP.negative(imaginary)
        result.imaginary[0] = imaginary[0]
        return result
    }

    /// Per-bin power, DC and Nyquist each in their own slot of bin 0.
    var power: Spectrum {
        var result = Spectrum.zero
        result.real = vDSP.add(vDSP.square(real), vDSP.square(imaginary))
        result.real[0] = real[0] * real[0]
        result.imaginary = result.real
        result.imaginary[0] = imaginary[0] * imaginary[0]
        return result
    }

    var mean: Float { vDSP.mean(real) }

    func multiplied(by other: Spectrum) -> Spectrum {
        var result = Spectrum.zero
        result.real = vDSP.subtract(
            vDSP.multiply(real, other.real), vDSP.multiply(imaginary, other.imaginary))
        result.imaginary = vDSP.add(
            vDSP.multiply(real, other.imaginary), vDSP.multiply(imaginary, other.real))
        result.real[0] = real[0] * other.real[0]
        result.imaginary[0] = imaginary[0] * other.imaginary[0]
        return result
    }

    /// Scaled per bin by a power-shaped spectrum (its `real` lane, Nyquist in `imaginary[0]`).
    func scaled(by gains: Spectrum) -> Spectrum {
        var result = self
        result.real = vDSP.multiply(real, gains.real)
        result.imaginary = vDSP.multiply(imaginary, gains.real)
        result.imaginary[0] = imaginary[0] * gains.imaginary[0]
        return result
    }

    func scaled(_ factor: Float) -> Spectrum {
        var result = self
        result.real = vDSP.multiply(factor, real)
        result.imaginary = vDSP.multiply(factor, imaginary)
        return result
    }

    mutating func add(_ other: Spectrum) {
        real = vDSP.add(real, other.real)
        imaginary = vDSP.add(imaginary, other.imaginary)
    }

    func reciprocals(plus regularisation: Float) -> Spectrum {
        var result = self
        result.real = real.map { 1 / ($0 + regularisation) }
        result.imaginary = imaginary.map { 1 / ($0 + regularisation) }
        return result
    }

    /// A power estimate that follows a rise at once and lets the reverberant tail die away.
    func decayed(toward estimate: Spectrum) -> Spectrum {
        var result = self
        result.real = zip(real, estimate.real).map { max($1, 0.6 * $0) }
        result.imaginary = zip(imaginary, estimate.imaginary).map { max($1, 0.6 * $0) }
        return result
    }

    func gains(against echo: Spectrum, floor: Float) -> Spectrum {
        var result = self
        result.real = zip(real, echo.real).map { max(floor, 1 - $1 / ($0 + 1e-10)) }
        result.imaginary = zip(imaginary, echo.imaginary).map { max(floor, 1 - $1 / ($0 + 1e-10)) }
        return result
    }

    /// Gains fall fast, so an echo onset is caught, and recover over a few blocks.
    func smoothed(toward target: Spectrum) -> Spectrum {
        var result = self
        result.real = zip(real, target.real).map { $1 < $0 ? $1 : 0.5 * $0 + 0.5 * $1 }
        result.imaginary = zip(imaginary, target.imaginary).map { $1 < $0 ? $1 : 0.5 * $0 + 0.5 * $1 }
        return result
    }
}

/// Finds how far the echo trails the tap: GCC-PHAT at 4 kHz, which a voice's pitch cannot fool.
private struct DelayEstimator {
    /// One second of microphone, at the full rate.
    static let span = EchoCanceller.sampleRate
    static let everyBlocks = 16
    private static let decimation = 4
    private static let maximumLag = EchoCanceller.maximumDelay / decimation
    private static let fftSize = 8_192
    /// A correlation peak this many times the average is a delay, not chance.
    private static let confidence: Float = 8
    /// −40 dBFS: the tap is playing a voice, not just a call's background noise.
    private static let audible: Float = 1e-4

    private let forward: vDSP.DiscreteFourierTransform<Float>
    private let inverse: vDSP.DiscreteFourierTransform<Float>
    /// Recent lags; a delay changes only when enough of them agree, so one odd peak never does.
    private var candidates: [Int] = []
    private static let agreeing = 3
    /// Two seconds: a jump away from a known delay, as when output moves to Bluetooth, is rare.
    private static let agreeingJump = 8
    private var known: Int?

    init?() {
        guard
            let forward = try? vDSP.DiscreteFourierTransform(
                count: Self.fftSize, direction: .forward, transformType: .complexReal,
                ofType: Float.self),
            let inverse = try? vDSP.DiscreteFourierTransform(
                count: Self.fftSize, direction: .inverse, transformType: .complexReal,
                ofType: Float.self)
        else { return nil }
        self.forward = forward
        self.inverse = inverse
    }

    /// `reference` starts the longest delay before `near`; a delay in samples once two agree.
    mutating func estimate(near: [Float], reference: [Float]) -> Int? {
        guard vDSP.meanSquare(reference) > Self.audible, vDSP.meanSquare(near) > 1e-7,
            let lag = correlate(Self.decimate(near), Self.decimate(reference))
        else { return nil }
        candidates = Array((candidates + [lag]).suffix(Self.agreeingJump))
        let isJump = known.map { abs($0 - lag) * Self.decimation > 2 * EchoCanceller.delayMargin } ?? false
        let needed = Array(candidates.suffix(isJump ? Self.agreeingJump : Self.agreeing))
        guard needed.count == (isJump ? Self.agreeingJump : Self.agreeing),
            let low = needed.min(), let high = needed.max(), high - low <= 8
        else { return nil }
        let agreed = needed.sorted()[needed.count / 2]
        known = agreed
        return agreed * Self.decimation
    }

    /// The lag where the near span best matches the reference, if the peak stands out.
    private func correlate(_ near: [Float], _ reference: [Float]) -> Int? {
        let nearSpectrum = transform(near)
        let referenceSpectrum = transform(reference)
        let half = Self.fftSize / 2
        var real = [Float](repeating: 0, count: half)
        var imaginary = real
        for bin in 1..<half {
            let a = (referenceSpectrum.0[bin], referenceSpectrum.1[bin])
            let b = (nearSpectrum.0[bin], -nearSpectrum.1[bin])
            let product = (a.0 * b.0 - a.1 * b.1, a.0 * b.1 + a.1 * b.0)
            let magnitude = sqrt(product.0 * product.0 + product.1 * product.1) + 1e-9
            real[bin] = product.0 / magnitude
            imaginary[bin] = product.1 / magnitude
        }
        var even = real
        var odd = imaginary
        inverse.transform(
            inputReal: real, inputImaginary: imaginary, outputReal: &even, outputImaginary: &odd)
        let correlation = (0...Self.maximumLag).map { shift in
            shift.isMultiple(of: 2) ? even[shift / 2] : odd[shift / 2]
        }
        let mean = vDSP.mean(correlation.map(abs)) + 1e-9
        guard let peak = correlation.indices.max(by: { correlation[$0] < correlation[$1] }),
            correlation[peak] > Self.confidence * mean
        else { return nil }
        // Shift k pairs reference[i + k] with near[i], and the reference starts maximumLag early.
        return Self.maximumLag - peak
    }

    private func transform(_ samples: [Float]) -> ([Float], [Float]) {
        let padded = samples + [Float](repeating: 0, count: Self.fftSize - samples.count)
        let half = Self.fftSize / 2
        var even = [Float](repeating: 0, count: half)
        var odd = even
        for index in 0..<half {
            even[index] = padded[2 * index]
            odd[index] = padded[2 * index + 1]
        }
        var real = even
        var imaginary = odd
        forward.transform(
            inputReal: even, inputImaginary: odd, outputReal: &real, outputImaginary: &imaginary)
        return (real, imaginary)
    }

    private static func decimate(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count - decimation + 1, by: decimation).map {
            (samples[$0] + samples[$0 + 1] + samples[$0 + 2] + samples[$0 + 3]) / Float(decimation)
        }
    }
}
