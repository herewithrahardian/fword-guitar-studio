import XCTest
@testable import FWordCore

/// The on-device basic-pitch port against the reference outputs in `BasicPitchFixture.swift`.
final class BasicPitchTests: XCTestCase {

    struct Fixture {
        var plucks: [(start: Double, midi: Int, duration: Double, amplitude: Double, seed: UInt32)] = []
        var sampleCount = 0
        var sampleSum = 0.0
        var matrices: [String: (frames: Int, bins: Int, sum: Double)] = [:]
        var values: [(matrix: String, frame: Int, bin: Int, value: Float)] = []
        var decoded: [(start: Int, end: Int, midi: Int, amplitude: Double)] = []
    }

    static let fixture: Fixture = {
        var f = Fixture()
        for line in basicPitchFixture.split(separator: "\n") {
            let p = line.split(separator: " ").map(String.init)
            switch p.first {
            case "pluck": f.plucks.append((Double(p[1])!, Int(p[2])!, Double(p[3])!, Double(p[4])!, UInt32(p[5])!))
            case "samples": f.sampleCount = Int(p[1])!; f.sampleSum = Double(p[2])!
            case "matrix": f.matrices[p[1]] = (Int(p[2])!, Int(p[3])!, Double(p[4])!)
            case "value": f.values.append((p[1], Int(p[2])!, Int(p[3])!, Float(p[4])!))
            case "decoded": f.decoded.append((Int(p[1])!, Int(p[2])!, Int(p[3])!, Double(p[4])!))
            default: break
            }
        }
        return f
    }()

    /// The fixture signal: Karplus-Strong plucks in Float arithmetic, exactly as export.py builds it.
    static func signal(_ f: Fixture) -> [Float] {
        let sr = 22_050.0
        var out = [Float](repeating: 0, count: Int(4.0 * sr))
        for p in f.plucks {
            let freq = 440.0 * pow(2.0, Double(p.midi - 69) / 12.0)
            let n = Int((sr / freq).rounded(.toNearestOrEven))
            var state = p.seed
            var buf = [Float](repeating: 0, count: n)
            for i in 0..<n {
                state = state &* 1_664_525 &+ 1_013_904_223
                buf[i] = Float(Double(state >> 8) / 16_777_216.0 * 2.0 - 1.0) * Float(p.amplitude)
            }
            let s0 = Int((p.start * sr).rounded(.toNearestOrEven))
            let length = Int((p.duration * sr).rounded(.toNearestOrEven))
            let release = Int(0.02 * sr)
            let damp: Float = 0.4985
            var idx = 0
            for k in 0..<length {
                var y = buf[idx]
                let next = buf[(idx + 1) % n]
                buf[idx] = damp * (y + next)
                idx = (idx + 1) % n
                if k >= length - release { y = y * Float(Double(length - k) / Double(release)) }
                out[s0 + k] = out[s0 + k] + y
            }
        }
        return out
    }

    static let output: BasicPitchOutput = {
        let model = try! BasicPitchModel.shared.get()
        return model.predict(samples: signal(fixture))
    }()

    func testFixtureSignalIsBuiltTheSameWay() {
        let f = Self.fixture
        let x = Self.signal(f)
        XCTAssertEqual(x.count, f.sampleCount)
        XCTAssertEqual(x.reduce(0.0) { $0 + abs(Double($1)) }, f.sampleSum, accuracy: 1e-3)
    }

    func testWeightsLoad() throws {
        let model = try BasicPitchModel.shared.get()
        XCTAssertEqual(model.cqtA.count, 36 * 256)
        XCTAssertEqual(model.contour1.w.count, 8 * 8 * 3 * 39)
        XCTAssertThrowsError(try BasicPitchModel(weights: Data("FWBP".utf8)))
    }

    func testNetworkMatchesTheReference() {
        let f = Self.fixture, out = Self.output
        XCTAssertEqual(out.frames, f.matrices["note"]!.frames)
        let matrices = ["note": (out.note, 88), "onset": (out.onset, 88), "contour": (out.contour, 264)]
        var worst: Float = 0
        for (name, (m, bins)) in matrices {
            let ref = f.matrices[name]!
            XCTAssertEqual(m.count, ref.frames * ref.bins)
            XCTAssertEqual(bins, ref.bins)
            let sum = m.reduce(0.0) { $0 + Double($1) }
            XCTAssertEqual(sum, ref.sum, accuracy: abs(ref.sum) * 2e-4, "\(name) sum")
        }
        for v in f.values {
            let (m, bins) = matrices[v.matrix]!
            let got = m[v.frame * bins + v.bin]
            worst = max(worst, abs(got - v.value))
            XCTAssertEqual(got, v.value, accuracy: 3e-3, "\(v.matrix)[\(v.frame)][\(v.bin)]")
        }
        print("basic-pitch: largest difference from the reference \(worst)")
    }

    func testDecoderMatchesBasicPitch() {
        let f = Self.fixture
        let notes = BasicPitchDecoder().decode(Self.output).sorted { ($0.startFrame, $0.pitch) < ($1.startFrame, $1.pitch) }
        XCTAssertEqual(notes.count, f.decoded.count, "\(notes.map { ($0.startFrame, $0.endFrame, $0.pitch) })")
        for (n, d) in zip(notes, f.decoded) {
            XCTAssertEqual(n.pitch, d.midi)
            // Starts and ends are where an activation crosses a threshold, so the last digits of
            // the network's arithmetic (Apple's and Linux's math libraries differ) can move them by
            // a couple of frames (~12 ms each); the notes and their pitches must match exactly.
            XCTAssertEqual(n.startFrame, d.start, accuracy: 3)
            XCTAssertEqual(n.endFrame, d.end, accuracy: 3)
            XCTAssertEqual(n.amplitude, d.amplitude, accuracy: 0.01)
        }
    }

    /// The fixture's last note (B4) has a ghost an octave and a fifth up (F#5? no: B5, +12) that
    /// basic-pitch reports; the melody line drops it and keeps the plucked notes in order.
    func testMelodyLineDropsOvertoneGhosts() {
        let out = Self.output
        let all = BasicPitchDecoder().decode(out)
        XCTAssertTrue(all.contains { $0.pitch == 83 }, "the reference decoding has the ghost")
        let line = MelodyLineSelector(source: .guitar).select(all, in: out)
        let pitches = line.map(\.pitch)
        XCTAssertFalse(pitches.contains(83))
        XCTAssertEqual(pitches.first, 64)
        XCTAssertEqual(Array(pitches.prefix(6)), [64, 67, 69, 71, 74, 72])
        XCTAssertEqual(pitches.last, 71)
        XCTAssertEqual(pitches.count, 8, "\(pitches): the A3 + E4 dyad becomes one note")
        // Frames start where the plucks start (frame = 256 samples at 22,050 Hz).
        let starts = line.map(\.startSeconds)
        for (s, expected) in zip(starts, [0.10, 0.45, 0.80, 1.15, 1.80, 2.15, 2.50, 3.15]) {
            XCTAssertEqual(s, expected, accuracy: 0.03)
        }
    }

    func testResamplerKeepsPitchAndLevel() {
        for rate in [44_100.0, 48_000.0, 16_000.0] {
            let x = (0..<Int(rate)).map { Float(0.5 * sin(2 * .pi * 440 * Double($0) / rate)) }
            let y = HighQualityResampler.resample(x, from: rate, to: 22_050)
            XCTAssertEqual(y.count, 22_050)
            // Compare with the ideal sine in the middle (edges have the filter's half width).
            var err: Float = 0
            for i in 2_000..<20_000 {
                err = max(err, abs(y[i] - Float(0.5 * sin(2 * .pi * 440 * Double(i) / 22_050))))
            }
            XCTAssertLessThan(err, 2e-3, "\(rate) Hz")
        }
        // Content above the new Nyquist frequency is filtered out, not folded back.
        let rate = 44_100.0
        let high = (0..<Int(rate)).map { Float(0.5 * sin(2 * .pi * 15_000 * Double($0) / rate)) }
        let y = HighQualityResampler.resample(high, from: rate, to: 22_050)
        let rms = (y[2_000..<20_000].reduce(0.0) { $0 + Double($1 * $1) } / 18_000).squareRoot()
        XCTAssertLessThan(rms, 0.003)
    }

    func testSilenceGivesNoNotes() throws {
        let a = try BasicPitchTranscription.analyze(samples: [Float](repeating: 0, count: 44_100), sampleRate: 22_050, source: .guitar)
        XCTAssertTrue(a.line.isEmpty)
    }
}
