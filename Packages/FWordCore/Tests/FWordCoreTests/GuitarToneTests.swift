import XCTest
@testable import FWordCore

/// The guitar voices must really sound different: overdrive and distortion clip, compress and
/// sustain; clean stays dynamic. Also guards sustain of high notes, aliasing and levels.
final class GuitarToneTests: XCTestCase {
    private let sr = 44_100.0

    private func song(_ notes: [NoteEvent], tempo: Int = 60, bars: Int = 1) -> Composition {
        Composition(title: "tone", genre: .rock, mood: .energetic, style: .guitarSolo, key: MusicKey(tonic: 9, mode: .minor),
                    scale: .minorPentatonic, tempo: tempo, timeSignature: .fourFour, barCount: bars, difficulty: .advanced,
                    guitarType: .cleanElectric, tuning: .standard, capo: 0, sections: [], notes: notes, source: .manual)
    }

    private func render(_ c: Composition, _ voice: GuitarVoice) -> [Float] {
        GuitarSynth(sampleRate: sr, voice: voice).renderOffline(PlaybackSchedule(composition: c, options: PlaybackOptions(), sampleRate: sr))
    }

    private func rms(_ x: ArraySlice<Float>) -> Double {
        (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot()
    }

    private func dB(_ v: Double) -> Double { 20 * log10(max(v, 1e-12)) }

    /// Level of one frequency in a window (Goertzel with a Hann window).
    private func level(_ x: [Float], at f: Double, from t: Double, seconds: Double = 0.1) -> Double {
        let a = Int(t * sr), n = Int(seconds * sr)
        let w = 2 * Double.pi * f / sr, coeff = 2 * cos(w)
        var s1 = 0.0, s2 = 0.0
        for i in 0..<n {
            let hann = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))
            let s0 = Double(x[a + i]) * hann + coeff * s1 - s2
            s2 = s1; s1 = s0
        }
        return dB((s1 * s1 + s2 * s2 - coeff * s1 * s2).squareRoot())
    }

    private let a3 = NoteEvent(pitch: 57, start: 0, duration: 192, velocity: 100, position: FretPosition(string: 3, fret: 2))

    func testOverdriveAndDistortionAreClearlyDrivenNotClean() {
        let c = song([a3])
        var crest: [GuitarVoice: Double] = [:], sustain: [GuitarVoice: Double] = [:]
        for v in [GuitarVoice.clean, .overdrive, .distortion] {
            let x = render(c, v)
            XCTAssertFalse(x.contains { !$0.isFinite }, "\(v)")
            let peak = Double(x.reduce(Float(0)) { max($0, abs($1)) })
            XCTAssertLessThanOrEqual(peak, 1.0, "\(v) clips")
            let body = x[Int(0.02 * sr)..<Int(2.0 * sr)]
            crest[v] = dB(peak / rms(body))
            sustain[v] = dB(rms(x[Int(1.0 * sr)..<Int(1.5 * sr)]) / rms(x[Int(0.05 * sr)..<Int(0.3 * sr)]))
        }
        // Clipping squashes the peaks: a much lower crest factor than the clean voice.
        XCTAssertLessThan(crest[.overdrive]!, crest[.clean]! - 5, "overdrive is not compressed: \(crest)")
        XCTAssertLessThan(crest[.distortion]!, crest[.clean]! - 5, "distortion is not compressed: \(crest)")
        // …and a note sings on: the level a second later stays far closer to the attack.
        XCTAssertGreaterThan(sustain[.overdrive]!, sustain[.clean]! + 10, "overdrive does not sustain: \(sustain)")
        XCTAssertGreaterThan(sustain[.distortion]!, sustain[.overdrive]!, "distortion should sustain most: \(sustain)")
    }

    func testDriveAddsHarmonicsButKeepsTheFundamental() {
        let c = song([a3])
        // Fundamental against the strongest harmonic (the pick's noise burst decides the clean balance).
        func profile(_ v: GuitarVoice) -> [Double] {
            let x = render(c, v)
            return (1...12).map { level(x, at: 220 * Double($0), from: 0.4, seconds: 0.3) }
        }
        let clean = profile(.clean)
        let cleanBalance = clean[0] - clean.max()!
        for v in [GuitarVoice.overdrive, .distortion] {
            let h = profile(v)
            let top = h.max()!
            XCTAssertGreaterThan(h[0] - top, cleanBalance - 12, "\(v): the fundamental is lost, the tone gets thin")
            // Energy above the 8th harmonic: clipping creates it.
            XCTAssertGreaterThan(h[8...].max()!, top - 25, "\(v): no added harmonics")
        }
    }

    func testHighNotesSustainOnEveryVoice() {
        // 12th-fret high E (E6): the old synth lost about 70 dB in the first second.
        let e6 = song([NoteEvent(pitch: 88, start: 0, duration: 192, velocity: 100, position: FretPosition(string: 1, fret: 12))])
        let f0 = 440 * pow(2, Double(88 - 69) / 12)
        for v in GuitarVoice.allCases {
            let x = render(e6, v)
            let drop = level(x, at: f0, from: 0.1) - level(x, at: f0, from: 1.0)
            XCTAssertLessThan(drop, 45, "\(v): high E dies too fast (\(Int(drop)) dB in 0.9 s)")
        }
    }

    func testDrivenHighNotesDoNotAlias() {
        // Clipping a high note makes harmonics above Nyquist; oversampling keeps their mirror
        // images (which land between the harmonics) far below the note.
        let e6 = song([NoteEvent(pitch: 88, start: 0, duration: 192, velocity: 110, position: FretPosition(string: 1, fret: 12))])
        let f0 = 440 * pow(2, Double(88 - 69) / 12)
        for v in [GuitarVoice.overdrive, .distortion] {
            let x = render(e6, v)
            let note = level(x, at: f0, from: 0.4, seconds: 0.4)
            // Halfway between harmonics, where only aliases (and window leakage) can be.
            for k in 1...4 {
                let between = level(x, at: f0 * (Double(k) + 0.5), from: 0.4, seconds: 0.4)
                XCTAssertLessThan(between, note - 40, "\(v): alias near \(Int(f0 * (Double(k) + 0.5))) Hz")
            }
        }
    }

    func testVoicesHaveSimilarLoudness() throws {
        let c = try LocalMelodyGenerator().generate(GenerationRequest(genre: .rock, style: .guitarSolo, bars: 4, seed: 5)).composition
        var levels: [GuitarVoice: Double] = [:]
        for v in GuitarVoice.allCases {
            let x = render(c, v)
            let active = x.filter { abs($0) > 1e-4 }
            levels[v] = dB(rms(active[...]))
        }
        let spread = levels.values.max()! - levels.values.min()!
        XCTAssertLessThan(spread, 8, "switching voice jumps in volume: \(levels)")
    }

    func testEachGuitarTypePlaysWithItsOwnVoice() {
        XCTAssertEqual(GuitarType.cleanElectric.defaultVoice, .clean)
        XCTAssertEqual(GuitarType.overdriveElectric.defaultVoice, .overdrive)
        XCTAssertEqual(GuitarType.distortionElectric.defaultVoice, .distortion)
        XCTAssertEqual(GuitarType.acousticSteel.defaultVoice, .acoustic)
        XCTAssertEqual(GuitarType.classicalNylon.defaultVoice, .nylon)
    }

    func testSoftLimiterIsTransparentBelowItsKnee() {
        XCTAssertEqual(AmpChain.limit(0.5), 0.5)
        XCTAssertEqual(AmpChain.limit(-0.8), -0.8)
        XCTAssertLessThan(AmpChain.limit(3), 1)
        XCTAssertGreaterThan(AmpChain.limit(0.9), 0.85)
    }
}
