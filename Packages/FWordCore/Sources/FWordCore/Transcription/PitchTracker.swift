import Foundation

/// One analysis frame of a recording.
public struct PitchFrame: Sendable, Hashable {
    /// Seconds from the start of the recording (centre of the analysis window).
    public var time: Double
    /// Fundamental frequency in Hz, or nil when no clear pitch was found.
    public var frequency: Double?
    /// Periodicity, 0...1 (1 - YIN aperiodicity). High for clean tones.
    public var confidence: Double
    /// Root-mean-square level of the window (linear, full scale = 1).
    public var rms: Double

    public init(time: Double, frequency: Double?, confidence: Double, rms: Double) {
        self.time = time
        self.frequency = frequency
        self.confidence = confidence
        self.rms = rms
    }

    /// Continuous MIDI pitch (69 = A4 = 440 Hz).
    public var midi: Double? { frequency.map { 69 + 12 * log2($0 / 440) } }
    public var levelDB: Double { 20 * log10(max(rms, 1e-9)) }
}

/// Monophonic pitch tracker based on the YIN algorithm (de Cheveigné & Kawahara, 2002).
/// Works on any sample rate: audio is low-passed and resampled to `analysisRate` first.
public struct PitchTracker: Sendable {
    public static let analysisRate = 11_025.0

    /// Lowest detectable fundamental (Hz). Low E on a guitar is 82 Hz; Drop D 73 Hz.
    public var minFrequency = 60.0
    /// Highest detectable fundamental (Hz). The 24th fret of the high E string is 1,319 Hz.
    public var maxFrequency = 1_500.0
    /// YIN absolute threshold: the first dip below it is taken as the period.
    public var threshold = 0.15
    /// Frames whose best dip is above this are reported as unpitched.
    public var unvoicedAbove = 0.45
    /// Analysis window in samples at `analysisRate` (512 ≈ 46 ms).
    public var windowSize = 512
    /// Hop between frames at `analysisRate` (64 ≈ 5.8 ms).
    public var hop = 64
    /// Windows quieter than this (linear RMS) are not analysed (−66 dBFS).
    public var silenceRMS = 0.0005

    public init() {}

    public var frameDuration: Double { Double(hop) / Self.analysisRate }

    /// Low-pass filters (when downsampling) and linearly resamples mono audio.
    public static func resample(_ samples: [Float], from rate: Double, to target: Double) -> [Float] {
        guard rate > 0, target > 0, abs(rate - target) > 0.5, !samples.isEmpty else { return samples }
        var x = samples
        if target < rate {
            var f1 = Biquad(.lowpass, frequency: target * 0.42, q: 0.707, sampleRate: rate)
            var f2 = Biquad(.lowpass, frequency: target * 0.42, q: 0.707, sampleRate: rate)
            for i in x.indices { x[i] = Float(f2.process(f1.process(Double(x[i])))) }
        }
        let ratio = rate / target
        let n = Int(Double(x.count) / ratio)
        guard n > 0 else { return [] }
        var out = [Float](repeating: 0, count: n)
        x.withUnsafeBufferPointer { src in
            for i in 0..<n {
                let pos = Double(i) * ratio
                let j = Int(pos)
                let frac = Float(pos - Double(j))
                let a = src[j]
                let b = j + 1 < src.count ? src[j + 1] : a
                out[i] = a + (b - a) * frac
            }
        }
        return out
    }

    /// Analyses a whole recording (mono samples, any rate).
    public func analyze(_ samples: [Float], sampleRate: Double) -> [PitchFrame] {
        let x = Self.resample(samples, from: sampleRate, to: Self.analysisRate)
        return analyzeAtAnalysisRate(x, timeOffset: 0)
    }

    /// Pitch of a short buffer (for live display while recording). Uses the last window of the buffer.
    public func estimateLatest(_ samples: [Float], sampleRate: Double) -> PitchFrame? {
        let x = Self.resample(samples, from: sampleRate, to: Self.analysisRate)
        let (minLag, maxLag) = lags
        guard x.count >= windowSize + maxLag + 1 else { return nil }
        var d = [Double](repeating: 0, count: maxLag + 2)
        var cmnd = d
        let start = x.count - windowSize - maxLag - 1
        return x.withUnsafeBufferPointer { estimate($0, start: start, minLag: minLag, maxLag: maxLag, d: &d, cmnd: &cmnd) }
    }

    private var lags: (Int, Int) {
        let sr = Self.analysisRate
        return (max(2, Int(sr / maxFrequency)), Int((sr / minFrequency).rounded(.up)))
    }

    func analyzeAtAnalysisRate(_ x: [Float], timeOffset: Double) -> [PitchFrame] {
        let (minLag, maxLag) = lags
        guard x.count >= windowSize + maxLag + 1 else { return [] }
        var frames: [PitchFrame] = []
        frames.reserveCapacity((x.count - windowSize - maxLag) / hop + 1)
        var d = [Double](repeating: 0, count: maxLag + 2)
        var cmnd = d
        x.withUnsafeBufferPointer { buf in
            var start = 0
            while start + windowSize + maxLag + 1 <= buf.count {
                var f = estimate(buf, start: start, minLag: minLag, maxLag: maxLag, d: &d, cmnd: &cmnd)
                f.time += timeOffset
                frames.append(f)
                start += hop
            }
        }
        return frames
    }

    private func estimate(_ x: UnsafeBufferPointer<Float>, start: Int, minLag: Int, maxLag: Int, d: inout [Double], cmnd: inout [Double]) -> PitchFrame {
        let W = windowSize
        let time = (Double(start) + Double(W) / 2) / Self.analysisRate
        var energy = 0.0
        for j in 0..<W { let v = Double(x[start + j]); energy += v * v }
        let rms = (energy / Double(W)).squareRoot()
        guard rms >= silenceRMS else { return PitchFrame(time: time, frequency: nil, confidence: 0, rms: rms) }

        // Difference function d(τ) and cumulative mean normalised difference d'(τ).
        d[0] = 0
        for tau in 1...maxLag {
            var sum = 0.0
            for j in 0..<W {
                let diff = Double(x[start + j]) - Double(x[start + j + tau])
                sum += diff * diff
            }
            d[tau] = sum
        }
        var running = 0.0
        cmnd[0] = 1
        for tau in 1...maxLag {
            running += d[tau]
            cmnd[tau] = running > 0 ? d[tau] * Double(tau) / running : 1
        }

        // First dip under the threshold, followed to its local minimum; otherwise the global minimum.
        var best = -1
        var tau = minLag
        while tau <= maxLag {
            if cmnd[tau] < threshold {
                while tau + 1 <= maxLag && cmnd[tau + 1] < cmnd[tau] { tau += 1 }
                best = tau
                break
            }
            tau += 1
        }
        if best < 0 {
            best = minLag
            for t in minLag...maxLag where cmnd[t] < cmnd[best] { best = t }
        }
        let aperiodicity = cmnd[best]
        let confidence = max(0, min(1, 1 - aperiodicity))
        guard aperiodicity <= unvoicedAbove else { return PitchFrame(time: time, frequency: nil, confidence: confidence, rms: rms) }

        // Parabolic interpolation around the dip for sub-sample period accuracy.
        var period = Double(best)
        if best > 1 && best < maxLag {
            let a = cmnd[best - 1], b = cmnd[best], c = cmnd[best + 1]
            let denom = a - 2 * b + c
            if abs(denom) > 1e-12 { period += 0.5 * (a - c) / denom }
        }
        let f0 = Self.analysisRate / period
        guard f0 >= minFrequency * 0.97 && f0 <= maxFrequency * 1.03 else {
            return PitchFrame(time: time, frequency: nil, confidence: confidence, rms: rms)
        }
        return PitchFrame(time: time, frequency: f0, confidence: confidence, rms: rms)
    }
}
