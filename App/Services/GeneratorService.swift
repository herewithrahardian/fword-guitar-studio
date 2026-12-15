import Foundation
import FWordCore

/// Talks to the F WORD AI backend (see backend/ and docs/BACKEND.md).
struct BackendClient: Sendable {
    var baseURL: URL
    var accessToken: String?
    var session: URLSession = .shared
    // Composing with adaptive thinking (plus a possible repair round) can take a few minutes.
    var timeout: TimeInterval = 300

    struct ServerError: Decodable { struct Body: Decodable { var code: String; var message: String }; var error: Body }

    enum Failure: Error, LocalizedError {
        case http(Int, String)
        case badResponse(String)
        var errorDescription: String? {
            switch self {
            case .http(let code, let message): "Server error \(code): \(message)"
            case .badResponse(let why): "Unexpected server response: \(why)"
            }
        }
    }

    func generate(_ request: GenerationRequest) async throws -> AIContract.Response {
        var req = URLRequest(url: baseURL.appending(path: "v1/generate"), timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("FWord-iOS/1.0", forHTTPHeaderField: "User-Agent")
        if let accessToken, !accessToken.isEmpty { req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONEncoder().encode(AIContract.Request(request))
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw Failure.badResponse("no HTTP response") }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(ServerError.self, from: data))?.error.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw Failure.http(http.statusCode, message)
        }
        do {
            return try JSONDecoder().decode(AIContract.Response.self, from: data)
        } catch {
            throw Failure.badResponse("the song JSON did not match the contract (\(error.localizedDescription))")
        }
    }

    struct Health: Decodable { var status: String; var model: String?; var contractVersion: Int? }

    func health() async throws -> Health {
        var req = URLRequest(url: baseURL.appending(path: "health"), timeoutInterval: 10)
        if let accessToken, !accessToken.isEmpty { req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failure.http((response as? HTTPURLResponse)?.statusCode ?? 0, "health check failed")
        }
        return try JSONDecoder().decode(Health.self, from: data)
    }
}

/// Chooses between the cloud AI and the on-device rule-based generator. The result always
/// says which one produced it, and why the local generator was used if it was a fallback.
struct GeneratorService: Sendable {
    struct Outcome: Sendable {
        var result: GenerationResult
        /// Set when the local generator was used instead of the cloud AI.
        var localReason: String?
    }

    enum Mode: Sendable {
        case cloud(BackendClient)
        case local(reason: String)
    }

    func generate(_ request: GenerationRequest, mode: Mode) async throws -> Outcome {
        try request.validate()
        switch mode {
        case .local(let reason):
            return Outcome(result: try await runLocal(request), localReason: reason)
        case .cloud(let client):
            do {
                let response = try await client.generate(request)
                let result = try AIContract.composition(from: response, request: request)
                return Outcome(result: result, localReason: nil)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let why = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                return Outcome(result: try await runLocal(request), localReason: "Cloud AI unavailable — \(why)")
            }
        }
    }

    private func runLocal(_ request: GenerationRequest) async throws -> GenerationResult {
        try await Task.detached(priority: .userInitiated) {
            try LocalMelodyGenerator().generate(request)
        }.value
    }
}
