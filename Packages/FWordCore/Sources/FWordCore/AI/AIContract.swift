import Foundation

/// JSON contract between the F WORD app and the AI backend (see docs/AI_CONTRACT.md).
/// All times are in quarter-note beats, pitches are sounding MIDI numbers.
public enum AIContract {
    public static let version = 1

    public struct Request: Codable, Sendable, Equatable {
        public var contractVersion: Int
        public var genre: String
        public var mood: String
        public var style: String
        public var key: KeyDTO
        public var scale: String
        public var bpm: Int
        public var timeSignature: TimeSignatureDTO
        public var bars: Int
        public var difficulty: String
        public var guitarType: String
        public var tuning: TuningDTO
        public var capo: Int
        /// Lowest and highest sounding MIDI pitch playable with this tuning, capo and difficulty.
        public var playableRange: RangeDTO
        /// Optional phrasing preset id (PlayerInfluence raw value). The server keeps its own
        /// description of each preset; no player name is sent to the model.
        public var influence: String?
        /// Chords the user chose on the chord pad, laid over the bars. Nil = the AI chooses.
        public var chords: [ChordDTO]?

        public init(_ r: GenerationRequest) {
            contractVersion = AIContract.version
            genre = r.genre.rawValue
            mood = r.mood.rawValue
            style = r.style.rawValue
            key = KeyDTO(root: r.key.tonicName, mode: r.key.mode.rawValue)
            scale = r.scale.rawValue
            bpm = r.tempo
            timeSignature = TimeSignatureDTO(beats: r.timeSignature.beats, beatUnit: r.timeSignature.beatUnit)
            bars = r.bars
            difficulty = r.difficulty.rawValue
            guitarType = r.guitarType.rawValue
            tuning = TuningDTO(name: r.tuning.name, openStringsMidi: r.tuning.openStrings)
            capo = r.capo
            let m = FretboardMapper(tuning: r.tuning, capo: r.capo, maxFret: min(r.guitarType.fretCount, r.difficulty.maxFret), difficulty: r.difficulty)
            playableRange = RangeDTO(lowestMidi: m.lowestPitch, highestMidi: m.highestPitch)
            influence = r.influence?.rawValue
            if let p = r.chordProgression, !p.symbols.isEmpty {
                chords = ChordPad.layout(p.symbols, barsPerChord: p.barsPerChord, bars: r.bars, timeSignature: r.timeSignature)
                    .map { ChordDTO(symbol: $0.symbol, startBeat: Ticks.toBeats($0.start), durationBeats: Ticks.toBeats($0.duration)) }
            }
        }
    }

    public struct KeyDTO: Codable, Sendable, Equatable { public var root: String; public var mode: String }
    public struct TimeSignatureDTO: Codable, Sendable, Equatable { public var beats: Int; public var beatUnit: Int }
    public struct TuningDTO: Codable, Sendable, Equatable { public var name: String; public var openStringsMidi: [Int] }
    public struct RangeDTO: Codable, Sendable, Equatable { public var lowestMidi: Int; public var highestMidi: Int }

    public struct ChordDTO: Codable, Sendable, Equatable {
        public var symbol: String
        public var startBeat: Double
        public var durationBeats: Double
        public init(symbol: String, startBeat: Double, durationBeats: Double) {
            self.symbol = symbol
            self.startBeat = startBeat
            self.durationBeats = durationBeats
        }
    }
    public struct SectionDTO: Codable, Sendable, Equatable {
        public var name: String
        public var startBar: Int
        public var bars: Int
    }

    public struct NoteDTO: Codable, Sendable, Equatable {
        public var pitchMidi: Int
        public var startBeat: Double
        public var durationBeats: Double
        public var velocity: Int
        public var technique: String
        public var bendSemitones: Double?
    }

    public struct Song: Codable, Sendable, Equatable {
        public var title: String
        public var genre: String
        public var key: KeyDTO
        public var scale: String
        public var bpm: Int
        public var timeSignature: TimeSignatureDTO
        public var bars: Int
        public var sections: [SectionDTO]
        public var notes: [NoteDTO]
        /// The chords the melody is written over (absent from older servers).
        public var chords: [ChordDTO]?
    }

    /// Envelope returned by the backend.
    public struct Response: Codable, Sendable {
        public var song: Song
        public var model: String
        public var contractVersion: Int
    }

    public enum ConversionError: Error, Sendable, CustomStringConvertible {
        case unsupportedVersion(Int)
        case invalid(String)
        case validation([ValidationIssue])
        public var description: String {
            switch self {
            case .unsupportedVersion(let v): "The AI server uses contract version \(v); this app understands version \(AIContract.version)."
            case .invalid(let why): "The AI response was not valid: \(why)"
            case .validation(let issues): "The AI response failed validation: " + issues.prefix(3).map(\.message).joined(separator: " ")
            }
        }
    }

    /// Converts an AI response into a validated, fretboard-mapped Composition.
    /// The user's request stays authoritative for tuning, capo, guitar type and difficulty.
    public static func composition(from response: Response, request: GenerationRequest) throws -> GenerationResult {
        guard response.contractVersion == version else { throw ConversionError.unsupportedVersion(response.contractVersion) }
        let song = response.song
        let ts = TimeSignature(beats: song.timeSignature.beats, beatUnit: song.timeSignature.beatUnit)
        guard ts.isValid else { throw ConversionError.invalid("time signature \(ts.displayName)") }
        guard GenerationRequest.barRange.contains(song.bars) else { throw ConversionError.invalid("\(song.bars) bars") }
        guard GenerationRequest.tempoRange.contains(song.bpm) else { throw ConversionError.invalid("tempo \(song.bpm)") }
        guard !song.notes.isEmpty else { throw ConversionError.invalid("no notes") }

        var warnings: [String] = []
        let mode = KeyMode(rawValue: song.key.mode) ?? request.key.mode
        let key = MusicKey.parse(root: song.key.root, mode: mode) ?? request.key
        if key != request.key { warnings.append("The AI wrote in \(key.displayName) instead of \(request.key.displayName).") }
        let scale = ScaleType(rawValue: song.scale) ?? request.scale

        var notes: [NoteEvent] = []
        let totalTicks = song.bars * ts.measureTicks
        for dto in song.notes {
            // Quantize to the 32nd/triplet grid used everywhere in the app.
            let g = CompositionValidator.gridTicks
            let start = Int((Double(Ticks.fromBeats(dto.startBeat)) / Double(g)).rounded()) * g
            var duration = max(g, Int((Double(Ticks.fromBeats(dto.durationBeats)) / Double(g)).rounded()) * g)
            guard start >= 0, start < totalTicks else { continue }
            duration = min(duration, totalTicks - start)
            let technique = Technique(rawValue: dto.technique) ?? .normal
            notes.append(NoteEvent(pitch: dto.pitchMidi, start: start, duration: duration,
                                   velocity: min(127, max(1, dto.velocity)), technique: technique,
                                   bendSemitones: technique == .bend ? (dto.bendSemitones ?? 2) : nil))
        }
        notes.sort { $0.start < $1.start }
        // Enforce monophony: drop notes starting at the same time, trim overlaps.
        var mono: [NoteEvent] = []
        var trimmed = 0
        for n in notes {
            if var last = mono.last {
                if n.start == last.start { trimmed += 1; continue }
                if last.end > n.start {
                    last.duration = n.start - last.start
                    mono[mono.count - 1] = last
                    trimmed += 1
                }
            }
            mono.append(n)
        }
        if trimmed > 0 { warnings.append("\(trimmed) overlapping notes were trimmed to keep a single guitar line.") }

        var sections: [SongSection] = []
        for s in song.sections {
            guard let kind = SectionKind(rawValue: s.name), s.startBar >= 0, s.bars > 0, s.startBar + s.bars <= song.bars else { continue }
            if let last = sections.last, s.startBar < last.endBar { continue }
            sections.append(SongSection(kind: kind, startBar: s.startBar, barCount: s.bars))
        }
        if sections.isEmpty { sections = [SongSection(kind: .verse, startBar: 0, barCount: song.bars)] }

        let maxBend = request.guitarType.maxBend
        for i in mono.indices where mono[i].technique == .bend {
            mono[i].bendSemitones = min(maxBend, max(0.5, mono[i].bendSemitones ?? 2))
        }

        var comp = Composition(
            title: song.title.isEmpty ? "Untitled" : String(song.title.prefix(60)),
            genre: Genre(rawValue: song.genre) ?? request.genre, mood: request.mood, style: request.style,
            key: key, scale: scale, tempo: song.bpm, timeSignature: ts, barCount: song.bars,
            difficulty: request.difficulty, guitarType: request.guitarType, tuning: request.tuning, capo: request.capo,
            sections: sections, notes: mono, source: .cloudAI(model: response.model))
        if let p = request.chordProgression, !p.symbols.isEmpty {
            // The user's chords stay authoritative.
            comp.chords = ChordPad.layout(p.symbols, barsPerChord: p.barsPerChord, bars: song.bars, timeSignature: ts)
        } else if let dtos = song.chords {
            var cache = ChordInfo.Cache()
            let g = Ticks.quarter / 2
            let events = dtos.compactMap { d -> ChordEvent? in
                guard let info = cache.info(d.symbol) else { return nil }
                let start = Int((Double(Ticks.fromBeats(d.startBeat)) / Double(g)).rounded()) * g
                let length = max(g, Int((Double(Ticks.fromBeats(d.durationBeats)) / Double(g)).rounded()) * g)
                return start >= 0 ? ChordEvent(start: start, duration: length, symbol: info.symbol) : nil
            }
            let readable = events.count
            comp.chords = Composition.tidy(events, totalTicks: totalTicks)
            if readable < dtos.count { warnings.append("\(dtos.count - readable) chord symbol(s) from the AI could not be read and were left out.") }
        }
        let mapped = FretboardMapper(composition: comp).map(comp.notes, secondsPerTick: comp.secondsPerTick)
        comp.notes = mapped.notes
        warnings += mapped.warnings.map(\.message)
        let report = CompositionValidator().validate(comp)
        guard report.isValid else { throw ConversionError.validation(report.errors) }
        warnings += report.warnings.map(\.message)
        return GenerationResult(composition: comp, warnings: warnings)
    }

    /// Encodes a composition in the same contract shape (useful for debugging and tests).
    public static func song(from c: Composition) -> Song {
        Song(title: c.title, genre: c.genre.rawValue, key: KeyDTO(root: c.key.tonicName, mode: c.key.mode.rawValue),
             scale: c.scale.rawValue, bpm: c.tempo,
             timeSignature: TimeSignatureDTO(beats: c.timeSignature.beats, beatUnit: c.timeSignature.beatUnit),
             bars: c.barCount,
             sections: c.sections.map { SectionDTO(name: $0.kind.rawValue, startBar: $0.startBar, bars: $0.barCount) },
             notes: c.notes.map { NoteDTO(pitchMidi: $0.pitch, startBeat: Ticks.toBeats($0.start), durationBeats: Ticks.toBeats($0.duration),
                                          velocity: $0.velocity, technique: $0.technique.rawValue, bendSemitones: $0.bendSemitones) },
             chords: c.chords.map { ChordDTO(symbol: $0.symbol, startBeat: Ticks.toBeats($0.start), durationBeats: Ticks.toBeats($0.duration)) })
    }
}
