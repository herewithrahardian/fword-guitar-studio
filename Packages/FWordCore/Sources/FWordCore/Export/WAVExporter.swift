import Foundation

/// Renders the guitar melody offline with the same synthesizer used for playback and writes
/// a 16-bit PCM mono WAV file. Guitar only — no accompaniment is ever mixed in.
public enum WAVExporter {
    public static func export(_ c: Composition, voice: GuitarVoice, sampleRate: Double = 44_100) -> Data {
        let synth = GuitarSynth(sampleRate: sampleRate, voice: voice)
        let schedule = PlaybackSchedule(composition: c, options: PlaybackOptions(), sampleRate: sampleRate)
        var samples = synth.renderOffline(schedule)
        normalize(&samples, peak: 0.89)
        return encode(samples, sampleRate: Int(sampleRate))
    }

    static func normalize(_ s: inout [Float], peak: Float) {
        let m = s.reduce(Float(0)) { max($0, abs($1)) }
        guard m > 0 else { return }
        let g = min(4, peak / m)
        for i in s.indices { s[i] *= g }
    }

    public static func encode(_ samples: [Float], sampleRate: Int) -> Data {
        var d = Data()
        let dataBytes = samples.count * 2
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataBytes))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataBytes))
        d.reserveCapacity(d.count + dataBytes)
        for s in samples {
            let v = Int16(max(-1, min(1, s)) * 32767)
            u16(UInt16(bitPattern: v))
        }
        return d
    }
}
