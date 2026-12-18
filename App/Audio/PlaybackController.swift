import AVFoundation
import FWordCore
import Observation
import SwiftUI

/// Plays the guitar melody through AVAudioEngine. The sound is produced by FWordCore's
/// physical-model guitar synthesizer inside an AVAudioSourceNode render callback, so playback
/// works fully offline. It plays the guitar line, an optional metronome and, when switched on,
/// the chord track as a soft keyboard pad.
@MainActor
@Observable
final class PlaybackController {
    enum State: Equatable { case stopped, playing, paused }

    private(set) var state: State = .stopped
    /// Song position in ticks while playing or paused (nil when stopped).
    private(set) var currentTick: Double?
    private(set) var currentNoteID: UUID?
    private(set) var isCountingIn = false
    private(set) var lastError: String?

    private(set) var speed: Double = 1.0
    private(set) var volume: Double = 0.85
    private(set) var metronomeVolume: Double = 0.6
    private(set) var voice: GuitarVoice = .clean
    private(set) var countInBars: Int = 1
    private(set) var metronome = false
    private(set) var loopEnabled = false
    /// Plays the chord track as a keyboard pad under the guitar (songs without chords are unaffected).
    private(set) var chordPad = UserDefaults.standard.object(forKey: "chordPad") as? Bool ?? true
    /// Bars to loop or practise (0-based, end exclusive). nil = whole song.
    private(set) var loopBars: Range<Int>?

    func setSpeed(_ v: Double) {
        let clamped = min(1.5, max(0.5, v))
        guard clamped != speed else { return }
        speed = clamped
        reloadKeepingPosition()
    }
    func setVolume(_ v: Double) { volume = v; synth.guitarVolume = v }
    func setMetronomeVolume(_ v: Double) { metronomeVolume = v; synth.metronomeVolume = v }
    private(set) var padVolume: Double = 0.55
    func setPadVolume(_ v: Double) { padVolume = v; synth.padVolume = v }
    func setVoice(_ v: GuitarVoice) { voice = v; synth.setVoice(v) }
    func setCountInBars(_ v: Int) { countInBars = max(0, min(2, v)); reloadKeepingPosition() }
    func setMetronome(_ on: Bool) { guard on != metronome else { return }; metronome = on; reloadKeepingPosition() }
    func setChordPad(_ on: Bool) {
        guard on != chordPad else { return }
        chordPad = on
        UserDefaults.standard.set(on, forKey: "chordPad")
        reloadKeepingPosition()
    }
    func setLoopEnabled(_ on: Bool) { guard on != loopEnabled else { return }; loopEnabled = on; reloadKeepingPosition() }
    func setLoopBars(_ bars: Range<Int>?) { guard bars != loopBars else { return }; loopBars = bars; reloadKeepingPosition() }

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var synth: GuitarSynth
    private var schedule: PlaybackSchedule?
    private var composition: Composition?
    private var pollTask: Task<Void, Never>?
    private var notesByStart: [(start: Int, end: Int, id: UUID)] = []
    /// Where the next Play starts when the user picked a bar while stopped.
    private(set) var pendingStartTick: Int?
    @ObservationIgnored nonisolated(unsafe) private var configObserver: NSObjectProtocol?

    init() {
        synth = GuitarSynth(sampleRate: 44_100, voice: .clean)
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    // MARK: Setup

    private func ensureEngine() throws {
        if sourceNode != nil && engine.isRunning { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true)
        let sampleRate = engine.outputNode.outputFormat(forBus: 0).sampleRate > 0 ? engine.outputNode.outputFormat(forBus: 0).sampleRate : 44_100
        if sourceNode == nil || synth.sampleRate != sampleRate {
            if let old = sourceNode { engine.detach(old) }
            let newSynth = GuitarSynth(sampleRate: sampleRate, voice: voice)
            newSynth.guitarVolume = volume
            newSynth.metronomeVolume = metronomeVolume
            newSynth.padVolume = padVolume
            synth = newSynth
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
            let node = AVAudioSourceNode(format: format) { [newSynth] _, _, frameCount, audioBufferList -> OSStatus in
                let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
                guard let first = buffers.first, let data = first.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                let frames = Int(frameCount)
                newSynth.render(into: data, frames: frames)
                if buffers.count > 1 {
                    for i in 1..<buffers.count {
                        if let other = buffers[i].mData?.assumingMemoryBound(to: Float.self) { other.update(from: data, count: frames) }
                    }
                }
                return noErr
            }
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            sourceNode = node
            if let s = schedule, let c = composition {
                schedule = PlaybackSchedule(composition: c, options: options(), sampleRate: sampleRate)
                newSynth.load(schedule ?? s)
            }
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    private func handleConfigurationChange() {
        let wasPlaying = state == .playing
        let tick = currentTick
        sourceNode.map { engine.detach($0) }
        sourceNode = nil
        do {
            try ensureEngine()
            if let tick, let s = schedule { synth.load(s, startPosition: s.position(forTick: Int(tick))) }
            if wasPlaying { synth.play() }
        } catch {
            lastError = error.localizedDescription
            state = .stopped
        }
    }

    private func options() -> PlaybackOptions {
        PlaybackOptions(speed: speed, bars: loopBars, loop: loopEnabled, countInBars: countInBars, metronome: metronome, chordPad: chordPad)
    }

    // MARK: Loading

    /// Loads (or reloads after an edit) the composition. Keeps the play position when possible.
    func load(_ c: Composition) {
        let keepTick = currentTick
        let wasPlaying = state == .playing
        composition = c
        notesByStart = c.notes.map { ($0.start, $0.end, $0.id) }
        if let bars = loopBars, bars.upperBound > c.barCount { loopBars = nil }
        schedule = PlaybackSchedule(composition: c, options: options(), sampleRate: synth.sampleRate)
        if let s = schedule {
            if let keepTick, state != .stopped {
                synth.load(s, startPosition: s.position(forTick: Int(keepTick)))
            } else {
                synth.load(s)
            }
        }
        if wasPlaying { synth.play() }
    }

    private func reloadKeepingPosition() {
        guard let c = composition else { return }
        load(c)
    }

    // MARK: Transport

    func play() {
        guard composition != nil else { return }
        do {
            try ensureEngine()
            restoreSongSound()
            isPreviewingProgression = false
            if state == .stopped, let s = schedule {
                if let t = pendingStartTick, t > s.regionStartTick {
                    synth.load(s, startPosition: s.position(forTick: t))
                } else {
                    synth.load(s)
                }
            }
            pendingStartTick = nil
            synth.play()
            state = .playing
            lastError = nil
            startPolling()
        } catch {
            lastError = "Audio could not start: \(error.localizedDescription)"
            state = .stopped
        }
    }

    func pause() {
        synth.pause()
        state = .paused
    }

    func togglePlay() { state == .playing ? pause() : play() }

    func stop() {
        synth.stop()
        state = .stopped
        currentTick = nil
        currentNoteID = nil
        isCountingIn = false
        pendingStartTick = nil
        pollTask?.cancel()
    }

    func restart() {
        guard let s = schedule else { return }
        pendingStartTick = nil
        synth.load(s)
        if state == .playing { synth.play() } else { play() }
    }

    /// Moves the play position to the start of a bar.
    func seek(toBar bar: Int) {
        guard let s = schedule, let c = composition else { return }
        let tick = max(0, min(c.barCount - 1, bar)) * c.timeSignature.measureTicks
        if state == .stopped {
            pendingStartTick = tick
        } else {
            synth.seek(to: s.position(forTick: tick))
            currentTick = Double(tick)
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.poll()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func poll() {
        guard state != .stopped else { return }
        if synth.finished {
            stop()
            return
        }
        isCountingIn = synth.isInCountIn
        guard let tick = synth.currentTick else { return }
        currentTick = tick
        let t = Int(tick)
        // Binary search for the sounding note.
        var lo = 0, hi = notesByStart.count - 1, found: UUID?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if notesByStart[mid].start > t { hi = mid - 1 } else if notesByStart[mid].end <= t { lo = mid + 1 } else { found = notesByStart[mid].id; break }
        }
        currentNoteID = synth.isInCountIn ? nil : found
    }

    /// True while the synth uses the Chord Finder's sound instead of the song's.
    private var chordSoundActive = false
    private var strumCount = 0

    /// Strums a chord shape once (Chord Finder) with its own sound, then gives the synth back to the song.
    func strum(frets: [Int?], tuning: Tuning, capo: Int, voice chordVoice: GuitarVoice) {
        guard frets.contains(where: { $0 != nil }) else { return }
        if state != .stopped { stop() }
        do {
            try ensureEngine()
            synth.setVoice(chordVoice)
            chordSoundActive = true
            isPreviewingProgression = false
            let s = PlaybackSchedule.strum(frets: frets, tuning: tuning, capo: capo, sampleRate: synth.sampleRate)
            synth.load(s)
            synth.play()
            strumCount += 1
            let mine = strumCount
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(s.durationSeconds + 0.4))
                guard let self, mine == self.strumCount, self.state == .stopped else { return }
                self.synth.pause()
                self.restoreSongSound()
                if let full = self.schedule { self.synth.load(full) }
            }
        } catch {
            lastError = "Audio could not start: \(error.localizedDescription)"
        }
    }

    /// Plays one chord on the pad (chord pad and chord change), then gives the synth back to the song.
    func previewChord(_ symbol: String) {
        if state != .stopped { stop() }
        do {
            try ensureEngine()
            guard let s = PlaybackSchedule.padPreview(symbol: symbol, sampleRate: synth.sampleRate) else { return }
            isPreviewingProgression = false
            synth.load(s)
            synth.play()
            strumCount += 1
            let mine = strumCount
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(s.durationSeconds + 0.6))
                guard let self, mine == self.strumCount, self.state == .stopped else { return }
                self.synth.pause()
                if let full = self.schedule { self.synth.load(full) }
            }
        } catch {
            lastError = "Audio could not start: \(error.localizedDescription)"
        }
    }

    /// Plays a progression on the pad, one chord per `secondsPerChord` (the chord pad's Play button).
    /// Calling `previewChord`, `stopPreview` or playing the song stops it.
    func previewProgression(_ symbols: [String], secondsPerChord: Double) {
        if state != .stopped { stop() }
        do {
            try ensureEngine()
            guard let s = PlaybackSchedule.padProgression(symbols, secondsPerChord: secondsPerChord, sampleRate: synth.sampleRate) else { return }
            synth.load(s)
            synth.play()
            strumCount += 1
            let mine = strumCount
            isPreviewingProgression = true
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(s.durationSeconds + 0.6))
                guard let self, mine == self.strumCount else { return }
                self.endPreview()
            }
        } catch {
            lastError = "Audio could not start: \(error.localizedDescription)"
        }
    }

    /// True while `previewProgression` is playing.
    private(set) var isPreviewingProgression = false

    func stopPreview() {
        guard isPreviewingProgression else { return }
        strumCount += 1
        endPreview()
    }

    private func endPreview() {
        isPreviewingProgression = false
        guard state == .stopped else { return }
        synth.pause()
        if let full = schedule { synth.load(full) }
    }

    private func restoreSongSound() {
        guard chordSoundActive else { return }
        chordSoundActive = false
        synth.setVoice(voice)
    }

    /// Plays a single note immediately (used when tapping or editing a note).
    func audition(_ note: NoteEvent, in c: Composition) {
        guard state == .stopped else { return }
        restoreSongSound()
        var single = c
        var n = note
        n.start = 0
        n.duration = min(note.duration, Ticks.half)
        if n.technique.isLegatoFromPrevious { n.technique = .normal }
        single.notes = [n]
        single.barCount = 1
        single.timeSignature = .fourFour
        do {
            try ensureEngine()
            let s = PlaybackSchedule(composition: single, options: PlaybackOptions(), sampleRate: synth.sampleRate)
            synth.load(s)
            synth.play()
            // Restore the song schedule once the audition has ended.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.2))
                guard let self, self.state == .stopped, let full = self.schedule else { return }
                self.synth.pause()
                self.synth.load(full)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}
