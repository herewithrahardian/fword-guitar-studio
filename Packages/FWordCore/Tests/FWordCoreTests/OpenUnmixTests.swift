import XCTest
@testable import FWordCore

/// The on-device Open-Unmix port against the reference values in `OpenUnmixFixture.swift`.
final class OpenUnmixTests: XCTestCase {

    struct Fixture {
        var plucks: [(start: Double, midi: Int, duration: Double, amplitude: Double, seed: UInt32)] = []
        var sampleCount = 0, sampleSum = 0.0, chunk = 0
        var frames = 0, mixtureSum = 0.0, vocalSum = 0.0, gainSum = 0.0
        var vocals: [(frame: Int, channel: Int, bin: Int, value: Double, mixture: Double)] = []
        var gains: [(frame: Int, bin: Int, value: Double)] = []
        var outputCount = 0, outputSum = 0.0, removedSum = 0.0
        var samples: [(index: Int, value: Double)] = []
    }

    static let fixture: Fixture = {
        var f = Fixture()
        for line in openUnmixFixture.split(separator: "\n") {
            let p = line.split(separator: " ").map(String.init)
            switch p.first {
            case "pluck": f.plucks.append((Double(p[1])!, Int(p[2])!, Double(p[3])!, Double(p[4])!, UInt32(p[5])!))
            case "samples": f.sampleCount = Int(p[1])!; f.sampleSum = Double(p[2])!
            case "chunk": f.chunk = Int(p[1])!
            case "frames": f.frames = Int(p[1])!; f.mixtureSum = Double(p[2])!; f.vocalSum = Double(p[3])!; f.gainSum = Double(p[4])!
            case "vocals": f.vocals.append((Int(p[1])!, Int(p[2])!, Int(p[3])!, Double(p[4])!, Double(p[5])!))
            case "gain": f.gains.append((Int(p[1])!, Int(p[2])!, Double(p[3])!))
            case "output": f.outputCount = Int(p[1])!; f.outputSum = Double(p[2])!; f.removedSum = Double(p[3])!
            case "sample": f.samples.append((Int(p[1])!, Double(p[2])!))
            default: break
            }
        }
        return f
    }()

    /// Karplus-Strong plucks at 44.1 kHz in Float arithmetic, as export.py builds them.
    static func signal(_ f: Fixture) -> [Float] {
        let sr = 44_100.0
        var out = [Float](repeating: 0, count: 2 * Int(sr))
        for p in f.plucks {
            let n = Int((sr / (440.0 * pow(2.0, Double(p.midi - 69) / 12.0))).rounded(.toNearestOrEven))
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
                buf[idx] = damp * (y + buf[(idx + 1) % n])
                idx = (idx + 1) % n
                if k >= length - release { y = y * Float(Double(length - k) / Double(release)) }
                out[s0 + k] = out[s0 + k] + y
            }
        }
        return out
    }

    static let run: (output: [Float], trace: OpenUnmixModel.Trace) = {
        let model = try! OpenUnmixModel.shared.get()
        let trace = OpenUnmixModel.Trace()
        let y = model.removeVocals(signal(fixture), wienerFrames: fixture.chunk, trace: trace)
        return (y, trace)
    }()

    func testHalfFloats() {
        XCTAssertEqual(OpenUnmixModel.half(0x3C00), 1)
        XCTAssertEqual(OpenUnmixModel.half(0xC000), -2)
        XCTAssertEqual(OpenUnmixModel.half(0x7BFF), 65_504)
        XCTAssertEqual(OpenUnmixModel.half(0x0001), Float(pow(2.0, -24.0)))
        XCTAssertEqual(OpenUnmixModel.half(0x8000), 0)
        XCTAssertEqual(OpenUnmixModel.half(0x3555), 0.333_251_95, accuracy: 1e-7)
    }

    func testWeightsLoad() throws {
        let model = try OpenUnmixModel.shared.get()
        XCTAssertEqual(model.fc1T.count, 1487 * 512)
        XCTAssertEqual(model.lstm.count, 3)
        XCTAssertEqual(model.lstm[2][1].hh.count, 1024 * 256)
        XCTAssertEqual(model.fc3T.count, 512 * 4098)
        XCTAssertThrowsError(try OpenUnmixModel(weights: Data("FWUM".utf8)))
        XCTAssertThrowsError(try OpenUnmixModel(weights: Data("FWBP\u{1}\0\0\0\0\0\0\0".utf8)))
    }

    func testFixtureSignalIsBuiltTheSameWay() {
        let x = Self.signal(Self.fixture)
        XCTAssertEqual(x.count, Self.fixture.sampleCount)
        XCTAssertEqual(x.reduce(0.0) { $0 + abs(Double($1)) }, Self.fixture.sampleSum, accuracy: 1e-3)
    }

    func testSingerMagnitudeMatchesReference() {
        let f = Self.fixture, tr = Self.run.trace, bins = OpenUnmixModel.bins
        XCTAssertEqual(tr.gain.count, f.frames * bins)
        XCTAssertEqual(tr.mixture.reduce(0, +), f.mixtureSum, accuracy: f.mixtureSum * 1e-5)
        XCTAssertEqual(tr.vocal.reduce(0, +), f.vocalSum, accuracy: f.vocalSum * 1e-5)
        for v in f.vocals {
            XCTAssertEqual(tr.mixture[v.frame * bins + v.bin], v.mixture, accuracy: v.mixture * 1e-4 + 1e-5)
            XCTAssertEqual(tr.vocal[(v.frame * 2 + v.channel) * bins + v.bin], v.value, accuracy: v.mixture * 1e-4 + 1e-6,
                           "frame \(v.frame) channel \(v.channel) bin \(v.bin)")
        }
    }

    func testWienerGainMatchesReference() {
        let f = Self.fixture, tr = Self.run.trace, bins = OpenUnmixModel.bins
        XCTAssertEqual(tr.gain.reduce(0, +), f.gainSum, accuracy: f.gainSum * 1e-5)
        for g in f.gains {
            XCTAssertEqual(tr.gain[g.frame * bins + g.bin], g.value, accuracy: 1e-4, "frame \(g.frame) bin \(g.bin)")
        }
    }

    func testInstrumentalMatchesReference() {
        let f = Self.fixture, y = Self.run.output
        let x = Self.signal(f)
        XCTAssertEqual(y.count, f.outputCount)
        XCTAssertEqual(y.reduce(0.0) { $0 + abs(Double($1)) }, f.outputSum, accuracy: f.outputSum * 1e-5)
        XCTAssertEqual(zip(x, y).reduce(0.0) { $0 + abs(Double($1.0 - $1.1)) }, f.removedSum, accuracy: f.removedSum * 1e-3)
        for s in f.samples { XCTAssertEqual(Double(y[s.index]), s.value, accuracy: 5e-5, "sample \(s.index)") }
    }

    func testShortAndResampledInput() throws {
        let model = try OpenUnmixModel.shared.get()
        XCTAssertEqual(model.removeVocals([Float](repeating: 0.1, count: 1_000), sampleRate: 44_100).count, 1_000)
        let x = (0..<22_050).map { Float(sin(Double($0) * 0.05)) * 0.3 }
        let y = model.removeVocals(x, sampleRate: 22_050)
        XCTAssertEqual(y.count, 44_100)
        XCTAssertTrue(y.allSatisfy(\.isFinite))
        XCTAssertTrue(model.removeVocals([Float](repeating: 0, count: 50_000), sampleRate: 44_100).allSatisfy { $0 == 0 })
    }
}
