import FWordCore
import Foundation

/// Reads a link's public title and author straight from the platform's oEmbed endpoint, on the
/// phone (no F WORD server needed). Only that small JSON reply is fetched: never the audio or video.
enum LinkLookup {
    struct Outcome: Sendable {
        var source: LinkSource
        var metadata: LinkMetadata?
        /// Why there are no details, in words for the user (nil when metadata was found).
        var noDetails: String?
    }

    static func lookUp(_ source: LinkSource) async -> Outcome {
        guard let endpoint = source.oembedURL else {
            return Outcome(source: source, metadata: nil, noDetails: source.noDetailsReason(offline: false))
        }
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("FWord/1.0 (oEmbed)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, http.statusCode == 200,
               let meta = LinkMetadata.parseOEmbed(data, source: source) {
                return Outcome(source: source, metadata: meta, noDetails: nil)
            }
            return Outcome(source: source, metadata: nil, noDetails: source.noDetailsReason(offline: false))
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                                              .cannotConnectToHost, .timedOut, .dataNotAllowed].contains(error.code) {
            return Outcome(source: source, metadata: nil, noDetails: source.noDetailsReason(offline: true))
        } catch {
            return Outcome(source: source, metadata: nil, noDetails: source.noDetailsReason(offline: false))
        }
    }
}
