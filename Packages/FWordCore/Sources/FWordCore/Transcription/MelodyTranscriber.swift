import Foundation

/// Settings for turning a recording into an editable melody.
public struct TranscriptionOptions: Codable, Hashable, Sendable {
    public var title: String
    public var source: AudioSourceKind
    /// Known tempo (BPM). nil = estimate it from the note onsets.
    public var tempo: Int?
    public var timeSignature: TimeSignature
    /// Where bar 1 starts, in seconds. nil = at the first detected note.
    public var gridOrigin: Double?
    public var guitarType: GuitarType
    public var tuning: Tuning
    public var capo: Int
    /// Move the melody by whole octaves into the guitar's range (always done for voice).
    public var fitToGuitarRange: Bool

    public init(title: String = "Transcription", source: AudioSourceKind = .guitar, tempo: Int? = nil,
                timeSignature: TimeSignature = .fourFour, gridOrigin: Double? = nil, guitarType: GuitarType = .cleanElectric,
                tuning: Tuning = .standard, capo: Int = 0, fitToGuitarRange: Bool = true) {
        self.title = title
        self.source = source
        self.tempo = tempo
        self.timeSignature = timeSignature
        self.gridOrigin = gridOrigin
        self.guitarType = guitarType
        self.tuning = tuning
        self.capo = capo
        self.fitToGuitarRange = fitToGuitarRange
    }
}

public struct TranscriptionResult: Sendable {
    public var composition: Composition
    public var rawNotes: [RawNote]
    public var estimatedTempo: Int
    public var tempoWasEstimated: Bool
    public var estimatedKey: MusicKey
    /// Octaves the melody was moved to fit the guitar (0 = as recorded).
    public var octaveShift: Int
    public var warnings: [String]
}

public enum TranscriptionError: Error, LocalizedError, Equatable {
    case noNotes
    case unsupportedSource
    case invalidOptions(String)

    public var errorDescription: String? {
        switch self {
        case .noNotes: "No clear melody was found. Record closer to the microphone, in a quiet room, one note at a time."
        case .unsupportedSource: "This kind of recording cannot be transcribed here."
        case .invalidOptions(let why): why
        }
    }
}

/// How notes are found in a recording.
public enum NoteDetector: String, CaseIterable, Codable, Sendable {
    /// Spotify's basic-pitch network, on the device (see `BasicPitchModel`). The default.
    case basicPitch
    /// The earlier signal-processing detector (YIN pitch tracking), kept for comparison and as a
    /// fallback if the network's weights cannot be loaded.
    case classic
}

/// Audio → editable melody: note detection, tempo and key estimation,
/// quantization to the rhythmic grid, octave fitting and fretboard mapping.
public enum MelodyTranscriber {

    /// Full on-device transcription of a mono recording: a guitar, a voice, or a full band
    /// (then the lead line is followed, see `MelodyLineSelector`).
    public static func transcribe(samples: [Float], sampleRate: Double, options: TranscriptionOptions,
                                  detector: NoteDetector = .basicPitch) throws -> TranscriptionResult {
        let raw = detectNotes(samples: samples, sampleRate: sampleRate, source: options.source, detector: detector)
        return try compose(raw, options: options, onDevice: true)
    }

    /// Note detection only (seconds, no grid).
    public static func detectNotes(samples: [Float], sampleRate: Double, source: AudioSourceKind,
                                   detector: NoteDetector = .basicPitch) -> [RawNote] {
        if detector == .basicPitch, let analysis = try? BasicPitchTranscription.analyze(samples: samples, sampleRate: sampleRate, source: source) {
            return BasicPitchTranscription.rawNotes(analysis.line)
        }
        return classicNotes(samples: samples, sampleRate: sampleRate, source: source)
    }

    /// The earlier detector: YIN pitch tracking (or the full-band salience tracker) + `NoteSegmenter`.
    public static func classicNotes(samples: [Float], sampleRate: Double, source: AudioSourceKind) -> [RawNote] {
        let frames: [PitchFrame]
        if source == .fullSong {
            frames = LeadMelodyExtractor().analyze(normalized(samples), sampleRate: sampleRate)
        } else {
            var tracker = PitchTracker()
            if source == .voice { tracker.maxFrequency = 1_800; tracker.minFrequency = 65 }
            frames = tracker.analyze(normalized(samples), sampleRate: sampleRate)
        }
        return NoteSegmenter(source: source).segment(frames)
    }

    /// Fits detected notes (from the device or the server) to a tempo grid and builds a Composition.
    public static func compose(_ input: [RawNote], options: TranscriptionOptions, onDevice: Bool = true) throws -> TranscriptionResult {
        guard options.tuning.isValid else { throw TranscriptionError.invalidOptions("The tuning is not valid.") }
        guard (0...12).contains(options.capo) else { throw TranscriptionError.invalidOptions("Capo must be 0–12.") }
        guard options.timeSignature.isValid else { throw TranscriptionError.invalidOptions("Unsupported time signature.") }
        if let t = options.tempo, !GenerationRequest.tempoRange.contains(t) {
            throw TranscriptionError.invalidOptions("Tempo must be 40–220 BPM.")
        }
        var raw = input.filter { $0.offset > $0.onset && (0...127).contains($0.pitch) }.sorted { $0.onset < $1.onset }
        if let origin = options.gridOrigin { raw = raw.filter { $0.offset > origin + 0.03 } }
        guard !raw.isEmpty else { throw TranscriptionError.noNotes }
        var warnings: [String] = []

        // Tempo.
        let tempoWasEstimated = options.tempo == nil
        let bpm: Int
        if let t = options.tempo { bpm = t } else { bpm = TempoEstimator.estimate(raw) }
        let secondsPerTick = 60.0 / Double(bpm) / Double(Ticks.perQuarter)
        let origin = options.gridOrigin ?? raw[0].onset
        let grid = Ticks.sixteenth

        // Quantize onsets and offsets to 16th notes.
        var events: [(start: Int, end: Int, raw: RawNote)] = []
        for n in raw {
            let s = Int(((max(n.onset, origin) - origin) / secondsPerTick / Double(grid)).rounded()) * grid
            var e = Int(((n.offset - origin) / secondsPerTick / Double(grid)).rounded()) * grid
            if e <= s { e = s + grid }
            if let last = events.last {
                if s <= last.start {
                    // Two onsets on one grid point: keep the more confident note.
                    if n.confidence * n.duration > last.raw.confidence * last.raw.duration {
                        events[events.count - 1] = (last.start, max(e, last.start + grid), n)
                    }
                    continue
                }
                if s < last.end { events[events.count - 1].end = s }
                // Close short gaps: plucked notes and sung notes usually connect.
                let maxFill = options.source == .guitar ? Ticks.eighth : Ticks.sixteenth
                if s > events[events.count - 1].end && s - events[events.count - 1].end <= maxFill {
                    events[events.count - 1].end = s
                }
            }
            events.append((s, e, n))
        }

        // Length: at most 64 bars.
        let measure = options.timeSignature.measureTicks
        let maxTicks = GenerationRequest.barRange.upperBound * measure
        if let last = events.last, last.end > maxTicks {
            let dropped = events.filter { $0.start >= maxTicks }.count
            events = events.filter { $0.start < maxTicks }
            if !events.isEmpty { events[events.count - 1].end = min(events[events.count - 1].end, maxTicks) }
            warnings.append("Only the first \(GenerationRequest.barRange.upperBound) bars were kept (\(dropped) later notes left out).")
        }
        guard !events.isEmpty else { throw TranscriptionError.noNotes }
        let barCount = max(1, Int((Double(events.last!.end) / Double(measure)).rounded(.up)))

        // Octave fitting.
        let probe = FretboardMapper(tuning: options.tuning, capo: options.capo, maxFret: options.guitarType.fretCount, difficulty: .professional)
        let pitches = events.map(\.raw.pitch)
        var shift = 0
        if options.fitToGuitarRange || options.source != .guitar {
            shift = bestOctaveShift(pitches, range: probe.playableRange, preferMedian: options.source == .voice ? 64 : nil)
        }
        if shift != 0 {
            warnings.append(shift > 0 ? "Moved up \(shift) octave\(shift == 1 ? "" : "s") to fit the guitar." : "Moved down \(-shift) octave\(shift == -1 ? "" : "s") to fit the guitar.")
        }
        var folded = 0
        var notes: [NoteEvent] = events.map { ev in
            var p = ev.raw.pitch + 12 * shift
            if !probe.isPlayable(p) { p = probe.foldIntoRange(p); folded += 1 }
            let velocity = max(30, min(127, Int((ev.raw.velocity * 110).rounded()) + 10))
            var technique = ev.raw.technique
            if technique == .bend { technique = .normal }
            return NoteEvent(pitch: p, start: ev.start, duration: ev.end - ev.start, velocity: velocity, technique: technique)
        }
        if folded > 0 { warnings.append("\(folded) note\(folded == 1 ? "" : "s") outside the guitar's range moved by an octave.") }
        // Legato only makes sense directly after another note.
        for i in notes.indices where notes[i].technique.isLegatoFromPrevious {
            if i == 0 || notes[i - 1].end != notes[i].start || notes[i - 1].pitch == notes[i].pitch { notes[i].technique = .normal }
        }

        // Key.
        let key = KeyEstimator.estimate(notes)
        let mapper = FretboardMapper(tuning: options.tuning, capo: options.capo, maxFret: min(options.guitarType.fretCount, Difficulty.professional.maxFret + 3), difficulty: .professional)
        let mapped = mapper.map(notes, secondsPerTick: secondsPerTick)
        warnings += Array(Set(mapped.warnings.map(\.message))).sorted().prefix(3)

        let detail = onDevice ? "Transcribed on this device" : "Transcribed by the F WORD server"
        let composition = Composition(
            title: options.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Transcription" : options.title,
            genre: .pop, mood: .emotional, style: .mainMelody, key: key,
            scale: key.mode == .major ? .major : .minor, tempo: bpm, timeSignature: options.timeSignature,
            barCount: barCount, difficulty: .professional, guitarType: options.guitarType, tuning: options.tuning,
            capo: options.capo, sections: [], notes: mapped.notes,
            source: .transcription(onDevice: onDevice, input: options.source), sourceDetail: detail)
        let report = CompositionValidator().validate(composition)
        if !report.isValid { throw ValidationFailure(issues: report.errors) }
        if tempoWasEstimated {
            warnings.insert("Tempo estimated at \(bpm) BPM. If the rhythm looks wrong, enter the tempo and transcribe again.", at: 0)
        }
        return TranscriptionResult(composition: composition, rawNotes: raw, estimatedTempo: bpm, tempoWasEstimated: tempoWasEstimated,
                                   estimatedKey: key, octaveShift: shift, warnings: warnings)
    }

    /// Peak-normalises to −1 dBFS so the noise gate and level thresholds behave the same for
    /// quiet and loud recordings.
    static func normalized(_ x: [Float]) -> [Float] {
        let peak = x.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 1e-6 else { return x }
        let g = 0.89 / peak
        return x.map { $0 * g }
    }

    /// Octave shift (−3...3) that puts the most notes inside `range`. For voice, the shift also pulls
    /// the median towards `preferMedian`; for guitar, small gains do not justify a shift.
    static func bestOctaveShift(_ pitches: [Int], range: ClosedRange<Int>, preferMedian: Int?) -> Int {
        guard !pitches.isEmpty else { return 0 }
        let median = pitches.sorted()[pitches.count / 2]
        var best = 0
        var bestScore = -Double.infinity
        for k in -3...3 {
            let inside = pitches.filter { range.contains($0 + 12 * k) }.count
            var score = Double(inside) * 10
            if let target = preferMedian {
                score -= abs(Double(median + 12 * k - target)) / 12 * 4
            } else {
                // A guitar recording is already in guitar range: only shift when that brings in
                // at least a third of the notes (single stray notes are folded individually).
                score -= Double(abs(k)) * Double(pitches.count) * 10 / 3
            }
            if score > bestScore { bestScore = score; best = k }
        }
        return best
    }
}

/// Tempo from note onsets: autocorrelation of a smoothed onset train, scored over beat periods of
/// 60–200 BPM with their double and quadruple periods, a mild preference for 80–140 BPM, then
/// refined so the onsets sit as close as possible to a 16th-note grid.
public enum TempoEstimator {
    public static func estimate(_ notes: [RawNote]) -> Int {
        let onsets = notes.map(\.onset)
        guard onsets.count >= 3, let first = onsets.first, let last = onsets.last, last - first > 0.5 else { return 100 }
        let res = 0.005
        let length = Int((last - first) / res) + 200
        var train = [Double](repeating: 0, count: length)
        let sigma = 0.012 / res
        for (n, o) in zip(notes, onsets) {
            let c = (o - first) / res
            let w = 0.5 + n.velocity
            for k in max(0, Int(c - 4 * sigma))...min(length - 1, Int(c + 4 * sigma)) {
                let d = (Double(k) - c) / sigma
                train[k] += w * exp(-0.5 * d * d)
            }
        }
        func ac(_ lagSeconds: Double) -> Double {
            let lag = Int((lagSeconds / res).rounded())
            guard lag > 0 && lag < length else { return 0 }
            var s = 0.0
            for i in 0..<(length - lag) { s += train[i] * train[i + lag] }
            return s
        }
        var bestBPM = 100.0
        var bestScore = -Double.infinity
        var bpm = 60.0
        while bpm <= 200 {
            let p = 60 / bpm
            let score = ac(p) + 0.6 * ac(2 * p) + 0.35 * ac(4 * p) + 0.25 * ac(p / 2)
            let prior = exp(-0.5 * pow(log2(bpm / 110) / 0.55, 2))
            let total = score * (0.55 + 0.45 * prior)
            if total > bestScore { bestScore = total; bestBPM = bpm }
            bpm += 1
        }
        // Refine within ±4 %: how tightly the onsets line up with a 16th-note grid
        // (circular coherence of the onset phases), measured every 0.1 BPM.
        func coherence(_ bpm: Double) -> Double {
            let step = 60.0 / bpm / 4
            var re = 0.0, im = 0.0, total = 0.0
            for (n, o) in zip(notes, onsets) {
                let w = 0.5 + n.velocity
                let phase = 2 * Double.pi * (o - first) / step
                re += w * cos(phase); im += w * sin(phase); total += w
            }
            return (re * re + im * im).squareRoot() / max(total, 1e-9)
        }
        func refine(_ centre: Double) -> (bpm: Double, coherence: Double) {
            var refinedBPM = centre
            var bestC = coherence(centre)
            var b = centre * 0.96
            while b <= centre * 1.04 {
                let c = coherence(b) - 0.15 * abs(b - centre) / centre
                if c > bestC { bestC = c; refinedBPM = b }
                b += 0.1
            }
            return (refinedBPM, coherence(refinedBPM))
        }
        // Tempo octave: a melody at 60 BPM in 16ths looks like 120 BPM in 8ths. Prefer the reading
        // whose 16th grid fits the onsets, and among equally good fits the one nearest 105 BPM.
        var choice = refine(bestBPM)
        var choiceScore = -Double.infinity
        for factor in [0.5, 1.0, 2.0] {
            let centre = bestBPM * factor
            guard centre >= 50 && centre <= 200 else { continue }
            let r = refine(centre)
            let score = r.coherence - 0.18 * abs(log2(r.bpm / 105))
            if score > choiceScore { choiceScore = score; choice = r }
        }
        let refinedBPM = choice.bpm
        let refined = Int(refinedBPM.rounded())
        return min(max(refined, GenerationRequest.tempoRange.lowerBound), GenerationRequest.tempoRange.upperBound)
    }
}

/// Key from note durations with the Krumhansl–Kessler key profiles.
public enum KeyEstimator {
    static let majorProfile = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minorProfile = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    public static func estimate(_ notes: [NoteEvent]) -> MusicKey {
        var histogram = [Double](repeating: 0, count: 12)
        for n in notes { histogram[((n.pitch % 12) + 12) % 12] += Double(n.duration) }
        if let last = notes.last { histogram[((last.pitch % 12) + 12) % 12] += Double(last.duration) } // final note weighs more
        guard histogram.contains(where: { $0 > 0 }) else { return MusicKey(tonic: 0, mode: .major) }
        var best = MusicKey(tonic: 0, mode: .major)
        var bestR = -Double.infinity
        for tonic in 0..<12 {
            for (mode, profile) in [(KeyMode.major, majorProfile), (KeyMode.minor, minorProfile)] {
                let rotated = (0..<12).map { profile[(($0 - tonic) % 12 + 12) % 12] }
                let r = correlation(histogram, rotated)
                if r > bestR { bestR = r; best = MusicKey(tonic: tonic, mode: mode) }
            }
        }
        return best
    }

    static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
        var num = 0.0, da = 0.0, db = 0.0
        for i in 0..<12 { num += (a[i] - ma) * (b[i] - mb); da += (a[i] - ma) * (a[i] - ma); db += (b[i] - mb) * (b[i] - mb) }
        return da > 0 && db > 0 ? num / (da * db).squareRoot() : 0
    }
}
