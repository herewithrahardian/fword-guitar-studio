import Foundation

/// Follows the lead line of a full-band recording on the device: no source separation, but
/// a predominant-melody tracker tuned to the lead-guitar register.
///
/// 1. Short-time spectrum (Hann window, FFT) at 11,025 Hz.
/// 2. Drums are suppressed: each spectrum bin is capped at its median over ~100 ms, so
///    transients (hits, strums' attack noise) drop out while sustained tones stay.
/// 3. Harmonic salience: every spectral peak votes for the fundamentals it could be a harmonic
///    of (harmonic summation), so a note is found from its whole harmonic series, not one bin.
/// 4. Register focus: candidates below the lead register (bass) are faded out and higher notes get
///    a slight preference, as lead lines usually sit above rhythm parts.
/// 5. A Viterbi path through the salience picks one continuous line (small pitch moves are cheap,
///    jumps cost a fixed amount, so short accompaniment blips do not steal the line).
/// 6. Frames whose salience is low compared with the whole song are unvoiced (the lead rests).
///
/// The output frames go through the same `NoteSegmenter` as single-instrument recordings.
/// Limitations (stated in the app): this is not source separation. When a singer or another
/// instrument is louder than the lead guitar in the same register, the line follows it, and
/// during lead rests a loud accompaniment line may be picked up.
public struct LeadMelodyExtractor: Sendable {
    public static let analysisRate = 11_025.0

    public var fftSize = 1024
    public var hop = 128
    /// Candidate fundamentals (MIDI). 45 = A2, 91 = G6.
    public var lowestMidi = 45.0
    public var highestMidi = 91.0
    public var binsPerSemitone = 5
    public var harmonics = 8
    public var harmonicDecay = 0.8
    /// Candidates below this MIDI pitch fade out (bass register). 51 = Eb3.
    public var registerFloor = 51.0
    /// Upward tilt per semitone above middle C.
    public var registerTilt = 0.015
    /// Path salience under this fraction of the song's reference level counts as a rest.
    public var voicingThreshold = 0.28
    /// A voiced frame's line must stand this far above the frame's average salience (noise is flat).
    public var minContrast = 4.0
    /// Octave check: if the candidate an octave below has at least this fraction of the chosen
    /// candidate's salience, the lower one is the fundamental (harmonic summation tends to favour
    /// the octave above when the fundamental partial is weak). 0 turns it off.
    public var octaveBelowRatio = 0.8
    public var stepPenalty = 0.04
    public var jumpPenalty = 0.8
    /// Frames for the anti-transient median (odd). 9 × 11.6 ms ≈ 100 ms.
    public var medianFrames = 9

    public init() {}

    public var frameDuration: Double { Double(hop) / Self.analysisRate }

    public func analyze(_ samples: [Float], sampleRate: Double) -> [PitchFrame] {
        let x = PitchTracker.resample(samples, from: sampleRate, to: Self.analysisRate)
        let n = fftSize
        guard x.count >= n + hop * 8 else { return [] }
        let frameCount = (x.count - n) / hop + 1
        let half = n / 2
        let sr = Self.analysisRate
        let maxBin = min(half - 2, Int(5_000.0 / sr * Double(n)))
        let nb = Int((highestMidi - lowestMidi) * Double(binsPerSemitone)) + 1

        let fft = FFT(size: n)
        var window = [Float](repeating: 0, count: n)
        for i in 0..<n { window[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n))) }

        // Register weights per salience bin.
        var registerWeight = [Float](repeating: 0, count: nb)
        for b in 0..<nb {
            let m = lowestMidi + Double(b) / Double(binsPerSemitone)
            let fade = 1 / (1 + exp(-(m - registerFloor) / 1.5))
            registerWeight[b] = Float(fade * max(0.5, 1 + registerTilt * (m - 60)))
        }
        var harmonicWeight = [Float](repeating: 1, count: harmonics + 1)
        for h in 1...harmonics { harmonicWeight[h] = Float(pow(harmonicDecay, Double(h - 1))) }

        // Ring of magnitude spectra for the median; salience of every frame.
        let ringSize = max(1, medianFrames | 1)
        let mid = ringSize / 2
        var ring = [[Float]](repeating: [Float](repeating: 0, count: half), count: ringSize)
        var salience = [Float](repeating: 0, count: frameCount * nb)
        var frameMax = [Float](repeating: 0, count: frameCount)
        var frameMean = [Float](repeating: 0, count: frameCount)
        var re = [Float](repeating: 0, count: n), im = [Float](repeating: 0, count: n)
        var column = [Float](repeating: 0, count: ringSize)
        var enhanced = [Float](repeating: 0, count: half)
        var peaks: [(freq: Double, amp: Float)] = []
        peaks.reserveCapacity(64)

        func spectrum(_ frame: Int, into out: inout [Float]) {
            let start = frame * hop
            for i in 0..<n { re[i] = x[start + i] * window[i]; im[i] = 0 }
            fft.forward(&re, &im)
            for k in 0..<half { out[k] = (re[k] * re[k] + im[k] * im[k]).squareRoot() }
        }

        // Frame t is processed once frames t-mid...t+mid are in the ring (edges clamp).
        for k in 0..<ringSize { spectrum(min(frameCount - 1, max(0, k - mid)), into: &ring[k]) }
        for t in 0..<frameCount {
            if t > 0 {
                // Shift the ring: drop the oldest frame, add frame t + mid.
                let oldest = ring.removeFirst()
                var next = oldest
                spectrum(min(frameCount - 1, t + mid), into: &next)
                ring.append(next)
            }
            let centre = ring[mid]
            var top: Float = 0
            for k in 1...maxBin + 1 {
                for j in 0..<ringSize { column[j] = ring[j][k] }
                column.sort()
                enhanced[k] = min(centre[k], column[mid])
                top = max(top, enhanced[k])
            }
            guard top > 1e-6 else { continue }

            // Spectral peaks above −40 dB of the frame's strongest, refined by parabolic interpolation.
            peaks.removeAll(keepingCapacity: true)
            let floor = top * 0.01
            for k in 2...maxBin where enhanced[k] > floor && enhanced[k] > enhanced[k - 1] && enhanced[k] >= enhanced[k + 1] {
                let a = log(Double(enhanced[k - 1]) + 1e-9), b = log(Double(enhanced[k]) + 1e-9), c = log(Double(enhanced[k + 1]) + 1e-9)
                let denom = a - 2 * b + c
                let p = abs(denom) > 1e-12 ? 0.5 * (a - c) / denom : 0
                let freq = (Double(k) + p) * sr / Double(n)
                let amp = Float(exp(b - 0.25 * (a - c) * p))
                peaks.append((freq, amp))
            }
            if peaks.count > 40 {
                peaks.sort { $0.amp > $1.amp }
                peaks.removeLast(peaks.count - 40)
            }

            // Harmonic summation into 1/5-semitone bins.
            let base = t * nb
            let bps = Double(binsPerSemitone)
            for (freq, amp) in peaks {
                for h in 1...harmonics {
                    let f0 = freq / Double(h)
                    let m = 69 + 12 * log2(f0 / 440)
                    guard m >= lowestMidi - 1, m <= highestMidi + 1 else { continue }
                    let c = (m - lowestMidi) * bps
                    let lo = max(0, Int((c - bps).rounded(.up))), hi = min(nb - 1, Int((c + bps).rounded(.down)))
                    guard lo <= hi else { continue }
                    let v = amp * harmonicWeight[h]
                    for b in lo...hi {
                        let d = abs(Double(b) - c) / bps
                        let w = cos(Double.pi * d / 2)
                        salience[base + b] += v * Float(w * w)
                    }
                }
            }
            var fm: Float = 0, sum: Float = 0
            for b in 0..<nb {
                salience[base + b] *= registerWeight[b]
                fm = max(fm, salience[base + b])
                sum += salience[base + b]
            }
            frameMax[t] = fm
            frameMean[t] = sum / Float(nb)
        }

        // Reference level: the 90th percentile of the frames' strongest candidates.
        let voicedMax = frameMax.filter { $0 > 0 }.sorted()
        guard !voicedMax.isEmpty else { return [] }
        let ref = max(voicedMax[min(voicedMax.count - 1, Int(Double(voicedMax.count) * 0.9))], 1e-9)

        // Viterbi over salience bins.
        var prev = [Float](repeating: 0, count: nb), cur = prev
        var back = [Int16](repeating: 0, count: frameCount * nb)
        let step = Float(stepPenalty), jump = Float(jumpPenalty)
        let reach = 3
        for b in 0..<nb { prev[b] = salience[b] / ref }
        for t in 1..<frameCount {
            var bestPrev: Float = -.infinity
            var bestPrevBin = 0
            for b in 0..<nb where prev[b] > bestPrev { bestPrev = prev[b]; bestPrevBin = b }
            let base = t * nb
            for b in 0..<nb {
                var best = bestPrev - jump
                var arg = bestPrevBin
                for d in -reach...reach {
                    let j = b + d
                    guard j >= 0 && j < nb else { continue }
                    let s = prev[j] - step * Float(abs(d))
                    if s > best { best = s; arg = j }
                }
                cur[b] = best + salience[base + b] / ref
                back[base + b] = Int16(arg)
            }
            // Keep numbers small.
            let shift = cur.max() ?? 0
            for b in 0..<nb { prev[b] = cur[b] - shift }
        }
        var path = [Int](repeating: 0, count: frameCount)
        var b = 0
        for j in 0..<nb where prev[j] > prev[b] { b = j }
        for t in stride(from: frameCount - 1, through: 0, by: -1) {
            path[t] = b
            b = Int(back[t * nb + b])
        }

        // Path → pitch frames.
        var frames: [PitchFrame] = []
        frames.reserveCapacity(frameCount)
        for t in 0..<frameCount {
            let base = t * nb
            var pb = path[t]
            let octave = 12 * binsPerSemitone
            if octaveBelowRatio > 0, pb - octave >= 0 {
                // Best candidate within a quarter tone of the octave below.
                var lower = pb - octave
                for d in -1...1 where pb - octave + d >= 0 && salience[base + pb - octave + d] > salience[base + lower] { lower = pb - octave + d }
                if Double(salience[base + lower]) >= octaveBelowRatio * Double(salience[base + pb]) { pb = lower }
            }
            let s = Double(salience[base + pb] / ref)
            let time = (Double(t * hop) + Double(n) / 2) / sr
            let contrast = Double(salience[base + pb]) / Double(max(frameMean[t], 1e-12))
            guard s >= voicingThreshold, contrast >= minContrast else {
                frames.append(PitchFrame(time: time, frequency: nil, confidence: 0, rms: 0.00001))
                continue
            }
            var fb = Double(pb)
            if pb > 0 && pb < nb - 1 {
                let a = Double(salience[base + pb - 1]), c0 = Double(salience[base + pb]), c = Double(salience[base + pb + 1])
                let denom = a - 2 * c0 + c
                if abs(denom) > 1e-12 { fb += max(-0.5, min(0.5, 0.5 * (a - c) / denom)) }
            }
            let midi = lowestMidi + fb / Double(binsPerSemitone)
            let hz = 440 * pow(2, (midi - 69) / 12)
            frames.append(PitchFrame(time: time, frequency: hz, confidence: max(0.6, min(1, s)), rms: 0.25 * min(2, s)))
        }
        return frames
    }
}

/// Iterative radix-2 complex FFT (in place). Size must be a power of two.
struct FFT: Sendable {
    let size: Int
    private let cosTable: [Float]
    private let sinTable: [Float]
    private let reversed: [Int]

    init(size: Int) {
        precondition(size > 1 && size & (size - 1) == 0, "FFT size must be a power of two")
        self.size = size
        var c = [Float](repeating: 0, count: size / 2), s = c
        for i in 0..<size / 2 {
            c[i] = Float(cos(-2 * Double.pi * Double(i) / Double(size)))
            s[i] = Float(sin(-2 * Double.pi * Double(i) / Double(size)))
        }
        cosTable = c; sinTable = s
        let bits = Int(log2(Double(size)))
        reversed = (0..<size).map { i in
            var r = 0, v = i
            for _ in 0..<bits { r = (r << 1) | (v & 1); v >>= 1 }
            return r
        }
    }

    func forward(_ re: inout [Float], _ im: inout [Float]) {
        let n = size
        for i in 0..<n {
            let j = reversed[i]
            if j > i { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var len = 2
        while len <= n {
            let halfLen = len / 2
            let stride = n / len
            var i = 0
            while i < n {
                for k in 0..<halfLen {
                    let wr = cosTable[k * stride], wi = sinTable[k * stride]
                    let a = i + k, b = a + halfLen
                    let tr = re[b] * wr - im[b] * wi
                    let ti = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                }
                i += len
            }
            len <<= 1
        }
    }
}
