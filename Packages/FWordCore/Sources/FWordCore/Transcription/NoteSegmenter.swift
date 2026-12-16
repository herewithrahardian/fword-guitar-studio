import Foundation

/// What was recorded. It changes how pitch frames are turned into notes.
public enum AudioSourceKind: String, CaseIterable, Codable, Sendable, Identifiable {
    /// A single guitar line (one note at a time).
    case guitar
    /// Humming, singing or whistling a melody.
    case voice
    /// A full song with several instruments: the lead line is followed (on the device by
    /// `LeadMelodyExtractor`, on the server after source separation).
    case fullSong
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .guitar: "Guitar (one note at a time)"
        case .voice: "Voice / humming"
        case .fullSong: "Full band (lead line)"
        }
    }
}

/// A detected note in seconds, before it is fitted to a tempo grid. Produced on the device by
/// `NoteSegmenter`, or by the server's full-song transcriber, then quantized by `MelodyTranscriber`.
public struct RawNote: Codable, Hashable, Sendable {
    /// Sounding MIDI pitch.
    public var pitch: Int
    /// Start and end in seconds from the start of the recording.
    public var onset: Double
    public var offset: Double
    /// 0...1: how sure the detector is about this note.
    public var confidence: Double
    /// 0...1 loudness.
    public var velocity: Double
    /// Detected playing technique (guitar only): legato links and vibrato.
    public var technique: Technique

    public init(pitch: Int, onset: Double, offset: Double, confidence: Double = 1, velocity: Double = 0.7, technique: Technique = .normal) {
        self.pitch = pitch
        self.onset = onset
        self.offset = offset
        self.confidence = confidence
        self.velocity = velocity
        self.technique = technique
    }

    public var duration: Double { offset - onset }

    private enum CodingKeys: String, CodingKey { case pitch, onset, offset, confidence, velocity, technique }

    /// Tolerant decoding: the server's transcriber sends no technique (and may omit confidence/velocity).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pitch = try c.decode(Int.self, forKey: .pitch)
        onset = try c.decode(Double.self, forKey: .onset)
        offset = try c.decode(Double.self, forKey: .offset)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 1
        velocity = try c.decodeIfPresent(Double.self, forKey: .velocity) ?? 0.7
        technique = try c.decodeIfPresent(Technique.self, forKey: .technique) ?? .normal
    }
}

/// Turns pitch frames into discrete notes: voicing and noise gate, octave-error repair,
/// note splits on pitch changes and on re-attacks (a new pluck of the same pitch), legato and
/// vibrato detection.
public struct NoteSegmenter: Sendable {
    public var source: AudioSourceKind
    /// Frames below this periodicity are treated as unpitched.
    public var minConfidence: Double
    /// Notes shorter than this (seconds) are dropped.
    public var minNoteDuration = 0.07
    /// The noise gate sits this many dB under the loudest frame.
    public var gateRangeDB = 34.0
    /// A rise of at least this many dB over the previous ~25 ms starts a new note.
    public var attackRiseDB = 4.5
    /// A new pitch must hold this long (seconds) before it splits the note.
    public var pitchChangeHold = 0.035
    /// Unvoiced gaps up to this long (seconds) do not end a note.
    public var maxGap = 0.03

    public init(source: AudioSourceKind) {
        self.source = source
        minConfidence = source == .guitar ? 0.6 : 0.5
    }

    public func segment(_ frames: [PitchFrame]) -> [RawNote] {
        guard frames.count > 4 else { return [] }
        let dt = frames.count > 1 ? frames[1].time - frames[0].time : 0.0058
        let db = frames.map(\.levelDB)
        let peak = db.max() ?? -120
        let gate = max(peak - gateRangeDB, -60)

        // 1. Voicing and a median-smoothed pitch track with octave errors folded back.
        var midi = [Double?](repeating: nil, count: frames.count)
        for (i, f) in frames.enumerated() {
            if let m = f.midi, f.confidence >= minConfidence, db[i] >= gate { midi[i] = m }
        }
        midi = Self.repairOctaves(midi, radius: 6)
        let smoothed = Self.medianFilter(midi, radius: 2)

        // 2. Attack frames (sudden level rises above the gate).
        let lookback = max(2, Int((0.025 / dt).rounded()))
        var attack = [Bool](repeating: false, count: frames.count)
        for i in lookback..<frames.count where db[i] > gate + 6 {
            let prevMin = db[(i - lookback)..<i].min() ?? db[i]
            if db[i] - prevMin >= attackRiseDB { attack[i] = true }
        }
        // Keep only the first frame of each attack burst.
        var lastAttack = -1000
        let refractory = Int((0.06 / dt).rounded())
        for i in attack.indices where attack[i] {
            if i - lastAttack < refractory { attack[i] = false } else { lastAttack = i }
        }

        // 3. Walk the frames and cut notes.
        var notes: [RawNote] = []
        var current: (start: Int, values: [Double], peakDB: Double, conf: [Double], legato: Bool, glide: Bool)?
        var gap = 0
        var pendingStart = -1
        var pendingCount = 0
        let gapFrames = max(1, Int((maxGap / dt).rounded()))
        let holdFrames = max(2, Int((pitchChangeHold / dt).rounded()))

        func close(at end: Int) {
            guard let c = current else { return }
            if let n = makeNote(values: c.values, conf: c.conf, startTime: frames[c.start].time - dt / 2,
                                endTime: frames[min(end, frames.count - 1)].time + dt / 2, peakDB: c.peakDB,
                                gate: gate, topDB: peak, legato: c.legato, glide: c.glide) {
                notes.append(n)
            }
            current = nil
        }

        for i in frames.indices {
            guard let m = smoothed[i] else {
                if current != nil {
                    gap += 1
                    if gap > gapFrames { close(at: i - gap); gap = 0; pendingCount = 0 }
                }
                continue
            }
            let isAttack = attack[i] || (i > 0 && attack[i - 1])
            if current == nil {
                current = (i, [m], db[i], [frames[i].confidence], false, false)
                gap = 0; pendingCount = 0
                continue
            }
            if isAttack && i - current!.start > holdFrames {
                close(at: i - 1)
                current = (i, [m], db[i], [frames[i].confidence], false, false)
                gap = 0; pendingCount = 0
                continue
            }
            gap = 0
            let centre = Self.median(current!.values.suffix(24))
            if abs(m - centre) >= 0.65 {
                if pendingCount == 0 { pendingStart = i }
                pendingCount += 1
                if pendingCount >= holdFrames {
                    // Pitch moved without a new attack: legato transition (hammer-on, pull-off or slide).
                    let glideFrames = (pendingStart..<i).filter { j in
                        guard let v = smoothed[j] else { return false }
                        return abs(v - centre) > 0.65 && abs(v - (smoothed[i] ?? v)) > 0.65
                    }.count
                    close(at: pendingStart - 1)
                    let values = (pendingStart...i).compactMap { smoothed[$0] }
                    current = (pendingStart, values, db[pendingStart...i].max() ?? db[i],
                               (pendingStart...i).map { frames[$0].confidence }, true, glideFrames >= 2)
                    pendingCount = 0
                }
            } else {
                pendingCount = 0
                current!.values.append(m)
                current!.conf.append(frames[i].confidence)
                current!.peakDB = max(current!.peakDB, db[i])
            }
            if pendingCount > 0 {
                current!.peakDB = max(current!.peakDB, db[i])
            }
        }
        close(at: frames.count - 1)
        return clean(notes)
    }

    private func makeNote(values: [Double], conf: [Double], startTime: Double, endTime: Double, peakDB: Double,
                          gate: Double, topDB: Double, legato: Bool, glide: Bool) -> RawNote? {
        guard endTime - startTime >= minNoteDuration * 0.5, !values.isEmpty else { return nil }
        // Skip the attack (first 15 %) where plucked strings are slightly sharp.
        let body = values.count > 6 ? Array(values.dropFirst(values.count * 15 / 100)) : values
        let centre = Self.median(body)
        let pitch = Int(centre.rounded())
        let velocity = max(0.15, min(1, 0.35 + 0.65 * (peakDB - gate) / max(1, topDB - gate)))
        // Legato links are kept for every source here so clean() can merge fragments;
        // clean() removes techniques again for voice recordings.
        var technique = Technique.normal
        let dur = endTime - startTime
        let deviation = body.map { abs($0 - centre) }
        let meanDev = deviation.reduce(0, +) / Double(max(1, deviation.count))
        if legato {
            technique = glide ? .slide : .hammerOn // direction fixed in clean()
        } else if dur > 0.25 && meanDev > 0.15 && meanDev < 0.9 && Self.crossings(body, around: centre) >= 4 {
            technique = .vibrato
        }
        let confidence = conf.reduce(0, +) / Double(max(1, conf.count))
        return RawNote(pitch: pitch, onset: startTime, offset: endTime, confidence: confidence, velocity: velocity, technique: technique)
    }

    /// Drops blips, merges fragments of one held note and fixes legato directions.
    private func clean(_ input: [RawNote]) -> [RawNote] {
        var out: [RawNote] = []
        // Onset of a new pluck whose first frames were too unsteady to keep as a note.
        var reattack: Double?
        for n in input {
            if n.duration < minNoteDuration {
                // A pluck that cut the note before it, but whose pitch wobbled at first (the new
                // attack over the old vibration often reads an octave off for a few frames):
                // the note that follows within a moment is this pluck, not a legato change.
                if !n.technique.isLegatoFromPrevious, let last = out.last, n.onset - last.offset < maxGap { reattack = n.onset }
                // A very short fragment glued to the previous note with the same pitch extends it.
                if var last = out.last, last.pitch == n.pitch, n.onset - last.offset < maxGap {
                    last.offset = n.offset; out[out.count - 1] = last
                }
                continue
            }
            if let r = reattack, n.technique == .hammerOn || n.technique == .slide, n.onset - r < 0.12 {
                reattack = nil
                if var last = out.last, last.offset > r { last.offset = r; out[out.count - 1] = last }
                var note = n
                note.onset = r
                note.technique = .normal
                out.append(note)
                continue
            }
            reattack = nil
            if var last = out.last, last.pitch == n.pitch, n.technique == .hammerOn || n.technique == .slide {
                // Legato "change" back to the same pitch: just one longer note.
                last.offset = n.offset; out[out.count - 1] = last
                continue
            }
            var note = n
            if note.technique == .hammerOn, let last = out.last, note.pitch < last.pitch { note.technique = .pullOff }
            if note.technique == .hammerOn || note.technique == .pullOff,
               let last = out.last, abs(note.pitch - last.pitch) > 4 { note.technique = .slide }
            if note.technique.isLegatoFromPrevious, out.isEmpty { note.technique = .normal }
            out.append(note)
        }
        if source != .guitar {
            for i in out.indices { out[i].technique = .normal }
        }
        return out
    }

    // MARK: helpers

    static func median<C: Collection>(_ values: C) -> Double where C.Element == Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        let n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    static func medianFilter(_ x: [Double?], radius: Int) -> [Double?] {
        var out = x
        for i in x.indices where x[i] != nil {
            let lo = max(0, i - radius), hi = min(x.count - 1, i + radius)
            let window = (lo...hi).compactMap { x[$0] }
            out[i] = median(window)
        }
        return out
    }

    /// Frames an octave (or two) away from their neighbourhood are folded back: YIN occasionally
    /// locks onto a sub- or super-harmonic for a frame or two.
    static func repairOctaves(_ x: [Double?], radius: Int) -> [Double?] {
        var out = x
        for i in x.indices {
            guard let v = x[i] else { continue }
            let lo = max(0, i - radius), hi = min(x.count - 1, i + radius)
            let neighbours = (lo...hi).filter { $0 != i }.compactMap { x[$0] }
            guard neighbours.count >= 3 else { continue }
            let m = median(neighbours)
            for k in [-24.0, -12.0, 12.0, 24.0] where abs(v + k - m) < 1.0 && abs(v - m) > 6 {
                out[i] = v + k
            }
        }
        return out
    }

    static func crossings(_ values: [Double], around centre: Double) -> Int {
        var count = 0
        var lastSign = 0
        for v in values {
            let d = v - centre
            guard abs(d) > 0.1 else { continue }
            let s = d > 0 ? 1 : -1
            if lastSign != 0 && s != lastSign { count += 1 }
            lastSign = s
        }
        return count
    }
}
