import Foundation

/// A note prepared for the synthesizer, in samples relative to the start of the playback region.
public struct ScheduledNote: Sendable, Hashable {
    public var noteID: UUID
    public var startSample: Int
    public var endSample: Int
    public var pitch: Int
    public var velocity: Int
    public var string: Int
    public var fret: Int
    public var technique: Technique
    public var bendSemitones: Double
    /// True when the note continues the previous note's vibration on the same string (H/P/slide).
    public var legato: Bool
    /// True when the next note continues this one legato, so the string must not be muted at the end.
    public var holdsIntoNext: Bool
    public var previousPitch: Int?
}

public struct Click: Sendable, Hashable {
    public var sample: Int
    public var accent: Bool
}

public struct PlaybackOptions: Sendable, Hashable {
    /// Playback speed multiplier, 0.25...2.0 (practice mode uses 0.5...1.5).
    public var speed: Double = 1.0
    /// Bar range to play (0-based, end exclusive). nil = whole song.
    public var bars: Range<Int>? = nil
    public var loop: Bool = false
    public var countInBars: Int = 0
    /// Metronome clicks during playback (separate from the guitar sound).
    public var metronome: Bool = false
    /// Plays the chord track as a soft keyboard pad under the guitar.
    public var chordPad: Bool = false
    public init(speed: Double = 1.0, bars: Range<Int>? = nil, loop: Bool = false, countInBars: Int = 0, metronome: Bool = false,
                chordPad: Bool = false) {
        self.speed = speed
        self.bars = bars
        self.loop = loop
        self.countInBars = countInBars
        self.metronome = metronome
        self.chordPad = chordPad
    }
}

/// Converts a Composition into sample-accurate events: the guitar notes, optional metronome
/// clicks and, when asked for, the chord track as a keyboard pad. Nothing else (no drums or bass).
public struct PlaybackSchedule: Sendable {
    public var sampleRate: Double
    public var samplesPerTick: Double
    public var regionStartTick: Int
    public var regionEndTick: Int
    public var regionLengthSamples: Int
    public var countInSamples: Int
    public var loop: Bool
    public var notes: [ScheduledNote]
    /// Count-in clicks: sample positions relative to the start of the count-in (0...countInSamples).
    public var countInClicks: [Click]
    /// Metronome clicks relative to the region start.
    public var metronomeClicks: [Click]
    /// True for a strummed chord: every string keeps ringing instead of being damped by the next note.
    public var ringsTogether = false
    /// Chord-track pad chords (empty unless `PlaybackOptions.chordPad`).
    public var chords: [ScheduledChord] = []

    public init(composition c: Composition, options: PlaybackOptions, sampleRate: Double) {
        self.sampleRate = sampleRate
        let speed = min(2.0, max(0.25, options.speed))
        let secondsPerTick = c.secondsPerTick / speed
        samplesPerTick = secondsPerTick * sampleRate
        let mt = c.timeSignature.measureTicks
        let bars = options.bars.map { max(0, $0.lowerBound)..<min(c.barCount, max($0.lowerBound + 1, $0.upperBound)) } ?? 0..<c.barCount
        regionStartTick = bars.lowerBound * mt
        regionEndTick = bars.upperBound * mt
        regionLengthSamples = Int((Double(regionEndTick - regionStartTick) * samplesPerTick).rounded())
        loop = options.loop
        let spt = samplesPerTick
        let rs = regionStartTick
        let re = regionEndTick
        func sample(_ tick: Int) -> Int { Int((Double(tick - rs) * spt).rounded()) }

        let sorted = c.notes.sorted { $0.start < $1.start }
        var out: [ScheduledNote] = []
        for (i, n) in sorted.enumerated() where n.start >= rs && n.start < re {
            let prev = i > 0 ? sorted[i - 1] : nil
            let next = i + 1 < sorted.count ? sorted[i + 1] : nil
            let legato = n.technique.isLegatoFromPrevious && prev != nil && prev!.position?.string == n.position?.string
                && n.start - prev!.end <= Ticks.sixteenth / 2 && prev!.start >= rs
            let holds = next.map { nx in
                nx.technique.isLegatoFromPrevious && nx.position?.string == n.position?.string && nx.start - n.end <= Ticks.sixteenth / 2
                    && nx.start < re
            } ?? false
            let end = min(n.end, re)
            out.append(ScheduledNote(noteID: n.id, startSample: sample(n.start), endSample: sample(end), pitch: n.pitch,
                                     velocity: n.velocity, string: n.position?.string ?? 1, fret: n.position?.fret ?? 0,
                                     technique: n.technique, bendSemitones: n.bendSemitones ?? 0, legato: legato,
                                     holdsIntoNext: holds, previousPitch: legato ? prev?.pitch : nil))
        }
        notes = out

        let pulse = c.timeSignature.pulseTicks
        let pulses = c.timeSignature.pulsesPerMeasure
        countInSamples = Int((Double(options.countInBars * mt) * spt).rounded())
        countInClicks = (0..<(options.countInBars * pulses)).map {
            Click(sample: Int((Double($0 * pulse) * spt).rounded()), accent: $0 % pulses == 0)
        }
        if options.metronome {
            metronomeClicks = stride(from: rs, to: re, by: pulse).map {
                Click(sample: sample($0), accent: ($0 % mt) == 0)
            }
        } else {
            metronomeClicks = []
        }
        if options.chordPad {
            var cache = ChordInfo.Cache()
            var previous: [Int]?
            for ch in c.chords.sorted(by: { $0.start < $1.start }) where ch.end > rs && ch.start < re {
                guard let info = cache.info(ch.symbol) else { continue }
                let voicing = PadVoicer.voice(info, previous: previous)
                previous = voicing
                chords.append(ScheduledChord(chordID: ch.id, startSample: sample(max(ch.start, rs)), endSample: sample(min(ch.end, re)),
                                             pitches: voicing))
            }
        }
    }

    /// One chord on the pad, for trying a chord on the chord pad.
    public static func padPreview(symbol: String, sampleRate: Double, seconds: Double = 1.8) -> PlaybackSchedule? {
        guard let info = ChordInfo(symbol: symbol) else { return nil }
        let length = Int(seconds * sampleRate)
        var s = PlaybackSchedule(chordNotes: [], lengthSamples: length, sampleRate: sampleRate)
        s.ringsTogether = false
        s.chords = [ScheduledChord(chordID: UUID(), startSample: 0, endSample: Int(Double(length) * 0.7),
                                   pitches: PadVoicer.voice(info, previous: nil))]
        return s
    }

    /// A progression on the pad, each chord `secondsPerChord` long and voice-led from the last
    /// (the chord pad's "Play" button). Unreadable symbols are skipped; nil if none can be read.
    public static func padProgression(_ symbols: [String], secondsPerChord: Double, sampleRate: Double) -> PlaybackSchedule? {
        var cache = ChordInfo.Cache()
        let per = max(1, Int(secondsPerChord * sampleRate))
        var chords: [ScheduledChord] = []
        var previous: [Int]?
        for symbol in symbols {
            guard let info = cache.info(symbol) else { continue }
            let pitches = PadVoicer.voice(info, previous: previous)
            previous = pitches
            let start = chords.count * per
            chords.append(ScheduledChord(chordID: UUID(), startSample: start, endSample: start + per, pitches: pitches))
        }
        guard !chords.isEmpty else { return nil }
        var s = PlaybackSchedule(chordNotes: [], lengthSamples: chords.count * per + Int(0.6 * sampleRate), sampleRate: sampleRate)
        s.ringsTogether = false
        s.chords = chords
        return s
    }

    /// A chord shape strummed once from the lowest sounding string to the highest, every string
    /// left ringing. `frets[0]` is the 6th (lowest) string; nil = muted; frets count from the capo.
    public static func strum(frets: [Int?], tuning: Tuning, capo: Int = 0, sampleRate: Double,
                             strumSeconds: Double = 0.028, ringSeconds: Double = 2.6, velocity: Int = 96) -> PlaybackSchedule {
        var notes: [ScheduledNote] = []
        let end = Int(((strumSeconds * 6) + ringSeconds) * sampleRate)
        for (i, (open, fret)) in zip(tuning.openStrings, frets).enumerated() {
            guard let fret else { continue }
            let start = Int(Double(notes.count) * strumSeconds * sampleRate)
            // Later strings are hit a little softer, as in a real down-strum.
            let v = max(40, velocity - 3 * notes.count)
            notes.append(ScheduledNote(noteID: UUID(), startSample: start, endSample: end, pitch: open + capo + fret, velocity: v,
                                       string: tuning.openStrings.count - i, fret: fret + capo, technique: .normal,
                                       bendSemitones: 0, legato: false, holdsIntoNext: false, previousPitch: nil))
        }
        return PlaybackSchedule(chordNotes: notes, lengthSamples: end, sampleRate: sampleRate)
    }

    private init(chordNotes: [ScheduledNote], lengthSamples: Int, sampleRate: Double) {
        self.sampleRate = sampleRate
        samplesPerTick = sampleRate * 0.5 / Double(Ticks.quarter)
        regionStartTick = 0
        regionEndTick = Int(Double(lengthSamples) / samplesPerTick)
        regionLengthSamples = lengthSamples
        countInSamples = 0
        loop = false
        notes = chordNotes
        countInClicks = []
        metronomeClicks = []
        ringsTogether = true
    }

    /// Song tick for a synth position (position < 0 means count-in).
    public func tick(atPosition position: Int) -> Double {
        if position < 0 { return Double(regionStartTick) }
        return Double(regionStartTick) + Double(position) / samplesPerTick
    }

    public func position(forTick tick: Int) -> Int {
        Int((Double(min(max(tick, regionStartTick), regionEndTick) - regionStartTick) * samplesPerTick).rounded())
    }

    public var durationSeconds: Double { Double(regionLengthSamples) / sampleRate }
}
