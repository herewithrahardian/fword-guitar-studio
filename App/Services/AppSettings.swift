import Foundation
import FWordCore
import Observation
import Security

/// User preferences, stored in UserDefaults. The optional server access token is stored in the
/// Keychain. The app never stores an AI provider API key: that key lives only on the backend.
@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var backendURL: String { backendURLValue }
    private var backendURLValue: String

    private(set) var useCloudAI: Bool
    private(set) var defaultVoice: GuitarVoice
    /// Playback uses the sound of the song's guitar type (Overdrive Electric → overdrive, …).
    private(set) var voiceFollowsGuitar: Bool
    private(set) var countInBars: Int
    private(set) var metronomeVolume: Double
    private(set) var autoScroll: Bool
    private(set) var scoreZoom: Double

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        backendURLValue = defaults.string(forKey: "backendURL") ?? ""
        useCloudAI = defaults.object(forKey: "useCloudAI") as? Bool ?? true
        defaultVoice = GuitarVoice(rawValue: defaults.string(forKey: "defaultVoice") ?? "") ?? .clean
        voiceFollowsGuitar = defaults.object(forKey: "voiceFollowsGuitar") as? Bool ?? true
        countInBars = defaults.object(forKey: "countInBars") as? Int ?? 1
        metronomeVolume = defaults.object(forKey: "metronomeVolume") as? Double ?? 0.6
        autoScroll = defaults.object(forKey: "autoScroll") as? Bool ?? true
        scoreZoom = defaults.object(forKey: "scoreZoom") as? Double ?? 1.0
    }

    func setBackendURL(_ v: String) {
        backendURLValue = v.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(backendURLValue, forKey: "backendURL")
    }
    func setUseCloudAI(_ v: Bool) { useCloudAI = v; defaults.set(v, forKey: "useCloudAI") }
    func setDefaultVoice(_ v: GuitarVoice) { defaultVoice = v; defaults.set(v.rawValue, forKey: "defaultVoice") }
    func setVoiceFollowsGuitar(_ v: Bool) { voiceFollowsGuitar = v; defaults.set(v, forKey: "voiceFollowsGuitar") }
    func setCountInBars(_ v: Int) { countInBars = v; defaults.set(v, forKey: "countInBars") }
    func setMetronomeVolume(_ v: Double) { metronomeVolume = v; defaults.set(v, forKey: "metronomeVolume") }
    func setAutoScroll(_ v: Bool) { autoScroll = v; defaults.set(v, forKey: "autoScroll") }
    func setScoreZoom(_ v: Double) { scoreZoom = min(1.5, max(0.75, v)); defaults.set(scoreZoom, forKey: "scoreZoom") }

    /// A usable https URL (or http for local development servers), or nil.
    var backendBaseURL: URL? {
        guard !backendURLValue.isEmpty, let url = URL(string: backendURLValue),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return url
    }

    var accessToken: String? {
        get { Keychain.read(account: "serverAccessToken") }
        set {
            if let newValue, !newValue.isEmpty { Keychain.save(newValue, account: "serverAccessToken") } else { Keychain.delete(account: "serverAccessToken") }
        }
    }
}

/// Minimal Keychain wrapper for one generic password item.
enum Keychain {
    static let service = "app.fword.server"

    static func save(_ value: String, account: String) {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(value.utf8)
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
