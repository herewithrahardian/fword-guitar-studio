import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Open-Unmix (Inria, MIT; Stöter et al., "Open-Unmix – A Reference Implementation for Music Source
/// Separation", JOSS 2019): the `umxhq` vocals model, run on the device in plain Swift to take the
/// singer out of a full-band recording before the lead line is followed.
///
/// The weights are the published `umxhq` vocals weights (Zenodo record 3370489, MIT), converted by
/// `tools/open-unmix/export.py` to `Resources/openunmix-vocals.bin`: the large matrices in float16
/// (measured on the benchmark mixes: same F1 as float32), batch norms folded into the layers before
/// them, and fc1's two channel halves summed because both channels get the same mono recording.
/// The steps are those of openunmix 1.3.0 (`Separator` with `residual=True`, one EM iteration):
///
/// 1. STFT: 4096-point periodic Hann, hop 1024, at 44.1 kHz, centred with reflect padding.
/// 2. The network on the magnitude (bins up to 16 kHz): normalise, fc1 + tanh, three bidirectional
///    LSTM layers (256 per direction), skip connection, fc2 + ReLU, fc3, output scaling, ReLU,
///    times the mixture magnitude: the singer's magnitude, one per channel.
/// 3. Multichannel Wiener filtering (one EM step) with the residual ("everything but the singer")
///    as a second source, per 300 frames. Every estimate is the mixture's phase times a real
///    amplitude, so the covariances are real 2×2 matrices and the residual is the mixture STFT
///    times one real gain per bin (the mean of both channels).
/// 4. Inverse STFT (overlap-add divided by the summed squared window).
///
/// `OpenUnmixTests` checks this against `OpenUnmixFixture.swift`, made by the numpy reference
/// `tools/open-unmix/ref.py`, which matches openunmix's own steps to 3·10⁻¹³.
public final class OpenUnmixModel: @unchecked Sendable {
    public static let sampleRate = 44_100.0
    public static let wienerFrames = 300
    static let nFFT = 4096, hop = 1024, bins = 2049, maxBin = 1487, hidden = 512, lstmHidden = 256
    static let eps = 1e-10

    struct LSTMDirection: Sendable {
        let ihT: [Float]  // 512 × 1024 (input × gates), gates i, f, g, o
        let hh: [Float]   // 1024 × 256
        let bias: [Float] // 1024 (b_ih + b_hh)
    }

    let inputMean: [Float], inputScale: [Float]
    let fc1T: [Float], fc1b: [Float]  // 1487 × 512
    let lstm: [[LSTMDirection]]       // [layer][forward, reverse]
    let fc2T: [Float], fc2b: [Float]  // 1024 × 512
    let fc3T: [Float], fc3b: [Float]  // 512 × 4098
    let outputScale: [Float], outputMean: [Float]
    static let window: [Float] = (0..<nFFT).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(nFFT))) }

    public enum LoadError: Error, LocalizedError {
        case missing, malformed(String)
        public var errorDescription: String? {
            switch self {
            case .missing: "The vocal-removal model is missing from the app."
            case .malformed(let why): "The vocal-removal model could not be read (\(why))."
            }
        }
    }

    /// The model shipped with FWordCore, loaded on first use.
    public static let shared: Result<OpenUnmixModel, Error> = Result {
        guard let url = Bundle.module.url(forResource: "openunmix-vocals", withExtension: "bin") else { throw LoadError.missing }
        return try OpenUnmixModel(weights: try Data(contentsOf: url))
    }

    /// Whether the app can take the singer out on the device (the weights load).
    public static var isAvailable: Bool { (try? shared.get()) != nil }

    public init(weights data: Data) throws {
        var arrays: [String: (shape: [Int], values: [Float])] = [:]
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var p = 0
            func u32() throws -> Int {
                guard p + 4 <= raw.count else { throw LoadError.malformed("truncated") }
                let v = raw.loadUnaligned(fromByteOffset: p, as: UInt32.self)
                p += 4
                return Int(UInt32(littleEndian: v))
            }
            guard raw.count > 12, Array(raw[0..<4]) == Array("FWUM".utf8) else { throw LoadError.malformed("not FWUM") }
            p = 4
            guard try u32() == 1 else { throw LoadError.malformed("version") }
            let count = try u32()
            for _ in 0..<count {
                let nameLength = try u32()
                guard p + nameLength <= raw.count else { throw LoadError.malformed("truncated") }
                let name = String(decoding: raw[p..<p + nameLength], as: UTF8.self)
                p += nameLength
                let kind = try u32()
                let ndim = try u32()
                var shape: [Int] = []
                for _ in 0..<ndim { shape.append(try u32()) }
                let n = shape.reduce(1, *)
                let width = kind == 1 ? 2 : 4
                guard kind <= 1, p + width * n <= raw.count else { throw LoadError.malformed("truncated \(name)") }
                var values = [Float](repeating: 0, count: n)
                if kind == 1 {
                    for i in 0..<n { values[i] = Self.half(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: p + 2 * i, as: UInt16.self))) }
                } else {
                    for i in 0..<n { values[i] = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: p + 4 * i, as: UInt32.self))) }
                }
                p += width * n
                arrays[name] = (shape, values)
            }
            guard p == raw.count else { throw LoadError.malformed("trailing bytes") }
        }
        func array(_ name: String, _ shape: [Int]) throws -> [Float] {
            guard let a = arrays[name] else { throw LoadError.malformed("no \(name)") }
            guard a.shape == shape else { throw LoadError.malformed("\(name) has shape \(a.shape)") }
            return a.values
        }
        let h = Self.hidden, g = 4 * Self.lstmHidden
        inputMean = try array("input_mean", [Self.maxBin])
        inputScale = try array("input_scale", [Self.maxBin])
        fc1T = Self.transpose(try array("fc1", [h, Self.maxBin]), rows: h, columns: Self.maxBin)
        fc1b = try array("fc1_b", [h])
        var layers: [[LSTMDirection]] = []
        for layer in 0..<3 {
            var directions: [LSTMDirection] = []
            for d in ["f", "r"] {
                directions.append(LSTMDirection(
                    ihT: Self.transpose(try array("lstm_ih_\(layer)\(d)", [g, h]), rows: g, columns: h),
                    hh: try array("lstm_hh_\(layer)\(d)", [g, Self.lstmHidden]),
                    bias: try array("lstm_b_\(layer)\(d)", [g])))
            }
            layers.append(directions)
        }
        lstm = layers
        fc2T = Self.transpose(try array("fc2", [h, 2 * h]), rows: h, columns: 2 * h)
        fc2b = try array("fc2_b", [h])
        fc3T = Self.transpose(try array("fc3", [2 * Self.bins, h]), rows: 2 * Self.bins, columns: h)
        fc3b = try array("fc3_b", [2 * Self.bins])
        outputScale = try array("output_scale", [Self.bins])
        outputMean = try array("output_mean", [Self.bins])
    }

    /// IEEE half → Float (written out: `Float16` is not available on every Mac this builds on).
    static func half(_ h: UInt16) -> Float {
        let sign = UInt32(h & 0x8000) << 16
        let exponent = UInt32((h >> 10) & 0x1F)
        let mantissa = UInt32(h & 0x3FF)
        if exponent == 0 {
            let v = Float(mantissa) * Float(bitPattern: 0x3380_0000) // mantissa × 2⁻²⁴
            return sign == 0 ? v : -v
        }
        if exponent == 31 { return Float(bitPattern: sign | 0x7F80_0000 | (mantissa << 13)) }
        return Float(bitPattern: sign | ((exponent + 112) << 23) | (mantissa << 13))
    }

    static func transpose(_ a: [Float], rows: Int, columns: Int) -> [Float] {
        var t = [Float](repeating: 0, count: a.count)
        for r in 0..<rows { for c in 0..<columns { t[c * rows + r] = a[r * columns + c] } }
        return t
    }

    // MARK: - Separation

    /// The recording without the singer: mono, at 44.1 kHz, as long as the input once resampled.
    /// `wienerFrames` is openunmix's `wiener_win_len` (300); the tests use a shorter one.
    public func removeVocals(_ samples: [Float], sampleRate: Double, wienerFrames: Int = OpenUnmixModel.wienerFrames) -> [Float] {
        let x = HighQualityResampler.resample(samples, from: sampleRate, to: Self.sampleRate)
        guard x.count > Self.nFFT / 2 else { return x } // reflect padding needs more than half a window
        let t = Self.frames(x.count)
        let encoded = vocalFeatures(Spectrogram(x))
        return resynthesize(Spectrogram(x), features: encoded, frames: t, length: x.count, wienerFrames: wienerFrames, trace: nil)
    }

    /// For the tests: the singer's magnitude per channel and the residual gain of every frame.
    final class Trace: @unchecked Sendable {
        var vocal: [Double] = [] // frames × 2 × bins
        var mixture: [Double] = [] // frames × bins
        var gain: [Double] = []  // frames × bins
    }

    func removeVocals(_ x: [Float], wienerFrames: Int, trace: Trace) -> [Float] {
        resynthesize(Spectrogram(x), features: vocalFeatures(Spectrogram(x)), frames: Self.frames(x.count), length: x.count,
                     wienerFrames: wienerFrames, trace: trace)
    }

    static func frames(_ n: Int) -> Int { 1 + n / hop }

    /// The STFT of a recording, one frame at a time (frames are recomputed rather than stored, so
    /// a three-minute song needs a few tens of MB, not hundreds).
    struct Spectrogram: Sendable {
        let padded: [Float]
        let fft = FFT(size: OpenUnmixModel.nFFT)

        init(_ x: [Float]) {
            let p = OpenUnmixModel.nFFT / 2
            var out = [Float](repeating: 0, count: x.count + 2 * p)
            for i in 0..<x.count { out[p + i] = x[i] }
            for i in 0..<p {
                out[p - 1 - i] = x[i + 1]
                out[p + x.count + i] = x[x.count - 2 - i]
            }
            padded = out
        }

        /// Frame `t`: real and imaginary parts of bins 0…2048.
        func frame(_ t: Int, re: inout [Float], im: inout [Float]) {
            let n = OpenUnmixModel.nFFT, start = t * OpenUnmixModel.hop
            for i in 0..<n {
                re[i] = padded[start + i] * OpenUnmixModel.window[i]
                im[i] = 0
            }
            fft.forward(&re, &im)
        }
    }

    /// What the network needs before its output layer: tanh(fc1) and the LSTM output, T × 1024.
    func vocalFeatures(_ spec: Spectrogram) -> FloatBuffer {
        let t = Self.frames(spec.padded.count - Self.nFFT), h = Self.hidden
        let features = FloatBuffer(t * 2 * h)
        // fc1 + tanh, in blocks of frames.
        let block = 64
        Self.parallel((t + block - 1) / block) { b in
            let t0 = b * block, t1 = min(t, t0 + block), rows = t1 - t0
            var re = [Float](repeating: 0, count: Self.nFFT), im = re
            var input = [Float](repeating: 0, count: rows * Self.maxBin)
            for f in t0..<t1 {
                spec.frame(f, re: &re, im: &im)
                let row = (f - t0) * Self.maxBin
                for k in 0..<Self.maxBin {
                    input[row + k] = ((re[k] * re[k] + im[k] * im[k]).squareRoot() + inputMean[k]) * inputScale[k]
                }
            }
            var out = [Float](repeating: 0, count: rows * h)
            Self.gemm(m: rows, n: h, k: Self.maxBin, a: input, b: fc1T, c: &out)
            for r in 0..<rows {
                let dst = features.p + (t0 + r) * 2 * h
                for j in 0..<h { dst[j] = tanh(out[r * h + j] + fc1b[j]) }
            }
        }
        // Three bidirectional LSTM layers; the first reads tanh(fc1), each next one the previous output.
        var input = [Float](repeating: 0, count: t * h)
        for f in 0..<t { for j in 0..<h { input[f * h + j] = features.p[f * 2 * h + j] } }
        for layer in 0..<3 {
            let output = FloatBuffer(t * h)
            let layerInput = input
            Self.parallel(2) { d in
                runLSTM(lstm[layer][d], input: layerInput, frames: t, reverse: d == 1, into: output, column: d * Self.lstmHidden)
            }
            input = output.array()
        }
        for f in 0..<t { for j in 0..<h { features.p[f * 2 * h + h + j] = input[f * h + j] } }
        return features
    }

    func runLSTM(_ w: LSTMDirection, input: [Float], frames t: Int, reverse: Bool, into out: FloatBuffer, column: Int) {
        let hs = Self.lstmHidden, g = 4 * hs
        var pre = [Float](repeating: 0, count: t * g)
        Self.gemm(m: t, n: g, k: Self.hidden, a: input, b: w.ihT, c: &pre)
        var h = [Float](repeating: 0, count: hs), c = h
        var gates = [Float](repeating: 0, count: g)
        for step in 0..<t {
            let f = reverse ? t - 1 - step : step
            Self.matvec(rows: g, columns: hs, w.hh, h, into: &gates)
            for j in 0..<g { gates[j] += pre[f * g + j] + w.bias[j] }
            for j in 0..<hs {
                let i = Self.sigmoid(gates[j]), fg = Self.sigmoid(gates[hs + j])
                let cell = tanh(gates[2 * hs + j]), o = Self.sigmoid(gates[3 * hs + j])
                c[j] = fg * c[j] + i * cell
                h[j] = o * tanh(c[j])
                out.p[f * Self.hidden + column + j] = h[j]
            }
        }
    }

    /// Output layers, Wiener gains and inverse STFT, chunk by chunk.
    func resynthesize(_ spec: Spectrogram, features: FloatBuffer, frames t: Int, length: Int, wienerFrames: Int, trace: Trace?) -> [Float] {
        let n = Self.nFFT, hop = Self.hop, bins = Self.bins, h = Self.hidden
        let total = n + hop * (t - 1)
        var ola = [Float](repeating: 0, count: total)
        var envelope = [Float](repeating: 0, count: total)
        var pos = 0
        while pos < t {
            let rows = min(wienerFrames, t - pos), first = pos
            // fc2 + ReLU, fc3, output scaling, ReLU.
            var hidden2 = [Float](repeating: 0, count: rows * h)
            let chunkFeatures = Array(UnsafeBufferPointer(start: features.p + pos * 2 * h, count: rows * 2 * h))
            Self.gemm(m: rows, n: h, k: 2 * h, a: chunkFeatures, b: fc2T, c: &hidden2)
            for r in 0..<rows { for j in 0..<h { hidden2[r * h + j] = max(0, hidden2[r * h + j] + fc2b[j]) } }
            var mask = [Float](repeating: 0, count: rows * 2 * bins)
            Self.gemm(m: rows, n: 2 * bins, k: h, a: hidden2, b: fc3T, c: &mask)
            // The mixture spectrum of these frames.
            let re = FloatBuffer(rows * bins), im = FloatBuffer(rows * bins)
            Self.parallel(rows) { r in
                var fr = [Float](repeating: 0, count: n), fi = fr
                spec.frame(first + r, re: &fr, im: &fi)
                for k in 0..<bins { re.p[r * bins + k] = fr[k]; im.p[r * bins + k] = fi[k] }
            }
            var mag = [Double](repeating: 0, count: rows * bins)
            var peak = 0.0
            for i in 0..<rows * bins {
                let m = Double((re.p[i] * re.p[i] + im.p[i] * im.p[i]).squareRoot())
                mag[i] = m
                peak = max(peak, m)
            }
            // Singer's amplitude per channel, then the residual's real Wiener gain.
            let scale = max(1.0, peak / 10)
            var vocal = [Double](repeating: 0, count: rows * 2 * bins)
            for r in 0..<rows {
                for c in 0..<2 {
                    for k in 0..<bins {
                        let z = mask[r * 2 * bins + c * bins + k] + fc3b[c * bins + k]
                        let m = max(0, z * outputScale[k] + outputMean[k])
                        vocal[(r * 2 + c) * bins + k] = Double(m) * mag[r * bins + k] / scale
                    }
                }
            }
            let gain = Self.residualGain(vocal: vocal, mixture: mag, scale: scale, rows: rows)
            if let trace {
                trace.vocal += vocal.map { $0 * scale }
                trace.mixture += mag
                trace.gain += gain
            }
            // Instrumental = mixture × gain, back to samples.
            let frames = FloatBuffer(rows * n)
            Self.parallel(rows) { r in
                var fr = [Float](repeating: 0, count: n), fi = fr
                for k in 0..<bins {
                    let g = Float(gain[r * bins + k])
                    fr[k] = re.p[r * bins + k] * g
                    fi[k] = -im.p[r * bins + k] * g // conjugate: a forward FFT then gives the inverse
                }
                fi[0] = 0; fi[bins - 1] = 0
                for k in 1..<(bins - 1) { fr[n - k] = fr[k]; fi[n - k] = -fi[k] }
                spec.fft.forward(&fr, &fi)
                for i in 0..<n { frames.p[r * n + i] = fr[i] / Float(n) * Self.window[i] }
            }
            for r in 0..<rows {
                let start = (pos + r) * hop
                for i in 0..<n {
                    ola[start + i] += frames.p[r * n + i]
                    envelope[start + i] += Self.window[i] * Self.window[i]
                }
            }
            pos += rows
        }
        let offset = n / 2
        return (0..<length).map { i in
            let e = envelope[offset + i]
            return ola[offset + i] / (e > 1e-11 ? e : 1)
        }
    }

    /// openunmix's `wiener(…, iterations=1, residual=True)` reduced to the gain of the residual,
    /// averaged over both channels. `vocal` is rows × 2 × bins, `mixture` rows × bins, both
    /// divided by `scale` (openunmix's max_abs) except the mixture, which is divided here.
    static func residualGain(vocal: [Double], mixture: [Double], scale: Double, rows: Int) -> [Double] {
        let bins = Self.bins
        // Spatial covariances (real, symmetric) and power sums per bin, for both sources.
        var rv = [Double](repeating: 0, count: 3 * bins), rr = rv
        var sv = [Double](repeating: 0, count: bins), sr = sv
        for r in 0..<rows {
            for k in 0..<bins {
                let v0 = vocal[(r * 2) * bins + k], v1 = vocal[(r * 2 + 1) * bins + k]
                let m = mixture[r * bins + k] / scale
                let r0 = m - v0, r1 = m - v1
                rv[3 * k] += v0 * v0; rv[3 * k + 1] += v0 * v1; rv[3 * k + 2] += v1 * v1
                rr[3 * k] += r0 * r0; rr[3 * k + 1] += r0 * r1; rr[3 * k + 2] += r1 * r1
                sv[k] += (v0 * v0 + v1 * v1) / 2
                sr[k] += (r0 * r0 + r1 * r1) / 2
            }
        }
        for k in 0..<bins {
            let wv = eps + sv[k], wr = eps + sr[k]
            for i in 0..<3 { rv[3 * k + i] /= wv; rr[3 * k + i] /= wr }
        }
        let reg = eps.squareRoot()
        var gain = [Double](repeating: 0, count: rows * bins)
        for r in 0..<rows {
            for k in 0..<bins {
                let v0 = vocal[(r * 2) * bins + k], v1 = vocal[(r * 2 + 1) * bins + k]
                let m = mixture[r * bins + k] / scale
                let r0 = m - v0, r1 = m - v1
                let pv = (v0 * v0 + v1 * v1) / 2, pr = (r0 * r0 + r1 * r1) / 2
                let a00 = rr[3 * k], a01 = rr[3 * k + 1], a11 = rr[3 * k + 2]
                let c00 = reg + pv * rv[3 * k] + pr * a00
                let c01 = pv * rv[3 * k + 1] + pr * a01
                let c11 = reg + pv * rv[3 * k + 2] + pr * a11
                let det = c00 * c11 - c01 * c01
                // (R_residual · C⁻¹): sum of its four entries, times the residual's power, over 2 channels.
                let i00 = c11 / det, i01 = -c01 / det, i11 = c00 / det
                let g00 = a00 * i00 + a01 * i01, g01 = a00 * i01 + a01 * i11
                let g10 = a01 * i00 + a11 * i01, g11 = a01 * i01 + a11 * i11
                gain[r * bins + k] = pr * (g00 + g01 + g10 + g11) / 2
            }
        }
        return gain
    }

    // MARK: - Arithmetic

    static func sigmoid(_ x: Float) -> Float { 1 / (1 + exp(-x)) }

    static func parallel(_ count: Int, _ body: @Sendable (Int) -> Void) {
        guard count > 1 else { if count == 1 { body(0) }; return }
        let workers = max(1, min(count, ProcessInfo.processInfo.activeProcessorCount))
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            var i = worker
            while i < count { body(i); i += workers }
        }
    }

    /// c (m × n) = a (m × k) · b (k × n), row-major.
    static func gemm(m: Int, n: Int, k: Int, a: [Float], b: [Float], c: inout [Float]) {
        BasicPitchModel.gemm(m: m, n: n, k: k, a: a, b: b, c: &c)
    }

    /// y (rows) = W (rows × columns) · x.
    static func matvec(rows: Int, columns: Int, _ w: [Float], _ x: [Float], into y: inout [Float]) {
        #if canImport(Accelerate)
        w.withUnsafeBufferPointer { pw in
            x.withUnsafeBufferPointer { px in
                y.withUnsafeMutableBufferPointer { py in
                    vDSP_mmul(pw.baseAddress!, 1, px.baseAddress!, 1, py.baseAddress!, 1, vDSP_Length(rows), 1, vDSP_Length(columns))
                }
            }
        }
        #else
        w.withUnsafeBufferPointer { pw in
            x.withUnsafeBufferPointer { px in
                for r in 0..<rows {
                    var s: Float = 0
                    let row = pw.baseAddress! + r * columns
                    for j in 0..<columns { s += row[j] * px[j] }
                    y[r] = s
                }
            }
        }
        #endif
    }
}

/// A float array several threads write into (each to its own part).
final class FloatBuffer: @unchecked Sendable {
    let count: Int
    let p: UnsafeMutablePointer<Float>
    init(_ count: Int) {
        self.count = count
        p = .allocate(capacity: max(1, count))
        p.initialize(repeating: 0, count: max(1, count))
    }
    deinit { p.deallocate() }
    func array() -> [Float] { Array(UnsafeBufferPointer(start: p, count: count)) }
}
