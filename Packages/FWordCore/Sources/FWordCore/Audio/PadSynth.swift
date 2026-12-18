import Foundation

/// A chord of the chord track prepared for the pad, in samples relative to the region start.
public struct ScheduledChord: Sendable, Hashable {
    public var chordID: UUID
    public var startSample: Int
    public var endSample: Int
    /// Keyboard voicing (MIDI pitches, bass first).
    public var pitches: [Int]
}

/// Soft keyboard pad for the chord track. Each note is two slightly detuned oscillators reading
/// a mellow harmonic wavetable, with a slow attack and release, through a gentle lowpass. It is
/// mixed under the guitar and does not go through the guitar amp. Notes shared by two chords
/// keep sounding across the change, as a keyboard player would hold them.
/// No memory is allocated after `init`, so it can run inside an audio render callback.
struct PadEngine {
    struct Voice {
        var active = false
        var held = false
        var pitch = 0
        var phase1 = 0.0, phase2 = 0.0
        var inc1 = 0.0, inc2 = 0.0
        var level = 0.0
        var gain = 0.0
    }

    static let tableSize = 2048
    static let maxVoices = 12
    let sampleRate: Double
    private var voices: [Voice]
    private let table: [Double]
    private let attack: Double
    private let release: Double
    private var lowpass = 0.0
    private let lowpassCoef: Double

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        voices = Array(repeating: Voice(), count: Self.maxVoices)
        // Mellow, organ-like partials: strong fundamental, a little of the 2nd to 5th harmonics.
        let partials: [(Double, Double)] = [(1, 1.0), (2, 0.42), (3, 0.2), (4, 0.09), (5, 0.04)]
        let norm = partials.reduce(0) { $0 + $1.1 }
        table = (0...Self.tableSize).map { i in
            let x = 2 * Double.pi * Double(i) / Double(Self.tableSize)
            return partials.reduce(0) { $0 + sin(x * $1.0) * $1.1 } / norm
        }
        attack = 1 - exp(-1 / (0.16 * sampleRate))
        release = 1 - exp(-1 / (0.38 * sampleRate))
        lowpassCoef = 1 - exp(-2 * Double.pi * 1900 / sampleRate)
    }

    /// Starts a chord: notes it shares with the sounding chord carry on, the others fade out.
    mutating func play(_ pitches: [Int]) {
        for i in voices.indices { voices[i].held = false }
        for (k, p) in pitches.enumerated() {
            let gain = (k == 0 ? 0.17 : 0.11) / Double(max(3, pitches.count)) * 3
            if let i = voices.firstIndex(where: { $0.active && $0.pitch == p }) {
                voices[i].held = true
                voices[i].gain = gain
                continue
            }
            guard let i = voices.firstIndex(where: { !$0.active }) ?? quietestReleasing() else { continue }
            let f = 440 * pow(2, Double(p - 69) / 12)
            let inc = f / sampleRate * Double(Self.tableSize)
            let size = Double(Self.tableSize)
            voices[i] = Voice(active: true, held: true, pitch: p, phase1: (Double(k) * 311).truncatingRemainder(dividingBy: size),
                              phase2: (Double(k) * 733).truncatingRemainder(dividingBy: size),
                              inc1: inc * 1.0012, inc2: inc * 0.9988, level: 0, gain: gain)
        }
    }

    /// Lets every note fade out.
    mutating func releaseAll() {
        for i in voices.indices { voices[i].held = false }
    }

    /// Stops at once (seek, stop).
    mutating func silence() {
        for i in voices.indices { voices[i] = Voice() }
        lowpass = 0
    }

    private func quietestReleasing() -> Int? {
        var best: Int?
        for i in voices.indices where !voices[i].held {
            if best == nil || voices[i].level < voices[best!].level { best = i }
        }
        return best
    }

    @inline(__always)
    mutating func next() -> Double {
        var sum = 0.0
        let size = Double(Self.tableSize)
        for i in voices.indices where voices[i].active {
            let target = voices[i].held ? 1.0 : 0.0
            voices[i].level += (target - voices[i].level) * (voices[i].held ? attack : release)
            if !voices[i].held && voices[i].level < 0.0005 {
                voices[i].active = false
                continue
            }
            sum += (read(voices[i].phase1) + read(voices[i].phase2)) * 0.5 * voices[i].level * voices[i].gain
            voices[i].phase1 += voices[i].inc1
            if voices[i].phase1 >= size { voices[i].phase1 -= size }
            voices[i].phase2 += voices[i].inc2
            if voices[i].phase2 >= size { voices[i].phase2 -= size }
        }
        lowpass += (sum - lowpass) * lowpassCoef
        return lowpass
    }

    @inline(__always)
    private func read(_ phase: Double) -> Double {
        let i = Int(phase)
        let frac = phase - Double(i)
        return table[i] + (table[i + 1] - table[i]) * frac
    }

    var isSounding: Bool { voices.contains { $0.active } }
}
