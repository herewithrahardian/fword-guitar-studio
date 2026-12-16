import Foundation

/// Tone settings of the amp chain for one guitar voice.
struct AmpSettings: Sendable {
    /// Scales the summed strings so a normal pick reaches about ±1.
    var inputGain: Double
    /// Body resonance mix (acoustic and nylon).
    var bodyMix: Double
    /// Overdrive pedal: gain of the clipped part, 0 = no pedal.
    var drive: Double
    /// The pedal clips only above this frequency (mid hump, tight bass).
    var driveLowCutHz: Double
    /// Pedal tone: lowpass after the clipper.
    var driveToneHz: Double
    /// Amp stage: gain into the second clipper, 0 = clean amp (no clipping: the clean voice keeps
    /// every pick's full dynamics).
    var ampGain: Double
    /// Bass cut in front of the amp stage.
    var ampLowCutHz: Double
    /// Asymmetry of the amp clipper (adds even harmonics like a tube).
    var bias: Double
    /// Mid EQ after the amp (negative = scooped).
    var midHz: Double
    var midDB: Double
    /// Speaker cabinet: low resonance, presence and the cone's steep high cut. 0 = no cabinet.
    var cabinetHighHz: Double
    var cabinetLowHz: Double
    var presenceDB: Double
    /// Final lowpass when there is no cabinet (acoustic and nylon).
    var airHz: Double
    /// Room reverb (wet level).
    var reverb: Double
    var outputGain: Double

    static func settings(for voice: GuitarVoice) -> AmpSettings {
        switch voice {
        case .clean:
            AmpSettings(inputGain: 2.2, bodyMix: 0, drive: 0, driveLowCutHz: 720, driveToneHz: 4000,
                        ampGain: 0, ampLowCutHz: 60, bias: 0, midHz: 800, midDB: -1.5,
                        cabinetHighHz: 6800, cabinetLowHz: 105, presenceDB: 2.5, airHz: 0, reverb: 0.22, outputGain: 0.62)
        case .acoustic:
            AmpSettings(inputGain: 2.2, bodyMix: 0.35, drive: 0, driveLowCutHz: 720, driveToneHz: 4000,
                        ampGain: 0, ampLowCutHz: 60, bias: 0, midHz: 800, midDB: 0,
                        cabinetHighHz: 0, cabinetLowHz: 0, presenceDB: 0, airHz: 11_000, reverb: 0.16, outputGain: 0.42)
        case .nylon:
            AmpSettings(inputGain: 2.2, bodyMix: 0.3, drive: 0, driveLowCutHz: 720, driveToneHz: 4000,
                        ampGain: 0, ampLowCutHz: 60, bias: 0, midHz: 800, midDB: 0,
                        cabinetHighHz: 0, cabinetLowHz: 0, presenceDB: 0, airHz: 5_500, reverb: 0.2, outputGain: 0.6)
        case .overdrive:
            // A mid-hump pedal into a crunchy amp: singing, compressed, still note-clear.
            AmpSettings(inputGain: 2.2, bodyMix: 0, drive: 18, driveLowCutHz: 720, driveToneHz: 3600,
                        ampGain: 3.2, ampLowCutHz: 90, bias: 0.18, midHz: 900, midDB: 1.5,
                        cabinetHighHz: 5200, cabinetLowHz: 110, presenceDB: 3, airHz: 0, reverb: 0.18, outputGain: 0.2)
        case .distortion:
            // A tight boost into a high-gain amp with scooped mids: thick, long sustain.
            AmpSettings(inputGain: 2.2, bodyMix: 0, drive: 30, driveLowCutHz: 600, driveToneHz: 4200,
                        ampGain: 14, ampLowCutHz: 130, bias: 0.25, midHz: 650, midDB: -4.5,
                        cabinetHighHz: 4800, cabinetLowHz: 100, presenceDB: 4, airHz: 0, reverb: 0.15, outputGain: 0.18)
        }
    }
}

/// The signal path after the strings: guitar body or amp (pedal and amp clipping, run at four
/// times the sample rate so high notes do not alias), tone EQ, a speaker-cabinet response and a
/// small room. All memory is allocated in `init`; `process` is safe for real-time audio.
final class AmpChain: @unchecked Sendable {
    private let sampleRate: Double
    private var settings: AmpSettings
    private static let oversample = 4

    // Guitar body (acoustic voices).
    private var bodyLow = Biquad(), bodyMid = Biquad()
    // Pedal and amp.
    private var driveLowCut = Biquad(), driveTone = Biquad(), ampLowCut = Biquad()
    private var upA = Biquad(), upB = Biquad(), downA = Biquad(), downB = Biquad()
    private var previousInput = 0.0
    // EQ and cabinet.
    private var mid = Biquad(), cabLowCut = Biquad(), cabResonance = Biquad(), presence = Biquad()
    private var cabCutA = Biquad(), cabCutB = Biquad(), air = Biquad(), dcBlock = Biquad()
    private let reverb: RoomReverb
    /// Off renders the guitar dry (tests that need a plain signal use this).
    var roomEnabled = true

    init(sampleRate: Double, voice: GuitarVoice) {
        self.sampleRate = sampleRate
        settings = AmpSettings.settings(for: voice)
        reverb = RoomReverb(sampleRate: sampleRate)
        configure()
    }

    func setVoice(_ voice: GuitarVoice) {
        settings = AmpSettings.settings(for: voice)
        configure()
    }

    func reset() {
        configure()
        reverb.clear()
        previousInput = 0
    }

    private func configure() {
        let sr = sampleRate, s = settings
        let osr = sr * Double(Self.oversample)
        bodyLow = Biquad(.bandpass, frequency: 110, q: 1.6, sampleRate: sr)
        bodyMid = Biquad(.bandpass, frequency: 240, q: 1.4, sampleRate: sr)
        driveLowCut = Biquad(.highpass1, frequency: s.driveLowCutHz, q: 0.7, sampleRate: osr)
        driveTone = Biquad(.lowpass, frequency: s.driveToneHz, q: 0.6, sampleRate: osr)
        ampLowCut = Biquad(.highpass, frequency: s.ampLowCutHz, q: 0.6, sampleRate: osr)
        // 4th-order Butterworth around the clippers: removes images before and aliases after.
        let edge = min(sr * 0.45, 20_000)
        upA = Biquad(.lowpass, frequency: edge, q: 0.5412, sampleRate: osr)
        upB = Biquad(.lowpass, frequency: edge, q: 1.3066, sampleRate: osr)
        downA = Biquad(.lowpass, frequency: edge, q: 0.5412, sampleRate: osr)
        downB = Biquad(.lowpass, frequency: edge, q: 1.3066, sampleRate: osr)
        mid = Biquad(.peak(gainDB: s.midDB), frequency: s.midHz, q: 0.8, sampleRate: sr)
        if s.cabinetHighHz > 0 {
            cabLowCut = Biquad(.highpass, frequency: 70, q: 0.7, sampleRate: sr)
            cabResonance = Biquad(.peak(gainDB: 3.5), frequency: s.cabinetLowHz, q: 1.3, sampleRate: sr)
            presence = Biquad(.peak(gainDB: s.presenceDB), frequency: 2_400, q: 1.1, sampleRate: sr)
            cabCutA = Biquad(.lowpass, frequency: s.cabinetHighHz, q: 0.5412, sampleRate: sr)
            cabCutB = Biquad(.lowpass, frequency: s.cabinetHighHz, q: 1.3066, sampleRate: sr)
        }
        if s.airHz > 0 { air = Biquad(.lowpass, frequency: s.airHz, q: 0.7, sampleRate: sr) }
        dcBlock = Biquad(.highpass, frequency: 40, q: 0.7, sampleRate: sr)
    }

    @inline(__always)
    private static func clip(_ v: Double, bias: Double) -> Double {
        // Soft, slightly asymmetric clipping; 0 stays 0 so silence stays silent.
        tanh(v + bias) - tanh(bias)
    }

    @inline(__always)
    func process(_ input: Double) -> Double {
        let s = settings
        var x = input * s.inputGain
        if s.bodyMix > 0 { x += (bodyLow.process(x) * 1.8 + bodyMid.process(x)) * s.bodyMix }

        if s.drive > 0 || s.ampGain > 0 {
            // Linear interpolation up to 4×, clip there, filter and keep every fourth sample.
            var out = 0.0
            let step = 1.0 / Double(Self.oversample)
            for k in 1...Self.oversample {
                var v = previousInput + (x - previousInput) * (Double(k) * step)
                v = upB.process(upA.process(v))
                if s.drive > 0 {
                    // Pedal: the clean signal plus a clipped, bass-cut copy (the classic mid hump).
                    let hump = Self.clip(driveLowCut.process(v) * s.drive, bias: 0) * 0.5
                    v = driveTone.process(v + hump)
                }
                if s.ampGain > 0 { v = Self.clip(ampLowCut.process(v) * s.ampGain, bias: s.bias) }
                out = downB.process(downA.process(v))
            }
            previousInput = x
            x = out
        }

        if s.midDB != 0 { x = mid.process(x) }
        if s.cabinetHighHz > 0 {
            x = cabLowCut.process(x)
            x = cabResonance.process(x)
            x = presence.process(x)
            x = cabCutB.process(cabCutA.process(x))
        } else if s.airHz > 0 {
            x = air.process(x)
        }
        x = dcBlock.process(x)
        if s.reverb > 0 && roomEnabled { x += reverb.process(x) * s.reverb }
        return Self.limit(x * s.outputGain)
    }

    /// Transparent below 0.8, then bends smoothly towards 1 so a hard pick never clips.
    @inline(__always)
    static func limit(_ y: Double) -> Double {
        let a = abs(y)
        if a <= 0.8 { return y }
        let soft = 0.8 + 0.2 * tanh((a - 0.8) / 0.2)
        return y < 0 ? -soft : soft
    }
}

/// A small, dark room (Schroeder–Moorer reverb: eight damped combs into four allpasses).
final class RoomReverb: @unchecked Sendable {
    private static let combTunings = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private static let allpassTunings = [556, 441, 341, 225]
    private let combLength: UnsafeMutablePointer<Int>
    private let combStart: UnsafeMutablePointer<Int>
    private let combIndex: UnsafeMutablePointer<Int>
    private let combStore: UnsafeMutablePointer<Double>
    private let allpassLength: UnsafeMutablePointer<Int>
    private let allpassStart: UnsafeMutablePointer<Int>
    private let allpassIndex: UnsafeMutablePointer<Int>
    private let buffer: UnsafeMutablePointer<Double>
    private let total: Int
    private let feedback = 0.8
    private let damping = 0.3

    init(sampleRate: Double) {
        let scale = sampleRate / 44_100
        let nc = Self.combTunings.count, na = Self.allpassTunings.count
        combLength = .allocate(capacity: nc); combStart = .allocate(capacity: nc)
        combIndex = .allocate(capacity: nc); combStore = .allocate(capacity: nc)
        allpassLength = .allocate(capacity: na); allpassStart = .allocate(capacity: na); allpassIndex = .allocate(capacity: na)
        var offset = 0
        for (i, t) in Self.combTunings.enumerated() {
            combLength[i] = max(8, Int((Double(t) * scale).rounded())); combStart[i] = offset; offset += combLength[i]
        }
        for (i, t) in Self.allpassTunings.enumerated() {
            allpassLength[i] = max(4, Int((Double(t) * scale).rounded())); allpassStart[i] = offset; offset += allpassLength[i]
        }
        total = offset
        buffer = .allocate(capacity: total)
        clear()
    }

    deinit {
        [combLength, combStart, combIndex, allpassLength, allpassStart, allpassIndex].forEach { $0.deallocate() }
        combStore.deallocate()
        buffer.deallocate()
    }

    func clear() {
        buffer.initialize(repeating: 0, count: total)
        for i in 0..<Self.combTunings.count { combIndex[i] = 0; combStore[i] = 0 }
        for i in 0..<Self.allpassTunings.count { allpassIndex[i] = 0 }
    }

    @inline(__always)
    func process(_ x: Double) -> Double {
        let input = x * 0.05
        var sum = 0.0
        for i in 0..<Self.combTunings.count {
            let p = combStart[i] + combIndex[i]
            let out = buffer[p]
            combStore[i] = out * (1 - damping) + combStore[i] * damping
            buffer[p] = input + combStore[i] * feedback
            combIndex[i] += 1
            if combIndex[i] >= combLength[i] { combIndex[i] = 0 }
            sum += out
        }
        var y = sum
        for i in 0..<Self.allpassTunings.count {
            let p = allpassStart[i] + allpassIndex[i]
            let b = buffer[p]
            buffer[p] = y + b * 0.5
            y = b - y
            allpassIndex[i] += 1
            if allpassIndex[i] >= allpassLength[i] { allpassIndex[i] = 0 }
        }
        return y
    }
}
