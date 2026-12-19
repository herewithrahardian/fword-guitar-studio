import XCTest
@testable import FWordCore

/// Runs the on-device transcription and the fretboard mapper over GuitarSet's solo takes, real
/// guitar recordings with the strings the players used (see eval/guitarset/README.md).
///
/// Skipped unless FWORD_GUITARSET names a folder made by eval/guitarset/prepare.py; the dataset is
/// not part of the repository. Writes swift-out.json into that folder, which
/// eval/guitarset/score.py compares with the reference. If server-notes.json is there too (from
/// eval/guitarset/server_notes.py), the server's notes are mapped to strings here as well, as the
/// app does with them. FWORD_GUITARSET_LIMIT=n runs only the first n takes.
final class GuitarSetEvalTests: XCTestCase {
    struct Reference: Codable { var onset: Double, offset: Double, pitch: Int, string: Int, fret: Int }
    struct Entry: Codable {
        var id: String
        var tempo: Double?
        var audio: String
        var sampleRate: Double
        var topLine: [Reference]
    }
    struct ServerNote: Codable { var pitch: Int, onset: Double, offset: Double, confidence: Double?, velocity: Double? }
    struct ServerTake: Codable { var line: [ServerNote] }
    struct Out: Codable {
        var onset: Double, offset: Double, pitch: Int
        var string: Int?, fret: Int?
        var technique: String
    }

    func testRunGuitarSet() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["FWORD_GUITARSET"] else {
            throw XCTSkip("Set FWORD_GUITARSET to a folder made by eval/guitarset/prepare.py to run the GuitarSet benchmark.")
        }
        let folder = URL(fileURLWithPath: dir)
        var entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        if let n = env["FWORD_GUITARSET_LIMIT"].flatMap(Int.init), n > 0 { entries = Array(entries.prefix(n)) }
        let serverURL = folder.appendingPathComponent("server-notes.json")
        let server = FileManager.default.fileExists(atPath: serverURL.path)
            ? try JSONDecoder().decode([String: ServerTake].self, from: Data(contentsOf: serverURL)) : [:]

        var output: [String: [String: [Out]]] = [:]
        var seconds: [String: Double] = ["audio": 0, "basicPitch": 0, "classic": 0]
        for (k, entry) in entries.enumerated() {
            let data = try Data(contentsOf: folder.appendingPathComponent(entry.audio))
            let samples: [Float] = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            seconds["audio"]! += Double(samples.count) / entry.sampleRate
            let tempo = entry.tempo ?? 120

            var t0 = Date()
            let analysis = try BasicPitchTranscription.analyze(samples: samples, sampleRate: entry.sampleRate, source: .guitar)
            seconds["basicPitch"]! += Date().timeIntervalSince(t0)
            t0 = Date()
            let classic = MelodyTranscriber.classicNotes(samples: samples, sampleRate: entry.sampleRate, source: .guitar)
            seconds["classic"]! += Date().timeIntervalSince(t0)

            var take: [String: [Out]] = [:]
            take["device"] = Self.mapped(BasicPitchTranscription.rawNotes(analysis.line), tempo: tempo)
            take["deviceAll"] = analysis.allNotes.map {
                Out(onset: $0.startSeconds, offset: $0.endSeconds, pitch: $0.pitch, string: nil, fret: nil, technique: "normal")
            }
            take["classic"] = Self.mapped(classic, tempo: tempo)
            take["oracle"] = Self.mapped(entry.topLine.map { RawNote(pitch: $0.pitch, onset: $0.onset, offset: $0.offset) }, tempo: tempo)
            if let s = server[entry.id] {
                take["server"] = Self.mapped(s.line.map {
                    RawNote(pitch: $0.pitch, onset: $0.onset, offset: $0.offset, confidence: $0.confidence ?? 1, velocity: $0.velocity ?? 0.7)
                }, tempo: tempo)
            }
            output[entry.id] = take
            if (k + 1) % 20 == 0 { print("GuitarSet: \(k + 1)/\(entries.count) takes") }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(output).write(to: folder.appendingPathComponent("swift-out.json"))
        let audio = seconds["audio"]!
        print(String(format: "GuitarSet: %d takes, %.1f min of audio; basic-pitch %.1fx real time, classic %.1fx (this machine)",
                     entries.count, audio / 60, audio / max(seconds["basicPitch"]!, 1e-9), audio / max(seconds["classic"]!, 1e-9)))
    }

    /// Strings and frets as the app assigns them to transcribed notes (`MelodyTranscriber.compose`
    /// uses this mapper), on the notes' own timing: no rhythmic grid, so onsets stay comparable.
    static func mapped(_ raw: [RawNote], tempo: Double) -> [Out] {
        let secondsPerTick = 60 / tempo / Double(Ticks.perQuarter)
        var byID: [UUID: RawNote] = [:]
        let events: [NoteEvent] = raw.sorted { $0.onset < $1.onset }.map { n in
            let start = Int((n.onset / secondsPerTick).rounded())
            let end = max(start + 1, Int((n.offset / secondsPerTick).rounded()))
            let e = NoteEvent(pitch: n.pitch, start: start, duration: end - start, technique: n.technique)
            byID[e.id] = n
            return e
        }
        let mapper = FretboardMapper(tuning: .standard, capo: 0,
                                     maxFret: min(GuitarType.cleanElectric.fretCount, Difficulty.professional.maxFret + 3),
                                     difficulty: .professional)
        return mapper.map(events, secondsPerTick: secondsPerTick).notes.compactMap { e in
            guard let n = byID[e.id] else { return nil }
            return Out(onset: n.onset, offset: n.offset, pitch: e.pitch, string: e.position?.string, fret: e.position?.fret,
                       technique: e.technique.rawValue)
        }
    }
}
