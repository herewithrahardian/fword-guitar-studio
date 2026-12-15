import AVFoundation
import FWordCore
import Foundation
import Observation

/// Thread-safe sample store the microphone tap writes into (the tap runs on an audio thread).
final class SampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var peak: Float = 0

    func append(_ pointer: UnsafePointer<Float>, count: Int) {
        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: pointer, count: count))
        for i in 0..<count { peak = max(peak, abs(pointer[i])) }
        lock.unlock()
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return samples.count }

    /// The newest `n` samples, plus the peak level since the last call.
    func tail(_ n: Int) -> (samples: [Float], peak: Float) {
        lock.lock(); defer { lock.unlock() }
        let p = peak
        peak = 0
        return (Array(samples.suffix(n)), p)
    }

    func all() -> [Float] { lock.lock(); defer { lock.unlock() }; return samples }
    func reset() { lock.lock(); samples.removeAll(keepingCapacity: true); peak = 0; lock.unlock() }
}

/// Records mono audio from the microphone and shows the live pitch while recording.
@MainActor
@Observable
final class AudioRecorder {
    enum State: Equatable { case idle, recording, finished }

    private(set) var state: State = .idle
    private(set) var elapsed: TimeInterval = 0
    /// 0...1 input level for the meter.
    private(set) var level: Double = 0
    /// The note being sung or played right now (nil = no clear pitch).
    private(set) var livePitch: Double?
    private(set) var sampleRate: Double = 44_100
    var errorMessage: String?

    static let maxDuration: TimeInterval = 180

    private let engine = AVAudioEngine()
    private let buffer = SampleBuffer()
    private var timer: Timer?
    private let tracker: PitchTracker = {
        var t = PitchTracker()
        t.minFrequency = 65
        t.maxFrequency = 1_500
        return t
    }()

    var hasRecording: Bool { state == .finished && buffer.count > 0 }

    func start() async {
        errorMessage = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = "F WORD needs microphone access to hear your melody. Turn it on in Settings → Privacy & Security → Microphone."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                errorMessage = "No microphone is available."
                return
            }
            sampleRate = format.sampleRate
            buffer.reset()
            let store = buffer
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { pcm, _ in
                guard let data = pcm.floatChannelData else { return }
                store.append(data[0], count: Int(pcm.frameLength))
            }
            engine.prepare()
            try engine.start()
            state = .recording
            elapsed = 0
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } catch {
            errorMessage = "Recording could not start: \(error.localizedDescription)"
            stopEngine()
        }
    }

    private func tick() {
        guard state == .recording else { return }
        elapsed = Double(buffer.count) / sampleRate
        let (recent, peak) = buffer.tail(Int(sampleRate * 0.1))
        level = min(1, Double(peak) * 1.4)
        livePitch = tracker.estimateLatest(recent, sampleRate: sampleRate)?.midi
        if elapsed >= Self.maxDuration { stop() }
    }

    func stop() {
        guard state == .recording else { return }
        stopEngine()
        state = .finished
        livePitch = nil
        level = 0
    }

    func discard() {
        if state == .recording { stopEngine() }
        buffer.reset()
        state = .idle
        elapsed = 0
    }

    func samples() -> [Float] { buffer.all() }

    private func stopEngine() {
        timer?.invalidate()
        timer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // Back to playback-only so the guitar sound uses the normal speaker route.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
    }
}

/// Decodes an audio file (MP3, M4A/AAC, WAV, AIFF, CAF, FLAC) into mono samples.
enum AudioFileDecoder {
    enum Failure: Error, LocalizedError {
        case unreadable(String)
        case tooLong(Double)
        case empty
        var errorDescription: String? {
            switch self {
            case .unreadable(let why): "This audio file could not be read (\(why)). Use MP3, M4A, WAV, AIFF or FLAC."
            case .tooLong(let s): "This file is \(Int(s / 60)) minutes long. On-device transcription takes up to 10 minutes of audio."
            case .empty: "This audio file is empty."
            }
        }
    }

    static let maxSeconds = 600.0

    static func decode(_ url: URL) throws -> (samples: [Float], sampleRate: Double) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw Failure.unreadable(error.localizedDescription) }
        let format = file.processingFormat
        let seconds = Double(file.length) / format.sampleRate
        guard file.length > 0 else { throw Failure.empty }
        guard seconds <= maxSeconds else { throw Failure.tooLong(seconds) }
        var mono = [Float]()
        mono.reserveCapacity(Int(file.length))
        let chunk: AVAudioFrameCount = 65_536
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw Failure.unreadable("no buffer") }
        while file.framePosition < file.length {
            do { try file.read(into: pcm, frameCount: chunk) } catch { throw Failure.unreadable(error.localizedDescription) }
            let frames = Int(pcm.frameLength)
            if frames == 0 { break }
            guard let channels = pcm.floatChannelData else { throw Failure.unreadable("not PCM audio") }
            let n = Int(format.channelCount)
            for i in 0..<frames {
                var sum: Float = 0
                for c in 0..<n { sum += channels[c][i] }
                mono.append(sum / Float(n))
            }
        }
        guard !mono.isEmpty else { throw Failure.empty }
        return (mono, format.sampleRate)
    }
}
