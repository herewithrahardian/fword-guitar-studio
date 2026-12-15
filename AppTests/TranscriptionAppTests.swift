import FWordCore
import XCTest
@testable import FWord

/// Audio import, on-device transcription, and the server's transcribe / link-info endpoints.
final class TranscriptionAppTests: XCTestCase {
    private var client: BackendClient!

    override func setUp() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        client = BackendClient(baseURL: URL(string: "https://fword.test")!, accessToken: "secret-token", session: URLSession(configuration: config))
        StubProtocol.handler = nil
    }

    private func melody(tempo: Int = 100) throws -> Composition {
        let req = GenerationRequest(genre: .pop, mood: .happy, style: .mainMelody, key: MusicKey(tonic: 9, mode: .minor), scale: .minorPentatonic,
                                    tempo: tempo, bars: 4, difficulty: .beginner, seed: 11)
        var c = try LocalMelodyGenerator().generate(req).composition
        c.notes = c.notes.map { var n = $0; n.technique = .normal; n.bendSemitones = nil; return n }
        return c
    }

    private func temporaryFile(_ data: Data, ext: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "t-\(UUID().uuidString).\(ext)")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A WAV file of a known melody, decoded with AVAudioFile and transcribed on the device.
    func testImportedWAVIsTranscribedOnDevice() async throws {
        let original = try melody()
        let wav = WAVExporter.export(original, voice: .clean, sampleRate: 44_100)
        let url = try temporaryFile(wav, ext: "wav")

        let decoded = try AudioFileDecoder.decode(url)
        XCTAssertEqual(decoded.sampleRate, 44_100)
        XCTAssertGreaterThan(decoded.samples.count, 44_100)

        let options = TranscriptionOptions(title: "Test", source: .guitar, tempo: original.tempo, gridOrigin: 0)
        let outcome = try await TranscriptionService().transcribeOnDevice(.file(url), options: options)
        let got = outcome.result.composition.notes
        let expected = original.notes
        var hits = 0
        var used = Set<Int>()
        for e in expected {
            if let j = got.indices.first(where: { !used.contains($0) && got[$0].pitch == e.pitch && abs(got[$0].start - e.start) <= Ticks.sixteenth }) {
                used.insert(j); hits += 1
            }
        }
        let recall = Double(hits) / Double(expected.count)
        let precision = Double(hits) / Double(max(1, got.count))
        XCTAssertGreaterThan(recall, 0.8, "recall \(recall)")
        XCTAssertGreaterThan(precision, 0.8, "precision \(precision)")
        XCTAssertEqual(outcome.result.composition.source, .transcription(onDevice: true, input: .guitar))
    }

    func testUnreadableFileGivesAClearError() throws {
        let url = try temporaryFile(Data("not audio at all".utf8), ext: "mp3")
        XCTAssertThrowsError(try AudioFileDecoder.decode(url)) { error in
            XCTAssertTrue(describeError(error).contains("could not be read"), describeError(error))
        }
    }

    func testFullSongUploadsTheFileAndComposesTheServerNotes() async throws {
        let body = #"{"notes":[{"pitch":64,"onset":0.0,"offset":0.6,"confidence":0.9,"velocity":0.8},{"pitch":67,"onset":0.6,"offset":1.2,"confidence":0.9,"velocity":0.8},{"pitch":69,"onset":1.2,"offset":2.4,"confidence":0.9,"velocity":0.8}],"separation":"demucs","stem":"vocals","durationSeconds":3,"noteEventsDetected":9}"#
        StubProtocol.handler = { _ in (200, Data(body.utf8)) }
        let url = try temporaryFile(Data(repeating: 1, count: 2048), ext: "mp3")
        let (outcome, raw) = try await TranscriptionService().transcribeOnServer(
            fileURL: url, stem: "vocals", client: client, options: TranscriptionOptions(source: .fullSong, tempo: 100))
        let sent = try XCTUnwrap(StubProtocol.lastRequest)
        XCTAssertEqual(sent.url?.path, "/v1/transcribe")
        XCTAssertEqual(sent.url?.query, "stem=vocals")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Authorization"), "Bearer secret-token")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Content-Type"), "audio/mpeg")
        XCTAssertEqual(raw.count, 3)
        XCTAssertEqual(outcome.result.composition.notes.map(\.pitch), [64, 67, 69])
        XCTAssertEqual(outcome.result.composition.source, .transcription(onDevice: false, input: .fullSong))
        XCTAssertTrue(outcome.detail.contains("Demucs"))
    }

    func testServerTranscriptionErrorsAreShown() async throws {
        StubProtocol.handler = { _ in (422, Data(#"{"error":{"code":"no_melody","message":"No clear melody was found in this audio."}}"#.utf8)) }
        let url = try temporaryFile(Data(repeating: 1, count: 100), ext: "m4a")
        do {
            _ = try await client.transcribe(fileURL: url, stem: "auto")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(describeError(error), "Server error 422: No clear melody was found in this audio.")
        }
    }

    func testLinkSuggestionFillsGenerationSettings() async throws {
        let body = #"""
        {"metadata":{"platform":"YouTube","title":"Night Drive","author":"Someone","url":"https://youtu.be/x"},"metadataFound":true,
         "suggestion":{"genre":"indie","mood":"melancholic","style":"emotionalLead","key":{"root":"F#","mode":"minor"},"scale":"dorian",
         "bpm":88,"timeSignature":{"beats":3,"beatUnit":4},"confidence":"medium","reasoning":"Guess from the title."},
         "model":"claude-opus-5-5","note":"Suggested from the link's title and author only."}
        """#
        StubProtocol.handler = { _ in (200, Data(body.utf8)) }
        let info = try await client.linkInfo(url: "https://youtu.be/x", description: "slow")
        let sent = try JSONSerialization.jsonObject(with: XCTUnwrap(StubProtocol.lastBody)) as? [String: String]
        XCTAssertEqual(sent, ["url": "https://youtu.be/x", "description": "slow"])
        XCTAssertEqual(StubProtocol.lastRequest?.url?.path, "/v1/link-info")

        var request = GenerationRequest()
        info.suggestion.apply(to: &request)
        XCTAssertEqual(request.genre, .indie)
        XCTAssertEqual(request.mood, .melancholic)
        XCTAssertEqual(request.style, .emotionalLead)
        XCTAssertEqual(request.key, MusicKey(tonic: 6, mode: .minor))
        XCTAssertEqual(request.scale, .dorian)
        XCTAssertEqual(request.tempo, 88)
        XCTAssertEqual(request.timeSignature, .threeFour)
        XCTAssertNoThrow(try request.validate())
    }

    func testUnknownSuggestionValuesKeepCurrentSettings() throws {
        let json = #"{"genre":"hyperpop","mood":"weird","style":"x","key":{"root":"H","mode":"lydian"},"scale":"bebop","bpm":999,"timeSignature":{"beats":11,"beatUnit":8},"confidence":"low","reasoning":""}"#
        let s = try JSONDecoder().decode(BackendClient.LinkInfo.Suggestion.self, from: Data(json.utf8))
        var request = GenerationRequest()
        let before = request
        s.apply(to: &request)
        XCTAssertEqual(request.genre, before.genre)
        XCTAssertEqual(request.key, before.key)
        XCTAssertEqual(request.tempo, 220)
        XCTAssertEqual(request.timeSignature, before.timeSignature)
        XCTAssertNoThrow(try request.validate())
    }
}
