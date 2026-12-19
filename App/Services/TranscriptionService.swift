import Foundation
import FWordCore
import UniformTypeIdentifiers

/// Server endpoints for full-song transcription and link inspiration (see docs/BACKEND.md).
extension BackendClient {
    struct TranscribeResponse: Decodable, Sendable {
        var notes: [RawNote]
        var separation: String
        var stem: String
        var durationSeconds: Double
        var noteEventsDetected: Int
        /// e.g. that vocals were not removed (no Demucs on the server). Missing from older servers.
        var warnings: [String]?
        /// Notes dropped because they leaked in from another stem (vocals, keys, bass).
        var bleedNotesRemoved: Int?
    }

    /// Uploads an audio file; the server separates the melody stem and detects its notes.
    func transcribe(fileURL: URL, stem: String) async throws -> TranscribeResponse {
        var components = URLComponents(url: baseURL.appending(path: "v1/transcribe"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "stem", value: stem)]
        // Separation plus note detection of a whole song can take a few minutes on a CPU server.
        var req = URLRequest(url: components.url!, timeoutInterval: 660)
        req.httpMethod = "POST"
        let type = UTType(filenameExtension: fileURL.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        req.setValue(type.hasPrefix("audio/") ? type : "application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue("FWord-iOS/1.0", forHTTPHeaderField: "User-Agent")
        authorize(&req)
        let (data, response) = try await session.upload(for: req, fromFile: fileURL)
        return try decode(TranscribeResponse.self, data: data, response: response)
    }

    struct LinkInfo: Decodable, Sendable {
        struct Metadata: Decodable, Sendable { var platform: String; var title: String?; var author: String?; var url: String }
        struct Suggestion: Decodable, Sendable {
            struct Key: Decodable, Sendable { var root: String; var mode: String }
            struct Meter: Decodable, Sendable { var beats: Int; var beatUnit: Int }
            var genre: String
            var mood: String
            var style: String
            var key: Key
            var scale: String
            var bpm: Int
            var timeSignature: Meter
            var confidence: String
            var reasoning: String
        }
        var metadata: Metadata
        var metadataFound: Bool
        var suggestion: Suggestion
        var model: String
        var note: String
    }

    func linkInfo(url: String, description: String?) async throws -> LinkInfo {
        var req = URLRequest(url: baseURL.appending(path: "v1/link-info"), timeoutInterval: 90)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("FWord-iOS/1.0", forHTTPHeaderField: "User-Agent")
        authorize(&req)
        var body: [String: String] = ["url": url]
        if let description, !description.isEmpty { body["description"] = description }
        req.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: req)
        return try decode(LinkInfo.self, data: data, response: response)
    }

    private func authorize(_ req: inout URLRequest) {
        if let accessToken, !accessToken.isEmpty { req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
    }

    private func decode<T: Decodable>(_ type: T.Type, data: Data, response: URLResponse) throws -> T {
        guard let http = response as? HTTPURLResponse else { throw Failure.badResponse("no HTTP response") }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(ServerError.self, from: data))?.error.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw Failure.http(http.statusCode, message)
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw Failure.badResponse("the answer did not have the expected fields (\(error.localizedDescription))")
        }
    }
}

extension BackendClient.LinkInfo.Suggestion {
    /// Applies the suggestion to generation settings. Unknown values (a newer server) keep the current setting.
    func apply(to request: inout GenerationRequest) {
        if let g = Genre(rawValue: genre) { request.genre = g }
        if let m = Mood(rawValue: mood) { request.mood = m }
        if let s = MelodyStyle(rawValue: style) { request.style = s }
        if let pc = PitchSpeller.pitchClass(of: key.root), let mode = KeyMode(rawValue: key.mode) {
            request.key = MusicKey(tonic: pc, mode: mode)
        }
        if let s = ScaleType(rawValue: scale) {
            request.scale = s.impliedMode == request.key.mode ? s : (request.key.mode == .major ? .major : .minor)
        } else if request.scale.impliedMode != request.key.mode {
            request.scale = request.key.mode == .major ? .major : .minor
        }
        request.tempo = min(220, max(40, bpm))
        let ts = TimeSignature(beats: timeSignature.beats, beatUnit: timeSignature.beatUnit)
        if TimeSignature.presets.contains(ts) { request.timeSignature = ts }
    }
}

/// Runs transcriptions off the main thread: on the device (guitar, voice, lead line of a full band)
/// or on the server (full band with stem separation). Either way the notes are fitted to the grid by the same core code.
struct TranscriptionService: Sendable {
    struct Outcome: Sendable {
        var result: TranscriptionResult
        /// e.g. "Demucs stem separation (vocals)" for server results.
        var detail: String
    }

    enum Input: Sendable {
        case samples([Float], sampleRate: Double)
        case file(URL)
    }

    func transcribeOnDevice(_ input: Input, options: TranscriptionOptions) async throws -> Outcome {
        try await Task.detached(priority: .userInitiated) {
            let samples: [Float]
            let rate: Double
            switch input {
            case .samples(let s, let r): samples = s; rate = r
            case .file(let url):
                let decoded = try AudioFileDecoder.decode(url)
                samples = decoded.samples
                rate = decoded.sampleRate
            }
            try Task.checkCancellation()
            let raw = MelodyTranscriber.detectNotes(samples: samples, sampleRate: rate, source: options.source)
            let result = try MelodyTranscriber.compose(raw, options: options, onDevice: true)
            let detail = options.source != .fullSong ? "Transcribed on this device with basic-pitch"
                : OpenUnmixModel.isAvailable ? "Transcribed on this device · singer taken out with Open-Unmix, lead line found with basic-pitch (drums, bass and keys not separated)"
                : "Transcribed on this device with basic-pitch · lead line followed in the full mix (no separation)"
            return Outcome(result: result, detail: detail)
        }.value
    }

    func transcribeOnServer(fileURL: URL, stem: String, client: BackendClient, options: TranscriptionOptions) async throws -> (Outcome, [RawNote]) {
        let response = try await client.transcribe(fileURL: fileURL, stem: stem)
        var result = try MelodyTranscriber.compose(response.notes, options: options, onDevice: false)
        result.warnings = (response.warnings ?? []) + result.warnings
        var separation = switch response.separation {
        case "demucs": "Demucs stem separation (\(response.stem))"
        case "openunmix": "singer taken out with Open-Unmix (Demucs not installed on the server: drums, bass and keys not separated)"
        case "hpss": "harmonic/percussive separation (Demucs not installed on the server: vocals not removed)"
        default: "no separation"
        }
        if let removed = response.bleedNotesRemoved, removed > 0 {
            separation += " · \(removed) note\(removed == 1 ? "" : "s") from other instruments left out"
        }
        return (Outcome(result: result, detail: "Transcribed by the F WORD server · \(separation)"), response.notes)
    }
}
