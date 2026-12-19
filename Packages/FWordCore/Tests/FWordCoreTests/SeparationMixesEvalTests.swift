import XCTest
@testable import FWordCore

/// Runs the on-device full-band transcription over the separation benchmark's mixes: a real lead
/// guitar (GuitarSet) with a real singer, and with a whole band (MUSDB18), see
/// eval/separation/README.md. Each mix is transcribed twice: as the app does it (singer taken out
/// with Open-Unmix first) and on the whole mix, as before.
///
/// Skipped unless FWORD_MIXES names a folder made by eval/separation/make_mixes.py (not part of the
/// repository). Writes notes-device-swift-umx.json and notes-device-swift-mix.json (the format of
/// run_separation.py) into FWORD_MIXES_OUT, or into the mixes folder, for eval/separation/score.py.
final class SeparationMixesEvalTests: XCTestCase {
    struct Entry: Codable { var id: String; var wav: String }
    struct Note: Codable { var onset: Double, offset: Double, pitch: Int }
    struct Take: Codable { var stem: String, warnings: [String], line: [Note] }
    struct Run: Codable {
        var method: String, shard = "0/1", takes: [String: Take] = [:], stems: [String]
        var weightsMB: Double, separationSeconds = 0.0, audioSeconds = 0.0
    }

    func testRunMixes() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["FWORD_MIXES"] else {
            throw XCTSkip("Set FWORD_MIXES to a folder made by eval/separation/make_mixes.py to run the separation benchmark on the device code.")
        }
        let folder = URL(fileURLWithPath: dir)
        var entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        if let n = env["FWORD_MIXES_LIMIT"].flatMap(Int.init), n > 0 { entries = Array(entries.prefix(n)) }
        let unmix = try OpenUnmixModel.shared.get()
        let weightsMB = Double((try? Data(contentsOf: Bundle.module.url(forResource: "openunmix-vocals", withExtension: "bin")!).count) ?? 0) / 1e6
        var withRemoval = Run(method: "device-swift-umx", stems: ["instrumental"], weightsMB: (weightsMB * 10).rounded() / 10)
        var whole = Run(method: "device-swift-mix", stems: ["mix"], weightsMB: 0)
        for (k, e) in entries.enumerated() {
            let (samples, rate) = try Self.readWAV(folder.appendingPathComponent(e.wav))
            let seconds = Double(samples.count) / rate
            let t0 = Date()
            let instrumental = unmix.removeVocals(samples, sampleRate: rate)
            withRemoval.separationSeconds += Date().timeIntervalSince(t0)
            withRemoval.audioSeconds += seconds
            whole.audioSeconds += seconds
            let a = try BasicPitchTranscription.analyze(samples: instrumental, sampleRate: OpenUnmixModel.sampleRate, source: .fullSong, removeVocals: false)
            let b = try BasicPitchTranscription.analyze(samples: samples, sampleRate: rate, source: .fullSong, removeVocals: false)
            withRemoval.takes[e.id] = Take(stem: "instrumental", warnings: [], line: Self.notes(a.line))
            whole.takes[e.id] = Take(stem: "mix", warnings: [], line: Self.notes(b.line))
            print("mixes \(k + 1)/\(entries.count) \(e.id): \(a.line.count) notes without the singer, \(b.line.count) in the mix")
        }
        let out = env["FWORD_MIXES_OUT"].map { URL(fileURLWithPath: $0) } ?? folder
        let encoder = JSONEncoder()
        try encoder.encode(withRemoval).write(to: out.appendingPathComponent("notes-device-swift-umx.json"))
        try encoder.encode(whole).write(to: out.appendingPathComponent("notes-device-swift-mix.json"))
        print(String(format: "Open-Unmix: %.1f s for %.0f s of audio", withRemoval.separationSeconds, withRemoval.audioSeconds))
    }

    static func notes(_ line: [DetectedNote]) -> [Note] {
        BasicPitchTranscription.rawNotes(line).map { Note(onset: $0.onset, offset: $0.offset, pitch: $0.pitch) }
    }

    /// 16-bit PCM WAV (as make_mixes.py writes them), channels averaged.
    static func readWAV(_ url: URL) throws -> ([Float], Double) {
        let d = try Data(contentsOf: url)
        func u32(_ p: Int) -> Int { Int(d.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: p, as: UInt32.self)) }) }
        func u16(_ p: Int) -> Int { Int(d.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: p, as: UInt16.self)) }) }
        guard d.count > 44, d.prefix(4) == Data("RIFF".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        var p = 12, channels = 1, rate = 44_100.0, bits = 16
        while p + 8 <= d.count {
            let id = String(decoding: d[d.startIndex + p ..< d.startIndex + p + 4], as: UTF8.self), size = u32(p + 4)
            if id == "fmt " {
                channels = u16(p + 10); rate = Double(u32(p + 12)); bits = u16(p + 22)
            } else if id == "data" {
                guard bits == 16 else { throw CocoaError(.fileReadCorruptFile) }
                let frames = min(size, d.count - p - 8) / (2 * channels)
                var out = [Float](repeating: 0, count: frames)
                d.withUnsafeBytes { raw in
                    for i in 0..<frames {
                        var s: Float = 0
                        for c in 0..<channels {
                            s += Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: p + 8 + 2 * (i * channels + c), as: Int16.self))) / 32_768
                        }
                        out[i] = s / Float(channels)
                    }
                }
                return (out, rate)
            }
            p += 8 + size + (size & 1)
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}
