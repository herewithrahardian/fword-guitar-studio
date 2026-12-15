import FWordCore
import XCTest
@testable import FWord

/// Intercepts URLSession traffic so the backend client can be tested without a server.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody: Data?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        StubProtocol.lastRequest = request
        StubProtocol.lastBody = request.httpBody ?? request.httpBodyStream.map { stream in
            stream.open(); defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            return data
        }
        do {
            guard let handler = StubProtocol.handler else { throw URLError(.cannotConnectToHost) }
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class BackendClientTests: XCTestCase {
    private var client: BackendClient!

    override func setUp() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        client = BackendClient(baseURL: URL(string: "https://fword.test")!, accessToken: "secret-token", session: URLSession(configuration: config))
        StubProtocol.handler = nil
    }

    /// A valid response built from a locally generated song (so it is playable and in key).
    private func validResponseData(for request: GenerationRequest) throws -> Data {
        let composition = try LocalMelodyGenerator().generate(request).composition
        let song = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AIContract.song(from: composition)))
        return try JSONSerialization.data(withJSONObject: ["song": song, "model": "claude-opus-5-5", "contractVersion": AIContract.version])
    }

    func testSendsContractRequestWithBearerToken() async throws {
        var request = GenerationRequest()
        request.seed = 7
        let data = try validResponseData(for: request)
        StubProtocol.handler = { _ in (200, data) }

        let response = try await client.generate(request)
        XCTAssertEqual(response.model, "claude-opus-5-5")
        let sent = try XCTUnwrap(StubProtocol.lastRequest)
        XCTAssertEqual(sent.url?.path, "/v1/generate")
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Authorization"), "Bearer secret-token")
        let body = try JSONDecoder().decode(AIContract.Request.self, from: XCTUnwrap(StubProtocol.lastBody))
        XCTAssertEqual(body, AIContract.Request(request))
        // The app never sends an Anthropic API key: only the user's own server token.
        XCTAssertNil(sent.value(forHTTPHeaderField: "x-api-key"))
    }

    func testCloudResultIsLabelledAsCloudAI() async throws {
        var request = GenerationRequest()
        request.seed = 11
        let data = try validResponseData(for: request)
        StubProtocol.handler = { _ in (200, data) }

        let outcome = try await GeneratorService().generate(request, mode: .cloud(client))
        XCTAssertNil(outcome.localReason)
        XCTAssertTrue(outcome.result.composition.source.isCloudAI)
    }

    func testServerErrorFallsBackToLabelledLocalGenerator() async throws {
        StubProtocol.handler = { _ in (503, Data(#"{"error":{"code":"overloaded","message":"AI busy"}}"#.utf8)) }

        let outcome = try await GeneratorService().generate(GenerationRequest(), mode: .cloud(client))
        XCTAssertFalse(outcome.result.composition.source.isCloudAI)
        XCTAssertEqual(outcome.result.composition.source.label.contains("Local"), true)
        XCTAssertTrue(outcome.localReason?.contains("AI busy") == true, outcome.localReason ?? "")
    }

    func testOfflineFallsBackToLocalGenerator() async throws {
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        let outcome = try await GeneratorService().generate(GenerationRequest(), mode: .cloud(client))
        XCTAssertFalse(outcome.result.composition.source.isCloudAI)
        XCTAssertNotNil(outcome.localReason)
    }

    func testMalformedSongFallsBackToLocalGenerator() async throws {
        StubProtocol.handler = { _ in (200, Data(#"{"song":{"title":"x"},"model":"m","contractVersion":1}"#.utf8)) }
        let outcome = try await GeneratorService().generate(GenerationRequest(), mode: .cloud(client))
        XCTAssertFalse(outcome.result.composition.source.isCloudAI)
        XCTAssertTrue(outcome.localReason?.contains("Unexpected server response") == true)
    }

    func testHealthCheck() async throws {
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/health")
            return (200, Data(#"{"status":"ok","model":"claude-opus-5-5","contractVersion":1}"#.utf8))
        }
        let health = try await client.health()
        XCTAssertEqual(health.status, "ok")
        XCTAssertEqual(health.contractVersion, 1)
    }
}
