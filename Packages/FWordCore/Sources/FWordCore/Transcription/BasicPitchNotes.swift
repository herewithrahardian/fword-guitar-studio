import Foundation

/// A note found in basic-pitch's output, in frames (one frame = 256 samples at 22,050 Hz).
public struct DetectedNote: Hashable, Sendable {
    public var startFrame: Int
    public var endFrame: Int
    public var pitch: Int
    /// Mean note activation over the note, 0…1.
    public var amplitude: Double
    /// True when the note began at an onset peak; false when it was traced from a sustained
    /// activation only (basic-pitch's "melodia trick"), as legato notes often are.
    public var fromOnset: Bool

    public var startSeconds: Double { Double(startFrame) * BasicPitchOutput.frameDuration }
    public var endSeconds: Double { Double(endFrame) * BasicPitchOutput.frameDuration }
    public var frameCount: Int { endFrame - startFrame }
}

/// basic-pitch's note decoding (`note_creation.output_to_notes_polyphonic`, basic-pitch 0.4.0),
/// ported line by line: onsets are peaks in time of the onset activation (plus onsets inferred from
/// jumps in the note activation); each note then lasts while its activation stays above the frame
/// threshold (11 frames of tolerance); finally the strongest activation left is traced forwards and
/// backwards into further notes.
public struct BasicPitchDecoder: Sendable {
    public var onsetThreshold: Float = 0.5
    public var frameThreshold: Float = 0.3
    /// Notes must be longer than this many frames (basic-pitch: 127.7 ms → 11 frames).
    public var minNoteFrames = 11
    public var inferOnsets = true
    public var melodiaTrick = true
    public var energyTolerance = 11
    /// Lowest and highest MIDI pitch kept (basic-pitch's min/max frequency).
    public var lowestPitch: Int?
    public var highestPitch: Int?

    public init() {}

    public func decode(_ out: BasicPitchOutput) -> [DetectedNote] {
        let n = out.frames, bins = BasicPitchModel.noteBins
        guard n > 2 else { return [] }
        var frames = out.note, onsets = out.onset
        // Frequency limits, as constrain_frequency (indices are MIDI − 21).
        if let hi = highestPitch {
            for t in 0..<n { for f in max(0, hi - 21 + 1)..<bins { frames[t * bins + f] = 0; onsets[t * bins + f] = 0 } }
        }
        if let lo = lowestPitch {
            for t in 0..<n { for f in 0..<min(bins, max(0, lo - 21)) { frames[t * bins + f] = 0; onsets[t * bins + f] = 0 } }
        }
        if inferOnsets { onsets = inferredOnsets(onsets, frames, frames: n) }

        // Onset peaks (strictly higher than the frame before and after), newest first.
        var peaks: [(t: Int, f: Int)] = []
        if n >= 3 {
            for t in 1..<(n - 1) {
                for f in 0..<bins {
                    let v = onsets[t * bins + f]
                    if v >= onsetThreshold && v > onsets[(t - 1) * bins + f] && v > onsets[(t + 1) * bins + f] { peaks.append((t, f)) }
                }
            }
        }
        var remaining = frames
        var notes: [DetectedNote] = []
        func clear(_ t: Int, _ f: Int) {
            remaining[t * bins + f] = 0
            if f < bins - 1 { remaining[t * bins + f + 1] = 0 }
            if f > 0 { remaining[t * bins + f - 1] = 0 }
        }
        func mean(_ a: Int, _ b: Int, _ f: Int) -> Double {
            guard b > a else { return 0 }
            var s = 0.0
            for t in a..<b { s += Double(frames[t * bins + f]) }
            return s / Double(b - a)
        }
        for (start, f) in peaks.reversed() {
            if start >= n - 1 { continue }
            var i = start + 1, k = 0
            while i < n - 1 && k < energyTolerance {
                if remaining[i * bins + f] < frameThreshold { k += 1 } else { k = 0 }
                i += 1
            }
            i -= k
            if i - start <= minNoteFrames { continue }
            for t in start..<i { clear(t, f) }
            notes.append(DetectedNote(startFrame: start, endFrame: i, pitch: f + 21, amplitude: mean(start, i, f), fromOnset: true))
        }

        if melodiaTrick {
            // The strongest remaining activation, as np.argmax (first in frame-major order on ties).
            // Values only ever drop to 0, so a heap with lazy deletion gives the same sequence.
            var heap = MaxHeap()
            for idx in remaining.indices where remaining[idx] > frameThreshold { heap.push(remaining[idx], idx) }
            while let (value, idx) = heap.pop() {
                if remaining[idx] != value { continue } // cleared since
                let mid = idx / bins, f = idx % bins
                remaining[idx] = 0
                var i = mid + 1, k = 0
                while i < n - 1 && k < energyTolerance {
                    if remaining[i * bins + f] < frameThreshold { k += 1 } else { k = 0 }
                    clear(i, f)
                    i += 1
                }
                let end = i - 1 - k
                i = mid - 1; k = 0
                while i > 0 && k < energyTolerance {
                    if remaining[i * bins + f] < frameThreshold { k += 1 } else { k = 0 }
                    clear(i, f)
                    i -= 1
                }
                let start = i + 1 + k
                if end - start <= minNoteFrames { continue }
                notes.append(DetectedNote(startFrame: start, endFrame: end, pitch: f + 21, amplitude: mean(start, end, f), fromOnset: false))
            }
        }
        return notes
    }

    /// The larger of the onset activation and the rise of the note activation over the last two
    /// frames (rescaled to the same maximum), as get_infered_onsets.
    func inferredOnsets(_ onsets: [Float], _ frames: [Float], frames n: Int) -> [Float] {
        let bins = BasicPitchModel.noteBins
        var diff = [Float](repeating: 0, count: n * bins)
        for t in 2..<max(2, n) {
            for f in 0..<bins {
                let x = frames[t * bins + f]
                let d1 = x - frames[(t - 1) * bins + f]
                let d2 = x - frames[(t - 2) * bins + f]
                diff[t * bins + f] = max(0, min(d1, d2))
            }
        }
        let maxOnset = onsets.max() ?? 0, maxDiff = diff.max() ?? 0
        guard maxDiff > 0 else { return onsets } // basic-pitch divides by zero here (silence)
        var out = onsets
        for i in out.indices { out[i] = max(out[i], maxOnset * diff[i] / maxDiff) }
        return out
    }
}

/// Max-heap of (value, index): larger value first, then the smaller index.
struct MaxHeap {
    private var items: [(Float, Int)] = []
    private func above(_ a: (Float, Int), _ b: (Float, Int)) -> Bool { a.0 > b.0 || (a.0 == b.0 && a.1 < b.1) }
    mutating func push(_ v: Float, _ i: Int) {
        items.append((v, i))
        var c = items.count - 1
        while c > 0 {
            let p = (c - 1) / 2
            if above(items[c], items[p]) { items.swapAt(c, p); c = p } else { break }
        }
    }
    mutating func pop() -> (Float, Int)? {
        guard let top = items.first else { return nil }
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var p = 0
            while true {
                let l = 2 * p + 1, r = l + 1
                var best = p
                if l < items.count && above(items[l], items[best]) { best = l }
                if r < items.count && above(items[r], items[best]) { best = r }
                if best == p { break }
                items.swapAt(p, best); p = best
            }
        }
        return top
    }
}

/// Picks the one melody line out of basic-pitch's polyphonic notes.
///
/// 1. Harmonic ghosts go: a weaker note an octave, octave + fifth or two octaves above a note that
///    sounds at the same time is that note's overtone, not a second note.
/// 2. For a full band, notes that start together with two or more others (a strummed chord) count
///    for less, the top note of such a chord a little less, and higher notes win close calls (lead
///    lines usually sit above the rhythm parts). The bass register is left out.
/// 3. A dynamic programme picks the sequence of notes, one at a time, that covers the most note
///    activation: choosing a note ends the previous one, so a quieter note that starts while a
///    stronger one is still sounding is only taken when it is worth more than what it cuts off, and
///    frames whose activation is under the rest level count against a note.
/// 4. Pieces of one note are joined again: a note with no attack of its own straight after a note
///    of the same pitch (for a voice, any such pair) is its continuation.
public struct MelodyLineSelector: Sendable {
    public var source: AudioSourceKind
    public var lowestPitch: Int
    public var highestPitch: Int
    /// Preference per semitone above E4 (positive: higher notes win close calls).
    public var registerTilt: Double
    /// Activation per frame that counts as nothing (a rest).
    public var restLevel: Double
    /// Weight of a note inside a strummed chord, and of the chord's top note.
    public var chordWeight = 1.0
    public var chordTopWeight = 1.0
    /// Cost of moving to a new note, plus a little per semitone.
    public var switchCost = 0.4
    public var costPerSemitone = 0.03
    /// Ghosts are this much weaker than the note they shadow (amplitude ratio).
    public var ghostRatio = 0.9

    public init(source: AudioSourceKind) {
        self.source = source
        switch source {
        case .guitar:
            lowestPitch = 38; highestPitch = 90; registerTilt = 0; restLevel = 0.05
        case .voice:
            lowestPitch = 40; highestPitch = 88; registerTilt = 0; restLevel = 0.05
        case .fullSong:
            lowestPitch = 52; highestPitch = 96; registerTilt = 0.02; restLevel = 0.35
            chordWeight = 0.7; chordTopWeight = 0.85; ghostRatio = 0.75
        }
    }

    public func select(_ notes: [DetectedNote], in out: BasicPitchOutput) -> [DetectedNote] {
        guard out.frames > 0 else { return [] }
        let real = removeGhosts(notes)
        let candidates = real.filter { $0.pitch >= lowestPitch && $0.pitch <= highestPitch && $0.endFrame > $0.startFrame }
            .sorted { ($0.startFrame, -$0.amplitude) < ($1.startFrame, -$1.amplitude) }
        guard !candidates.isEmpty else { return [] }
        let bins = BasicPitchModel.noteBins
        // Prefix sums of each note's weighted activation above the rest level.
        var prefix: [[Double]] = []
        for n in candidates {
            let w = weight(n, among: real) * (1 + registerTilt * Double(n.pitch - 64))
            var sums = [0.0]
            sums.reserveCapacity(n.frameCount + 1)
            var acc = 0.0
            for t in n.startFrame..<min(out.frames, n.endFrame) {
                acc += Double(out.note[t * bins + n.pitch - 21]) * w - restLevel
                sums.append(acc)
            }
            prefix.append(sums)
        }
        func value(_ i: Int, until t: Int) -> Double {
            let k = max(0, min(prefix[i].count - 1, t - candidates[i].startFrame))
            return prefix[i][k]
        }
        // best[j]: the most a line can collect before note j, if j is on it.
        var best = [Double](repeating: 0, count: candidates.count)
        var from = [Int](repeating: -1, count: candidates.count)
        for j in candidates.indices {
            let sj = candidates[j].startFrame
            var i = j - 1
            while i >= 0 {
                let si = candidates[i].startFrame
                if sj - si > 2 {
                    let v = best[i] + value(i, until: sj) - switchCost - costPerSemitone * Double(abs(candidates[j].pitch - candidates[i].pitch))
                    if v > best[j] { best[j] = v; from[j] = i }
                }
                if sj - si > 2_000 { break } // ~23 s back is plenty
                i -= 1
            }
        }
        var end = -1, total = 0.0
        for j in candidates.indices {
            let v = best[j] + value(j, until: candidates[j].endFrame)
            if v > total { total = v; end = j }
        }
        var chain: [Int] = []
        while end >= 0 { chain.append(end); end = from[end] }
        chain.reverse()
        var line: [DetectedNote] = []
        for (k, i) in chain.enumerated() {
            var n = candidates[i]
            if k + 1 < chain.count { n.endFrame = min(n.endFrame, candidates[chain[k + 1]].startFrame) }
            // Drop notes that were worth nothing on their own (only kept the line going).
            if value(i, until: n.endFrame) <= 0 { continue }
            line.append(n)
        }
        // Join the pieces of one note.
        var joined: [DetectedNote] = []
        for n in line {
            if var last = joined.last, last.pitch == n.pitch, n.startFrame - last.endFrame <= 3,
               source == .voice || !n.fromOnset {
                last.endFrame = max(last.endFrame, n.endFrame)
                joined[joined.count - 1] = last
                continue
            }
            joined.append(n)
        }
        return joined.filter { $0.frameCount >= 3 }
    }

    /// Strummed chords: notes (above the bass register) that start within 3 frames of two others.
    func weight(_ n: DetectedNote, among all: [DetectedNote]) -> Double {
        guard chordWeight < 1 else { return 1 }
        let together = all.filter { $0.pitch >= 48 && abs($0.startFrame - n.startFrame) <= 3 }
        guard together.count >= 3 else { return 1 }
        return together.allSatisfy({ $0.pitch <= n.pitch }) ? chordTopWeight : chordWeight
    }

    func removeGhosts(_ notes: [DetectedNote]) -> [DetectedNote] {
        let overtones: Set<Int> = [12, 19, 24, 28, 31]
        return notes.filter { b in
            !notes.contains { a in
                guard a != b, overtones.contains(b.pitch - a.pitch), b.amplitude < a.amplitude * ghostRatio else { return false }
                let overlap = min(a.endFrame, b.endFrame) - max(a.startFrame, b.startFrame)
                return abs(a.startFrame - b.startFrame) <= 4 || Double(overlap) >= 0.7 * Double(b.frameCount)
            }
        }
    }
}

/// Resampling with a Kaiser-windowed sinc (32 zero crossings), for the 22,050 Hz model input.
public enum HighQualityResampler {
    public static func resample(_ x: [Float], from rate: Double, to target: Double) -> [Float] {
        guard rate > 0, target > 0, !x.isEmpty else { return [] }
        if abs(rate - target) < 0.5 { return x }
        let ratio = target / rate
        let cutoff = 0.95 * min(1, ratio) // fraction of the input Nyquist frequency
        let zeros = 16.0
        let halfWidth = zeros / cutoff // in input samples
        let steps = 512 // table entries per input sample
        let tableCount = Int(halfWidth * Double(steps)) + 2
        let beta = 8.6
        func bessel0(_ v: Double) -> Double {
            var sum = 1.0, term = 1.0, k = 1.0
            while term > 1e-12 * sum { term *= (v / (2 * k)) * (v / (2 * k)); sum += term; k += 1 }
            return sum
        }
        let i0Beta = bessel0(beta)
        var table = [Float](repeating: 0, count: tableCount)
        for i in 0..<tableCount {
            let u = Double(i) / Double(steps)
            if u >= halfWidth { break }
            let s = u == 0 ? 1.0 : sin(Double.pi * cutoff * u) / (Double.pi * cutoff * u)
            let r = u / halfWidth
            table[i] = Float(cutoff * s * bessel0(beta * (1 - r * r).squareRoot()) / i0Beta)
        }
        let n = Int(Double(x.count) * ratio)
        var out = [Float](repeating: 0, count: n)
        let reach = Int(halfWidth.rounded(.up))
        x.withUnsafeBufferPointer { src in
            table.withUnsafeBufferPointer { h in
                for i in 0..<n {
                    let centre = Double(i) / ratio
                    let j0 = Int(centre.rounded(.down))
                    var acc: Float = 0
                    for j in max(0, j0 - reach)...min(src.count - 1, j0 + reach) {
                        let pos = abs(centre - Double(j)) * Double(steps)
                        let k = Int(pos)
                        if k + 1 >= h.count { continue }
                        let frac = Float(pos - Double(k))
                        acc += src[j] * (h[k] + (h[k + 1] - h[k]) * frac)
                    }
                    out[i] = acc
                }
            }
        }
        return out
    }
}

/// Recording → melody notes with basic-pitch.
public enum BasicPitchTranscription {
    public struct Analysis: Sendable {
        public var output: BasicPitchOutput
        /// Every note basic-pitch found (chords and accompaniment included).
        public var allNotes: [DetectedNote]
        /// The melody line.
        public var line: [DetectedNote]
        /// Whether the singer was taken out first (Open-Unmix, full-band recordings only).
        public var vocalsRemoved = false
    }

    /// For a full band (`.fullSong`), the singer is first taken out with Open-Unmix (see
    /// `OpenUnmixModel`) unless `removeVocals` is false: on the benchmark mixes of real lead guitar
    /// with a real singer this raised the F1 of the lead line from 60% to 77% (eval/separation).
    public static func analyze(samples: [Float], sampleRate: Double, source: AudioSourceKind,
                               removeVocals: Bool = true) throws -> Analysis {
        let model = try BasicPitchModel.shared.get()
        var input = samples, rate = sampleRate, vocalsRemoved = false
        if source == .fullSong, removeVocals, let unmix = try? OpenUnmixModel.shared.get() {
            input = unmix.removeVocals(samples, sampleRate: sampleRate)
            rate = OpenUnmixModel.sampleRate
            vocalsRemoved = true
        }
        let x = HighQualityResampler.resample(input, from: rate, to: BasicPitchModel.sampleRate)
        let out = model.predict(samples: x)
        var decoder = BasicPitchDecoder()
        // Melodies have notes shorter than basic-pitch's 128 ms (16ths above 117 BPM); the line
        // selection below removes the short blips that this lets through.
        decoder.minNoteFrames = 5
        let all = decoder.decode(out)
        let line = MelodyLineSelector(source: source).select(all, in: out)
        return Analysis(output: out, allNotes: all, line: line, vocalsRemoved: vocalsRemoved)
    }

    /// The melody as RawNotes for `MelodyTranscriber.compose`.
    public static func rawNotes(_ line: [DetectedNote]) -> [RawNote] {
        var result: [RawNote] = []
        for (i, n) in line.enumerated() {
            var technique = Technique.normal
            // A note with no attack of its own, straight after the previous one: hammer-on / pull-off.
            if !n.fromOnset, i > 0, n.startFrame - line[i - 1].endFrame <= 1 {
                let step = n.pitch - line[i - 1].pitch
                if step > 0 && step <= 4 { technique = .hammerOn } else if step < 0 && step >= -4 { technique = .pullOff }
            }
            let velocity = min(1, max(0.15, (n.amplitude - 0.25) / 0.6))
            result.append(RawNote(pitch: n.pitch, onset: n.startSeconds, offset: n.endSeconds,
                                  confidence: min(1, n.amplitude), velocity: velocity, technique: technique))
        }
        return result
    }
}
