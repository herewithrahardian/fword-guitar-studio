import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// basic-pitch (Spotify, Apache-2.0, "A Lightweight Instrument-Agnostic Model for Polyphonic Note
/// Transcription and Multipitch Estimation", ICASSP 2022), run on the device in plain Swift.
///
/// The network is the published ICASSP-2022 model, weights unchanged (`Resources/basic-pitch-nmp.bin`,
/// exported from basic-pitch 0.4.0's `nmp.onnx` by `tools/basic-pitch/export.py`). Every operation
/// mirrors that graph:
///
/// 1. Constant-Q transform (nnAudio CQT2010v2): 9 octaves × 36 bins from 27.5 Hz, hop 256 at
///    22,050 Hz. The top octave is a strided convolution of the reflect-padded signal with 36 complex
///    kernels; each lower octave low-passes and halves the signal first. The top 309 bins are kept,
///    scaled by the kernels' length normalisation.
/// 2. Log magnitude in dB, normalised to 0…1 per 2-second window, then the trained batch norm.
/// 3. Harmonic stacking: 8 copies shifted by the harmonics ½, 1, 2 … 7 (in bins), 264 bins each.
/// 4. Three small convolutional heads: pitch contour (264 bins, 3 per semitone), note activation and
///    note onset (88 piano keys).
///
/// `BasicPitchTests` checks this against the reference outputs in `BasicPitchFixture.txt` (made by the
/// numpy reference, which matches onnxruntime on the original model to ~2·10⁻⁵).
public final class BasicPitchModel: @unchecked Sendable {
    public static let sampleRate = 22_050.0
    public static let windowSamples = 43_844
    public static let framesPerWindow = 172
    public static let hop = 256
    public static let noteBins = 88
    public static let contourBins = 264
    static let cqtBins = 309
    static let binsPerOctave = 36
    static let octaves = 9
    static let kernelLength = 256

    struct Conv: Sendable {
        let w: [Float], b: [Float]
        let o: Int, c: Int, kh: Int, kw: Int, sw: Int
        let padTop: Int, padLeft: Int, padBottom: Int, padRight: Int
    }

    let cqtA: [Float], cqtB: [Float], lowpass: [Float], lengthNorm: [Float]
    let contour1: Conv, contour2: Conv, note1: Conv, note2: Conv, onset1: Conv, onset2: Conv

    public enum LoadError: Error, LocalizedError {
        case missing, malformed(String)
        public var errorDescription: String? {
            switch self {
            case .missing: "The note-detection model is missing from the app."
            case .malformed(let why): "The note-detection model could not be read (\(why))."
            }
        }
    }

    /// The model shipped with FWordCore, loaded once.
    public static let shared: Result<BasicPitchModel, Error> = Result {
        guard let url = Bundle.module.url(forResource: "basic-pitch-nmp", withExtension: "bin") else { throw LoadError.missing }
        return try BasicPitchModel(weights: try Data(contentsOf: url))
    }

    public init(weights data: Data) throws {
        var arrays: [String: (shape: [Int], values: [Float])] = [:]
        var p = 0
        func u32() throws -> Int {
            guard p + 4 <= data.count else { throw LoadError.malformed("truncated") }
            let v = data.withUnsafeBytes { raw in raw.loadUnaligned(fromByteOffset: p, as: UInt32.self) }
            p += 4
            return Int(UInt32(littleEndian: v))
        }
        guard data.count > 12, data.prefix(4) == Data("FWBP".utf8) else { throw LoadError.malformed("not FWBP") }
        p = 4
        guard try u32() == 1 else { throw LoadError.malformed("version") }
        let count = try u32()
        for _ in 0..<count {
            let nameLength = try u32()
            guard p + nameLength <= data.count else { throw LoadError.malformed("truncated") }
            let name = String(decoding: data[data.startIndex + p ..< data.startIndex + p + nameLength], as: UTF8.self)
            p += nameLength
            let ndim = try u32()
            var shape: [Int] = []
            for _ in 0..<ndim { shape.append(try u32()) }
            let n = shape.reduce(1, *)
            guard p + 4 * n <= data.count else { throw LoadError.malformed("truncated \(name)") }
            var values = [Float](repeating: 0, count: n)
            data.withUnsafeBytes { raw in
                for i in 0..<n {
                    values[i] = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: p + 4 * i, as: UInt32.self)))
                }
            }
            p += 4 * n
            arrays[name] = (shape, values)
        }
        func array(_ name: String, _ shape: [Int]) throws -> [Float] {
            guard let a = arrays[name] else { throw LoadError.malformed("no \(name)") }
            guard a.shape == shape else { throw LoadError.malformed("\(name) has shape \(a.shape)") }
            return a.values
        }
        func conv(_ name: String, _ shape: [Int], sw: Int, pads: [Int]) throws -> Conv {
            Conv(w: try array(name + "_w", shape), b: try array(name + "_b", [shape[0]]),
                 o: shape[0], c: shape[1], kh: shape[2], kw: shape[3], sw: sw,
                 padTop: pads[0], padLeft: pads[1], padBottom: pads[2], padRight: pads[3])
        }
        cqtA = try array("cqt_a", [36, 256])
        cqtB = try array("cqt_b", [36, 256])
        lowpass = try array("lowpass", [256])
        lengthNorm = try array("lnorm", [309])
        // Strides and pads as in the original graph (ONNX order: top, left, bottom, right).
        contour1 = try conv("contour1", [8, 8, 3, 39], sw: 1, pads: [1, 19, 1, 19])
        contour2 = try conv("contour2", [1, 8, 5, 5], sw: 1, pads: [2, 2, 2, 2])
        note1 = try conv("note1", [32, 1, 7, 7], sw: 3, pads: [3, 2, 3, 2])
        note2 = try conv("note2", [1, 32, 7, 3], sw: 1, pads: [3, 1, 3, 1])
        onset1 = try conv("onset1", [32, 8, 5, 5], sw: 3, pads: [2, 1, 2, 1])
        onset2 = try conv("onset2", [1, 33, 3, 3], sw: 1, pads: [1, 1, 1, 1])
    }

    /// Raw network output for one window, frame-major: `note` and `onset` are 172 × 88,
    /// `contour` 172 × 264.
    public struct Window: Sendable {
        public var note: [Float]
        public var onset: [Float]
        public var contour: [Float]
    }

    /// Runs the network on exactly `windowSamples` samples at 22,050 Hz.
    public func predict(window audio: [Float]) -> Window {
        precondition(audio.count == Self.windowSamples, "basic-pitch takes \(Self.windowSamples) samples")
        let frames = Self.framesPerWindow
        let stacked = harmonicStack(normalizedLog(cqtMagnitude(audio)))
        var h = conv2d(stacked, height: frames, width: Self.contourBins, contour1)
        relu(&h)
        var contour = conv2d(h, height: frames, width: Self.contourBins, contour2)
        sigmoid(&contour)
        h = conv2d(contour, height: frames, width: Self.contourBins, note1)
        relu(&h)
        var note = conv2d(h, height: frames, width: Self.noteBins, note2)
        sigmoid(&note)
        var onsetFeatures = conv2d(stacked, height: frames, width: Self.contourBins, onset1)
        relu(&onsetFeatures)
        var onset = conv2d(note + onsetFeatures, height: frames, width: Self.noteBins, onset2)
        sigmoid(&onset)
        return Window(note: note, onset: onset, contour: contour)
    }

    // MARK: Front end

    /// CQT magnitude, frame-major 172 × 309.
    func cqtMagnitude(_ audio: [Float]) -> [Float] {
        let frames = Self.framesPerWindow, k = Self.kernelLength, bins = Self.binsPerOctave
        var octave = [[Float]](repeating: [], count: Self.octaves) // each bins × frames
        var x = audio
        var columns = [Float](repeating: 0, count: k * frames)
        var re = [Float](repeating: 0, count: bins * frames)
        var im = [Float](repeating: 0, count: bins * frames)
        for o in 0..<Self.octaves {
            if o > 0 { x = halve(x) }
            let hop = max(1, Self.hop >> o)
            // Reflect padding by 128 on each side (numpy/ONNX "reflect": the edge is not repeated).
            let padded = Self.reflectPad(x, 128)
            precondition((padded.count - k) / hop + 1 == frames)
            padded.withUnsafeBufferPointer { src in
                columns.withUnsafeMutableBufferPointer { col in
                    for j in 0..<k {
                        let row = col.baseAddress! + j * frames
                        for t in 0..<frames { row[t] = src[t * hop + j] }
                    }
                }
            }
            Self.gemm(m: bins, n: frames, k: k, a: cqtA, b: columns, c: &re)
            Self.gemm(m: bins, n: frames, k: k, a: cqtB, b: columns, c: &im)
            octave[o] = (0..<(bins * frames)).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }
        }
        // Bins run from the lowest octave up; the lowest 15 of the 324 are dropped.
        var out = [Float](repeating: 0, count: frames * Self.cqtBins)
        let skip = Self.octaves * bins - Self.cqtBins
        for b in 0..<Self.cqtBins {
            let g = b + skip
            let o = Self.octaves - 1 - g / bins, kb = g % bins
            let scale = lengthNorm[b]
            for t in 0..<frames { out[t * Self.cqtBins + b] = octave[o][kb * frames + t] * scale }
        }
        return out
    }

    /// Low-pass (256-tap) and keep every second sample; the input is zero-padded by 127 at each side.
    func halve(_ x: [Float]) -> [Float] {
        let k = Self.kernelLength
        let n = (x.count + 254 - k) / 2 + 1
        var padded = [Float](repeating: 0, count: x.count + 254)
        for i in x.indices { padded[i + 127] = x[i] }
        var out = [Float](repeating: 0, count: n)
        padded.withUnsafeBufferPointer { src in
            lowpass.withUnsafeBufferPointer { h in
                out.withUnsafeMutableBufferPointer { dst in
                    #if canImport(Accelerate)
                    vDSP_desamp(src.baseAddress!, 2, h.baseAddress!, dst.baseAddress!, vDSP_Length(n), vDSP_Length(k))
                    #else
                    for i in 0..<n {
                        let s = src.baseAddress! + 2 * i
                        var acc: Float = 0
                        for j in 0..<k { acc += s[j] * h[j] }
                        dst[i] = acc
                    }
                    #endif
                }
            }
        }
        return out
    }

    static func reflectPad(_ x: [Float], _ p: Int) -> [Float] {
        var out = [Float](repeating: 0, count: x.count + 2 * p)
        for i in x.indices { out[i + p] = x[i] }
        for i in 0..<p {
            out[p - 1 - i] = x[min(x.count - 1, i + 1)]
            out[p + x.count + i] = x[max(0, x.count - 2 - i)]
        }
        return out
    }

    /// 10·log10(power), shifted and scaled to 0…1 over the window, then the trained batch norm.
    func normalizedLog(_ mag: [Float]) -> [Float] {
        var v = mag.map { m -> Float in log(m * m + 1e-10) * 0.4342944622039795 * 10 }
        let lo = v.min() ?? 0
        for i in v.indices { v[i] -= lo }
        let hi = v.max() ?? 0
        for i in v.indices {
            let n: Float = hi == 0 ? 0 : v[i] / hi
            v[i] = n * 2.480741024017334 + -0.8769183158874512
        }
        return v
    }

    /// 8 channels × 172 frames × 264 bins: the spectrum shifted by each harmonic's distance in bins.
    func harmonicStack(_ bn: [Float]) -> [Float] {
        let frames = Self.framesPerWindow, width = Self.contourBins, f = Self.cqtBins
        let shifts = [-36, 0, 36, 57, 72, 84, 93, 101]
        var out = [Float](repeating: 0, count: shifts.count * frames * width)
        for (c, s) in shifts.enumerated() {
            for t in 0..<frames {
                let dst = (c * frames + t) * width
                for b in 0..<width {
                    let src = b + s
                    if src >= 0 && src < f { out[dst + b] = bn[t * f + src] }
                }
            }
        }
        return out
    }

    // MARK: Convolution

    /// 2-D convolution of a C × H × W input (stride 1 in time, `sw` in frequency) as im2col + GEMM,
    /// a few output rows at a time.
    func conv2d(_ x: [Float], height h: Int, width w: Int, _ cv: Conv) -> [Float] {
        let hp = h + cv.padTop + cv.padBottom, wp = w + cv.padLeft + cv.padRight
        let ho = hp - cv.kh + 1, wo = (wp - cv.kw) / cv.sw + 1
        precondition(x.count == cv.c * h * w)
        var padded = [Float](repeating: 0, count: cv.c * hp * wp)
        for c in 0..<cv.c {
            for y in 0..<h {
                let src = (c * h + y) * w, dst = (c * hp + y + cv.padTop) * wp + cv.padLeft
                for i in 0..<w { padded[dst + i] = x[src + i] }
            }
        }
        let kSize = cv.c * cv.kh * cv.kw
        let rowsPerChunk = max(1, min(ho, 1_500_000 / max(1, kSize * wo)))
        var out = [Float](repeating: 0, count: cv.o * ho * wo)
        var patch = [Float](repeating: 0, count: kSize * rowsPerChunk * wo)
        var result = [Float](repeating: 0, count: cv.o * rowsPerChunk * wo)
        var y0 = 0
        while y0 < ho {
            let rows = min(rowsPerChunk, ho - y0)
            let n = rows * wo
            padded.withUnsafeBufferPointer { src in
                patch.withUnsafeMutableBufferPointer { pt in
                    for c in 0..<cv.c {
                        for dh in 0..<cv.kh {
                            for dw in 0..<cv.kw {
                                let row = pt.baseAddress! + ((c * cv.kh + dh) * cv.kw + dw) * n
                                for r in 0..<rows {
                                    let s = src.baseAddress! + (c * hp + y0 + r + dh) * wp + dw
                                    let d = row + r * wo
                                    if cv.sw == 1 {
                                        for i in 0..<wo { d[i] = s[i] }
                                    } else {
                                        for i in 0..<wo { d[i] = s[i * cv.sw] }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Self.gemm(m: cv.o, n: n, k: kSize, a: cv.w, b: patch, c: &result)
            for o in 0..<cv.o {
                let bias = cv.b[o]
                let dst = o * ho * wo + y0 * wo
                for i in 0..<n { out[dst + i] = result[o * n + i] + bias }
            }
            y0 += rows
        }
        return out
    }

    /// c (m × n) = a (m × k) · b (k × n), all row-major and contiguous; b may be longer than k × n.
    static func gemm(m: Int, n: Int, k: Int, a: [Float], b: [Float], c: inout [Float]) {
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                c.withUnsafeMutableBufferPointer { pc in
                    #if canImport(Accelerate)
                    vDSP_mmul(pa.baseAddress!, 1, pb.baseAddress!, 1, pc.baseAddress!, 1,
                              vDSP_Length(m), vDSP_Length(n), vDSP_Length(k))
                    #else
                    for i in 0..<m {
                        let row = pc.baseAddress! + i * n
                        for j in 0..<n { row[j] = 0 }
                        for l in 0..<k {
                            let v = pa[i * k + l]
                            if v == 0 { continue }
                            let src = pb.baseAddress! + l * n
                            for j in 0..<n { row[j] += v * src[j] }
                        }
                    }
                    #endif
                }
            }
        }
    }

    func relu(_ x: inout [Float]) { for i in x.indices where x[i] < 0 { x[i] = 0 } }
    func sigmoid(_ x: inout [Float]) { for i in x.indices { x[i] = 1 / (1 + exp(-x[i])) } }
}

/// basic-pitch output for a whole recording, frame-major (one frame every 256 samples at 22,050 Hz,
/// ≈ 11.6 ms).
public struct BasicPitchOutput: Sendable {
    public var frames: Int
    public var note: [Float]    // frames × 88, MIDI 21…108
    public var onset: [Float]   // frames × 88
    public var contour: [Float] // frames × 264, 3 bins per semitone from A0

    public static let frameDuration = Double(BasicPitchModel.hop) / BasicPitchModel.sampleRate
}

extension BasicPitchModel {
    /// Frames each window contributes (the 15 frames at each edge only give context).
    static let keptFrames = 142
    static let contextFrames = 15

    /// The whole recording (mono, 22,050 Hz) through the network, 2-second windows that overlap by
    /// 30 frames. Unlike basic-pitch 0.4.0, the windows advance by exactly the 142 frames each one
    /// keeps, so frame `n` is always at `n` × 256 samples (basic-pitch's hop of 36,164 samples drifts
    /// by 188 samples per window and corrects it afterwards with an approximate offset).
    public func predict(samples x: [Float]) -> BasicPitchOutput {
        let frameCount = Int(Double(x.count) * Double(Int(Self.sampleRate) / Self.hop) / Self.sampleRate)
        guard frameCount > 0 else { return BasicPitchOutput(frames: 0, note: [], onset: [], contour: []) }
        let pad = Self.contextFrames * Self.hop
        let stride = Self.keptFrames * Self.hop
        let windows = (frameCount + Self.keptFrames - 1) / Self.keptFrames
        let results = WindowResults(count: windows)
        let workers = max(1, min(windows, ProcessInfo.processInfo.activeProcessorCount, 4))
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            var w = worker
            while w < windows {
                var chunk = [Float](repeating: 0, count: Self.windowSamples)
                let start = w * stride - pad // in the original recording
                for i in 0..<Self.windowSamples {
                    let j = start + i
                    if j >= 0 && j < x.count { chunk[i] = x[j] }
                }
                results.set(w, predict(window: chunk))
                w += workers
            }
        }
        var note = [Float](), onset = [Float](), contour = [Float]()
        note.reserveCapacity(frameCount * Self.noteBins)
        onset.reserveCapacity(frameCount * Self.noteBins)
        contour.reserveCapacity(frameCount * Self.contourBins)
        for w in 0..<windows {
            let r = results.get(w)
            let keep = min(Self.keptFrames, frameCount - w * Self.keptFrames)
            let a = Self.contextFrames, b = Self.contextFrames + keep
            note += r.note[(a * Self.noteBins)..<(b * Self.noteBins)]
            onset += r.onset[(a * Self.noteBins)..<(b * Self.noteBins)]
            contour += r.contour[(a * Self.contourBins)..<(b * Self.contourBins)]
        }
        return BasicPitchOutput(frames: frameCount, note: note, onset: onset, contour: contour)
    }
}

/// Window outputs filled in by several threads.
private final class WindowResults: @unchecked Sendable {
    private var items: [BasicPitchModel.Window?]
    private let lock = NSLock()
    init(count: Int) { items = Array(repeating: nil, count: count) }
    func set(_ i: Int, _ w: BasicPitchModel.Window) { lock.lock(); items[i] = w; lock.unlock() }
    func get(_ i: Int) -> BasicPitchModel.Window { lock.lock(); defer { lock.unlock() }; return items[i]! }
}
