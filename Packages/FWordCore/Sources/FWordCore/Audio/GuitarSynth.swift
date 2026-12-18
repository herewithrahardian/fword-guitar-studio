import Foundation

/// String parameters for each guitar sound (the amp and room are in `AmpSettings`).
struct VoiceModel: Sendable {
    var decaySeconds: Double      // T60 at 220 Hz
    var stretch: Double           // loop filter coefficient, 0 (bright) ... 0.5 (dark)
    var pickBrightness: Double    // 0 ... 1
    var pickPosition: Double      // fraction of the string length

    static func model(for voice: GuitarVoice) -> VoiceModel {
        switch voice {
        case .clean: VoiceModel(decaySeconds: 3.6, stretch: 0.22, pickBrightness: 0.72, pickPosition: 0.13)
        case .acoustic: VoiceModel(decaySeconds: 2.6, stretch: 0.16, pickBrightness: 0.88, pickPosition: 0.11)
        case .nylon: VoiceModel(decaySeconds: 2.6, stretch: 0.4, pickBrightness: 0.38, pickPosition: 0.19)
        case .overdrive: VoiceModel(decaySeconds: 4.5, stretch: 0.22, pickBrightness: 0.7, pickPosition: 0.12)
        case .distortion: VoiceModel(decaySeconds: 5.0, stretch: 0.24, pickBrightness: 0.62, pickPosition: 0.12)
        }
    }
}

/// One vibrating string: an extended Karplus-Strong waveguide with fractional delay,
/// tunable loop filter, pick-position comb, pitch glides (bend, slide, vibrato) and muting.
struct StringVoice {
    static let bufferSize = 4096
    let buffer: UnsafeMutablePointer<Double>
    var write = 0
    var lastRead = 0.0
    var active = false
    var muting = false
    var loopGain = 0.999
    var muteGain = 0.9
    var stretch = 0.2
    // Pitch control (in MIDI semitones).
    var basePitch = 60.0
    var glideFrom = 60.0
    var glideSamples = 0
    var glideCounter = 0
    var bendTarget = 0.0
    var bendSamples = 1
    var noteAge = 0
    var vibratoDepth = 0.0
    var vibratoPhase = 0.0
    var amplitude = 1.0
    var noteID: UUID?

    init() {
        buffer = UnsafeMutablePointer<Double>.allocate(capacity: Self.bufferSize)
        buffer.initialize(repeating: 0, count: Self.bufferSize)
    }

    func deallocate() { buffer.deallocate() }

    mutating func silence() {
        buffer.update(repeating: 0, count: Self.bufferSize)
        active = false
        muting = false
    }
}

/// Real-time capable guitar synthesizer (monophonic melody, one waveguide per string).
/// No memory is allocated in `render`, so it can run inside an audio render callback.
public final class GuitarSynth: @unchecked Sendable {
    public let sampleRate: Double
    public private(set) var voice: GuitarVoice
    private var model: VoiceModel
    private var strings: [StringVoice]
    private var schedule: PlaybackSchedule?
    private var noteIndex = 0
    private var countInIndex = 0
    private var metronomeIndex = 0
    private var offIndex = 0
    private var padIndex = 0
    private var padOffSample = Int.max
    private var pad: PadEngine
    private var noteOffOrder: [Int] = []
    private var rng = SeededRandom(seed: 7)
    // Body or amp, cabinet and room.
    private let amp: AmpChain
    // Click (metronome / count-in) oscillator.
    private var clickPhase = 0.0, clickFreq = 1500.0, clickRemaining = 0, clickLength = 1
    private let lock = NSLock()

    /// Playback position in samples relative to the region start. Negative during count-in.
    public private(set) var position = 0
    public private(set) var isPlaying = false
    public private(set) var finished = false
    /// The small room reverb after the amp. Tests that analyse the notes switch it off.
    var roomEnabled: Bool {
        get { amp.roomEnabled }
        set { lock.lock(); amp.roomEnabled = newValue; lock.unlock() }
    }
    public var guitarVolume: Double = 0.9
    public var metronomeVolume: Double = 0.6
    public var padVolume: Double = 0.55

    public init(sampleRate: Double, voice: GuitarVoice) {
        self.sampleRate = sampleRate
        self.voice = voice
        self.model = VoiceModel.model(for: voice)
        strings = (0..<6).map { _ in StringVoice() }
        amp = AmpChain(sampleRate: sampleRate, voice: voice)
        pad = PadEngine(sampleRate: sampleRate)
        noteOffOrder.reserveCapacity(4096)
    }

    deinit { strings.forEach { $0.deallocate() } }

    public func setVoice(_ v: GuitarVoice) {
        lock.lock(); defer { lock.unlock() }
        voice = v
        model = VoiceModel.model(for: v)
        amp.setVoice(v)
    }

    /// Loads a schedule and rewinds to the count-in (or to `startPosition`).
    public func load(_ s: PlaybackSchedule, startPosition: Int? = nil) {
        lock.lock(); defer { lock.unlock() }
        schedule = s
        for i in strings.indices { strings[i].silence() }
        pad.silence()
        amp.reset()
        noteOffOrder = s.notes.indices.sorted { s.notes[$0].endSample < s.notes[$1].endSample }
        seekLocked(to: startPosition ?? -s.countInSamples)
        finished = false
    }

    public func play() { lock.lock(); isPlaying = schedule != nil; lock.unlock() }
    public func pause() { lock.lock(); isPlaying = false; lock.unlock() }

    public func stop() {
        lock.lock(); defer { lock.unlock() }
        isPlaying = false
        for i in strings.indices { strings[i].silence() }
        pad.silence()
        if let s = schedule { seekLocked(to: -s.countInSamples) }
    }

    public func seek(to pos: Int) {
        lock.lock(); defer { lock.unlock() }
        for i in strings.indices { strings[i].silence() }
        pad.silence()
        seekLocked(to: pos)
    }

    private func seekLocked(to pos: Int) {
        guard let s = schedule else { return }
        position = pos
        finished = false
        let rel = max(0, pos)
        noteIndex = s.notes.firstIndex { $0.startSample >= rel } ?? s.notes.count
        offIndex = noteOffOrder.firstIndex { s.notes[$0].endSample >= rel } ?? noteOffOrder.count
        countInIndex = pos < 0 ? (s.countInClicks.firstIndex { $0.sample - s.countInSamples >= pos } ?? s.countInClicks.count) : s.countInClicks.count
        metronomeIndex = s.metronomeClicks.firstIndex { $0.sample >= rel } ?? s.metronomeClicks.count
        // A chord already sounding at the new position starts straight away.
        padIndex = s.chords.firstIndex { $0.endSample > rel } ?? s.chords.count
        padOffSample = Int.max
    }

    /// Current song tick (for the playhead), or nil when nothing is loaded.
    public var currentTick: Double? {
        guard let s = schedule else { return nil }
        return s.tick(atPosition: position)
    }

    public var isInCountIn: Bool { position < 0 }

    /// Renders mono float samples. Safe for real-time use; outputs silence if the lock is busy.
    public func render(into out: UnsafeMutablePointer<Float>, frames: Int) {
        guard lock.try() else {
            out.update(repeating: 0, count: frames)
            return
        }
        defer { lock.unlock() }
        guard isPlaying, let s = schedule else {
            out.update(repeating: 0, count: frames)
            return
        }
        for f in 0..<frames {
            out[f] = Float(nextSample(s))
            position += 1
            if position >= s.regionLengthSamples + (s.loop ? 0 : Int(sampleRate * 1.5)) {
                if s.loop {
                    for i in strings.indices { strings[i].muting = true; strings[i].muteGain = muteGain(for: strings[i], seconds: 0.03) }
                    pad.releaseAll()
                    seekLocked(to: 0)
                } else {
                    isPlaying = false
                    finished = true
                    for g in (f + 1)..<max(f + 1, frames) { out[g] = 0 }
                    return
                }
            }
        }
    }

    /// Renders the whole schedule offline (used for WAV export and tests).
    public func renderOffline(_ s: PlaybackSchedule, tailSeconds: Double = 1.5) -> [Float] {
        var noLoop = s
        noLoop.loop = false
        load(noLoop, startPosition: -s.countInSamples)
        play()
        let total = s.countInSamples + s.regionLengthSamples + Int(sampleRate * tailSeconds)
        var result = [Float](repeating: 0, count: total)
        result.withUnsafeMutableBufferPointer { buf in
            var done = 0
            while done < total {
                let n = min(1024, total - done)
                render(into: buf.baseAddress! + done, frames: n)
                done += n
                if finished { break }
            }
        }
        return result
    }

    // MARK: Per-sample processing

    @inline(__always)
    private func nextSample(_ s: PlaybackSchedule) -> Double {
        var click = 0.0
        if position < 0 {
            let rel = position + s.countInSamples
            while countInIndex < s.countInClicks.count && s.countInClicks[countInIndex].sample <= rel {
                startClick(accent: s.countInClicks[countInIndex].accent)
                countInIndex += 1
            }
        } else {
            while metronomeIndex < s.metronomeClicks.count && s.metronomeClicks[metronomeIndex].sample <= position {
                startClick(accent: s.metronomeClicks[metronomeIndex].accent)
                metronomeIndex += 1
            }
            while offIndex < noteOffOrder.count && s.notes[noteOffOrder[offIndex]].endSample <= position {
                let n = s.notes[noteOffOrder[offIndex]]
                if !n.holdsIntoNext { noteOff(n) }
                offIndex += 1
            }
            while noteIndex < s.notes.count && s.notes[noteIndex].startSample <= position {
                noteOn(s.notes[noteIndex], schedule: s)
                noteIndex += 1
            }
            if position >= padOffSample {
                pad.releaseAll()
                padOffSample = Int.max
            }
            while padIndex < s.chords.count && s.chords[padIndex].startSample <= position {
                pad.play(s.chords[padIndex].pitches)
                padOffSample = s.chords[padIndex].endSample
                padIndex += 1
            }
        }
        if clickRemaining > 0 {
            let env = Double(clickRemaining) / Double(clickLength)
            click = sin(clickPhase) * env * env * metronomeVolume * 0.5
            clickPhase += 2 * Double.pi * clickFreq / sampleRate
            clickRemaining -= 1
        }

        var sum = 0.0
        for i in strings.indices where strings[i].active {
            sum += tickString(&strings[i])
        }
        return process(sum) * guitarVolume + pad.next() * padVolume + click
    }

    private func startClick(accent: Bool) {
        clickFreq = accent ? 2000 : 1400
        clickLength = Int(sampleRate * 0.03)
        clickRemaining = clickLength
        clickPhase = 0
    }

    @inline(__always)
    private func process(_ x: Double) -> Double { amp.process(x) }

    private func frequency(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    /// Feedback gain and loop-filter amount for a note. The fundamental dies away in `seconds`
    /// (shorter for higher notes, as on a real string). The loop lowpass loses a little on every
    /// round trip, which on high notes is many trips a second: there it is eased off so a high
    /// note sings as long as it should, and the rest of its loss is made up in the gain.
    private func stringLoop(pitch: Double, seconds: Double, stretch: Double) -> (gain: Double, stretch: Double) {
        let f = frequency(pitch)
        let t60 = seconds * pow(220 / f, 0.35)
        let target = pow(0.001, 1 / (max(0.02, t60) * f))
        let oneMinusCos = 1 - cos(2 * Double.pi * f / sampleRate)
        // Largest stretch whose loss at f stays under 70 % of the loss this note may have.
        let allowed = 0.7 * (1 - target * target)
        let k = allowed / (2 * max(1e-9, oneMinusCos))
        let maxStretch = k >= 0.25 ? 0.5 : (1 - (1 - 4 * k).squareRoot()) / 2
        let s = min(stretch, maxStretch)
        let filter = (1 - 2 * s * (1 - s) * oneMinusCos).squareRoot()
        return (min(0.99995, target / filter), s)
    }

    private func muteGain(for v: StringVoice, seconds: Double) -> Double {
        let f = frequency(v.basePitch)
        return pow(0.001, 1 / (max(0.005, seconds) * f))
    }

    private func noteOn(_ n: ScheduledNote, schedule s: PlaybackSchedule) {
        let idx = max(0, min(5, n.string - 1))
        // Monophonic line: any other ringing string is damped by the fretting hand (not in a strummed chord).
        for i in strings.indices where !s.ringsTogether && i != idx && strings[i].active && !strings[i].muting {
            strings[i].muting = true
            strings[i].muteGain = muteGain(for: strings[i], seconds: 0.05)
        }
        var v = strings[idx]
        let pitch = Double(n.pitch)
        let palm = n.technique == .palmMute
        let loop = stringLoop(pitch: pitch, seconds: palm ? 0.28 : model.decaySeconds, stretch: palm ? 0.45 : model.stretch)
        v.stretch = loop.stretch
        v.loopGain = loop.gain
        v.muting = false
        v.noteAge = 0
        v.noteID = n.noteID
        v.bendTarget = n.technique == .bend ? n.bendSemitones : 0
        let noteSamples = max(1, n.endSample - n.startSample)
        v.bendSamples = max(1, min(Int(sampleRate * 0.12), noteSamples / 3))
        v.vibratoDepth = n.technique == .vibrato ? 0.28 : 0
        let amp = 0.25 + 0.75 * Double(n.velocity) / 127.0

        if n.legato && v.active {
            if n.technique == .slide, let from = n.previousPitch {
                v.glideFrom = Double(from)
                v.glideSamples = max(1, min(Int(sampleRate * 0.09), noteSamples / 2))
                v.glideCounter = 0
            } else {
                v.glideSamples = 0
                // Hammer-ons and pull-offs add a little energy to the string.
                excite(&v, pitch: pitch, amplitude: amp * 0.35, brightness: model.pickBrightness * 0.6, add: true)
            }
            v.basePitch = pitch
        } else {
            v.basePitch = pitch
            v.glideSamples = 0
            excite(&v, pitch: pitch, amplitude: amp, brightness: palm ? 0.3 : model.pickBrightness, add: false)
        }
        v.active = true
        strings[idx] = v
    }

    private func noteOff(_ n: ScheduledNote) {
        let idx = max(0, min(5, n.string - 1))
        guard strings[idx].noteID == n.noteID, strings[idx].active else { return }
        strings[idx].muting = true
        strings[idx].muteGain = muteGain(for: strings[idx], seconds: n.technique == .palmMute ? 0.03 : 0.07)
    }

    private func excite(_ v: inout StringVoice, pitch: Double, amplitude: Double, brightness: Double, add: Bool) {
        let period = sampleRate / frequency(pitch)
        let len = min(StringVoice.bufferSize - 4, Int(period.rounded(.up)) + 2)
        let combOffset = max(1, Int(period * model.pickPosition))
        var lp = 0.0
        let coeff = 1 - max(0.05, min(0.98, brightness))
        // Build the excitation in place, newest sample just behind the write pointer.
        var temp0 = 0.0
        for k in 0..<len {
            let noise = Double.random(in: -1...1, using: &rng)
            lp = lp + (noise - lp) * (1 - coeff)
            temp0 = lp
            let pos = (v.write - len + k + StringVoice.bufferSize * 2) % StringVoice.bufferSize
            v.buffer[pos] = add ? v.buffer[pos] + temp0 * amplitude : temp0 * amplitude
        }
        // Pick-position comb filter: subtract a delayed copy.
        for k in stride(from: len - 1, through: combOffset, by: -1) {
            let pos = (v.write - len + k + StringVoice.bufferSize * 2) % StringVoice.bufferSize
            let prev = (pos - combOffset + StringVoice.bufferSize) % StringVoice.bufferSize
            v.buffer[pos] -= v.buffer[prev] * 0.5 * (add ? 0.5 : 1)
        }
        v.lastRead = 0
    }

    @inline(__always)
    private func tickString(_ v: inout StringVoice) -> Double {
        var pitch = v.basePitch
        if v.glideSamples > 0 && v.glideCounter < v.glideSamples {
            let t = Double(v.glideCounter) / Double(v.glideSamples)
            pitch = v.glideFrom + (v.basePitch - v.glideFrom) * t
            v.glideCounter += 1
        }
        if v.bendTarget != 0 {
            let t = min(1, Double(v.noteAge) / Double(v.bendSamples))
            pitch += v.bendTarget * (t * t * (3 - 2 * t))
        }
        if v.vibratoDepth > 0 && v.noteAge > Int(sampleRate * 0.12) {
            v.vibratoPhase += 2 * Double.pi * 5.5 / sampleRate
            pitch += v.vibratoDepth * sin(v.vibratoPhase)
        }
        v.noteAge += 1
        let period = sampleRate / frequency(pitch)
        let delay = max(3, min(Double(StringVoice.bufferSize - 3), period - v.stretch))
        let readPos = Double(v.write) - delay
        let base = Int(floor(readPos))
        let d = readPos - Double(base)
        // Cubic Lagrange interpolation: an exact fractional delay that, unlike a straight line
        // between two samples, does not dull the tone on every round trip.
        let mask = StringVoice.bufferSize - 1
        let i0 = (base + StringVoice.bufferSize * 2) & mask
        let xm1 = v.buffer[(i0 - 1) & mask], x0 = v.buffer[i0], x1 = v.buffer[(i0 + 1) & mask], x2 = v.buffer[(i0 + 2) & mask]
        let dm1 = d - 1, dm2 = d - 2, dp1 = d + 1
        let read = -d * dm1 * dm2 / 6 * xm1 + dp1 * dm1 * dm2 / 2 * x0 - dp1 * d * dm2 / 2 * x1 + dp1 * d * dm1 / 6 * x2
        let filtered = (1 - v.stretch) * read + v.stretch * v.lastRead
        v.lastRead = read
        let g = v.muting ? v.muteGain : v.loopGain
        let y = filtered * g
        v.buffer[v.write] = y
        v.write = (v.write + 1) % StringVoice.bufferSize
        if v.muting && abs(y) < 1e-5 && v.noteAge % 256 == 0 {
            var energy = 0.0
            for k in stride(from: 0, to: StringVoice.bufferSize, by: 64) { energy += abs(v.buffer[k]) }
            if energy < 1e-4 { v.active = false; v.muting = false }
        }
        return y
    }
}
