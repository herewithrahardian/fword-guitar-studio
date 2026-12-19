import XCTest
@testable import FWordCore

/// The leakage benchmark's test song (see `LeakageFixture.swift`), synthesised exactly as
/// transcriber/tests/leakage.py and the Android tests do, and the score of a transcription.
enum LeakageBench {
    static let sampleRate = 22_050.0
    static let length = 12.5
    static let interferers = ["vocal", "drums", "bass", "rhythm"]
    /// Scenario name → parts mixed with the lead guitar.
    static let scenarios: [(name: String, parts: [String])] = [
        ("solo", ["lead"]), ("vocal", ["lead", "vocal"]), ("drums", ["lead", "drums"]),
        ("bass", ["lead", "bass"]), ("rhythm", ["lead", "rhythm"]),
        ("full", ["lead", "vocal", "drums", "bass", "rhythm"]),
    ]

    struct Event {
        var kind: String, part: String, start: Double, midi: Int, duration: Double, amplitude: Double, seed: UInt32
        var glide: Int?
    }

    static let lines: [[String]] = leakageFixture.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
    static let levels: [String: Double] = Dictionary(uniqueKeysWithValues: lines.filter { $0[0] == "level" }.map { ($0[1], Double($0[2])!) })
    /// `bound <path> <scenario> <metric> <min|max> <value>`
    struct Bound { var path: String, scenario: String, metric: String, isMinimum: Bool, value: Double }
    static let bounds: [Bound] = lines.filter { $0[0] == "bound" }.map {
        Bound(path: $0[1], scenario: $0[2], metric: $0[3], isMinimum: $0[4] == "min", value: Double($0[5])!)
    }
    static let events: [Event] = lines.filter { $0[0] != "level" && $0[0] != "bound" }.map { f in
        Event(kind: f[0], part: f[1], start: Double(f[2])!, midi: Int(f[3])!, duration: Double(f[4])!,
              amplitude: Double(f[5])!, seed: UInt32(f[6])!, glide: f.count > 7 ? Int(f[7]) : nil)
    }

    static func hz(_ m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }

    struct LCG {
        var state: UInt32
        mutating func next() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state >> 8) / 16_777_216.0 * 2.0 - 1.0
        }
    }

    static func pluck(_ out: inout [Double], _ start: Double, _ midi: Int, _ dur: Double, _ amp: Double, _ seed: UInt32, damp: Double = 0.4985) {
        let n = Int((sampleRate / hz(Double(midi))).rounded(.toNearestOrEven))
        var rng = LCG(state: seed)
        var buf = (0..<n).map { _ in rng.next() * amp }
        let s0 = Int((start * sampleRate).rounded(.toNearestOrEven)), length = Int((dur * sampleRate).rounded(.toNearestOrEven))
        let rel = Int(0.02 * sampleRate)
        var idx = 0
        for k in 0..<min(length, out.count - s0) {
            var y = buf[idx]
            buf[idx] = damp * (y + buf[(idx + 1) % n])
            idx = (idx + 1) % n
            if k >= length - rel { y *= Double(length - k) / Double(rel) }
            out[s0 + k] += y
        }
    }

    static func formant(_ f: Double) -> Double {
        0.05 + 1 / (1 + pow((f - 730) / 80, 2)) + 0.6 / (1 + pow((f - 1090) / 90, 2)) + 0.3 / (1 + pow((f - 2440) / 120, 2))
    }

    static func voice(_ out: inout [Double], _ e: Event) {
        var rng = LCG(state: e.seed)
        let s0 = Int((e.start * sampleRate).rounded(.toNearestOrEven)), n = Int((e.duration * sampleRate).rounded(.toNearestOrEven))
        let base = hz(Double(e.midi))
        let count = max(1, Int((4000 / base).rounded(.down)))
        let norm = (1...count).reduce(0.0) { $0 + formant(base * Double($1)) / Double($1).squareRoot() }
        var phase = 0.0
        for i in 0..<min(n, out.count - s0) {
            let t = Double(i) / sampleRate
            var m = Double(e.midi) + 0.35 * sin(2 * .pi * 5.5 * t) * min(1, max(0, (t - 0.25) / 0.2))
            if let g = e.glide, t < 0.08 { m += Double(g - e.midi) * (1 - t / 0.08) }
            let f = hz(m)
            phase += 2 * .pi * f / sampleRate
            var s = 0.0
            for k in 1...count { s += formant(f * Double(k)) / Double(k).squareRoot() * sin(Double(k) * phase) }
            let env = min(1, t / 0.06) * min(1, (e.duration - t) / 0.08)
            out[s0 + i] += e.amplitude * env * (s / norm + 0.02 * rng.next())
        }
    }

    static func drum(_ out: inout [Double], _ e: Event) {
        var rng = LCG(state: e.seed)
        let s0 = Int((e.start * sampleRate).rounded(.toNearestOrEven)), n = Int((e.duration * sampleRate).rounded(.toNearestOrEven))
        var phase = 0.0, last = 0.0
        for i in 0..<min(n, out.count - s0) {
            let t = Double(i) / sampleRate
            let y: Double
            switch e.kind {
            case "kick":
                phase += 2 * .pi * (45 + 70 * exp(-t / 0.04)) / sampleRate
                y = sin(phase) * exp(-t / 0.12)
            case "snare":
                y = 0.8 * rng.next() * exp(-t / 0.06) + 0.5 * sin(2 * .pi * 190 * t) * exp(-t / 0.05)
            default:
                let w = rng.next()
                y = (w - last) * exp(-t / 0.02)
                last = w
            }
            out[s0 + i] += e.amplitude * y
        }
    }

    static func renderPart(_ part: String) -> [Double] {
        var out = [Double](repeating: 0, count: Int(length * sampleRate))
        for e in events where e.part == part {
            switch e.kind {
            case "pluck": pluck(&out, e.start, e.midi, e.duration, e.amplitude, e.seed, damp: part == "bass" ? 0.4995 : 0.4985)
            case "strum":
                for (i, step) in [0, 7, 12, 16, 19].enumerated() {
                    pluck(&out, e.start + 0.012 * Double(i), e.midi + step, e.duration, e.amplitude, e.seed + UInt32(i))
                }
            case "voice": voice(&out, e)
            default: drum(&out, e)
            }
        }
        return out
    }

    static func rms(_ x: [Double]) -> Double { (x.reduce(0) { $0 + $1 * $1 } / Double(max(1, x.count))).squareRoot() }

    /// The song with only these parts, each at its level, peak-normalised to 0.9.
    static func render(_ parts: [String]) -> [Float] {
        let lead = renderPart("lead")
        let ref = rms(lead)
        var y = [Double](repeating: 0, count: lead.count)
        for part in parts {
            let x = part == "lead" ? lead : renderPart(part)
            let gain = ref * pow(10, (levels[part] ?? 0) / 20) / max(rms(x), 1e-12)
            for i in y.indices { y[i] += x[i] * gain }
        }
        let peak = y.reduce(0) { max($0, abs($1)) }
        return y.map { Float($0 / max(peak, 1e-12) * 0.9) }
    }

    /// (midi, start, end) of a part's pitched notes.
    static func notes(of part: String) -> [(midi: Int, start: Double, end: Double)] {
        events.filter { $0.part == part }.flatMap { e -> [(Int, Double, Double)] in
            switch e.kind {
            case "strum": return [0, 7, 12, 16, 19].map { (e.midi + $0, e.start, e.start + e.duration) }
            case "pluck", "voice": return [(e.midi, e.start, e.start + e.duration)]
            default: return []
            }
        }
    }

    struct Score: CustomStringConvertible {
        var recall: Double, precision: Double, leaked: [String: Double], other: Double, count: Int
        var description: String {
            let leaks = LeakageBench.interferers.compactMap { k in leaked[k].flatMap { $0 > 0 ? "\(k)=\(String(format: "%.2f", $0))" : nil } }
            return String(format: "recall=%.2f precision=%.2f notes=%d leaked: %@ other=%.2f", recall, precision, count,
                          leaks.isEmpty ? "none" : leaks.joined(separator: " "), other)
        }
    }

    /// Lead notes found (pitch exact, onset within 80 ms), and what every other note is.
    /// `parts`: the other parts in the mix (a wrong note that matches none of them is "other").
    static func score(_ found: [RawNote], against parts: [String] = interferers, tolerance: Double = 0.08) -> Score {
        let lead = notes(of: "lead")
        let hits = lead.filter { l in found.contains { $0.pitch == l.midi && abs($0.onset - l.start) <= tolerance } }.count
        func covers(_ n: RawNote, _ ref: [(midi: Int, start: Double, end: Double)], onsetToo: Bool) -> Bool {
            ref.contains { r in
                r.midi == n.pitch && ((onsetToo && abs(n.onset - r.start) <= tolerance)
                    || min(n.offset, r.end) - max(n.onset, r.start) >= 0.5 * (n.offset - n.onset))
            }
        }
        var isLead = 0
        var byPart: [String: Int] = [:]
        for n in found {
            if covers(n, lead, onsetToo: true) { isLead += 1; continue }
            if let part = parts.first(where: { covers(n, notes(of: $0), onsetToo: false) }) { byPart[part, default: 0] += 1 }
        }
        let total = Double(max(1, found.count))
        let leaked = byPart.values.reduce(0, +)
        return Score(recall: Double(hits) / Double(lead.count), precision: Double(isLead) / total,
                     leaked: byPart.mapValues { Double($0) / total }, other: Double(found.count - isLead - leaked) / total, count: found.count)
    }
}

final class LeakageTests: XCTestCase {
    /// The fixture describes the song the README of the benchmark promises.
    func testFixture() {
        XCTAssertEqual(LeakageBench.notes(of: "lead").count, 15)
        XCTAssertEqual(LeakageBench.notes(of: "vocal").count, 10)
        XCTAssertEqual(LeakageBench.levels, ["vocal": 0, "bass": -3, "rhythm": -6, "drums": -3])
        let solo = LeakageBench.render(["lead"])
        XCTAssertEqual(solo.count, Int(12.5 * 22_050))
        XCTAssertEqual(Double(solo.map { abs($0) }.max()!), 0.9, accuracy: 1e-6)
    }

    /// The on-device full-band path (Open-Unmix takes the singer out, then basic-pitch and one line).
    /// Only the singer is separated, so these numbers say how much of each other part ends up in the
    /// melody. The bounds only guard against getting worse; see docs/TEST_REPORT.md for what they mean.
    func testOnDeviceFullBandLeakage() throws {
        var scores: [String: LeakageBench.Score] = [:]
        for (name, parts) in LeakageBench.scenarios {
            let audio = LeakageBench.render(parts)
            let notes = MelodyTranscriber.detectNotes(samples: audio, sampleRate: LeakageBench.sampleRate, source: .fullSong)
            let s = LeakageBench.score(notes, against: parts.filter { $0 != "lead" })
            scores[name] = s
            print("leakage on-device \(name.padding(toLength: 6, withPad: " ", startingAt: 0)) \(s)")
        }
        let bounds = LeakageBench.bounds.filter { $0.path == "on-device" }
        XCTAssertFalse(bounds.isEmpty)
        for b in bounds {
            let s = try XCTUnwrap(scores[b.scenario], b.scenario)
            let v = switch b.metric {
            case "recall": s.recall
            case "precision": s.precision
            default: s.leaked[String(b.metric.dropFirst("leak:".count))] ?? 0
            }
            XCTAssertTrue(b.isMinimum ? v >= b.value : v <= b.value,
                          "\(b.scenario) \(b.metric) = \(String(format: "%.2f", v)), bound \(b.isMinimum ? "min" : "max") \(b.value)")
        }
    }
}
