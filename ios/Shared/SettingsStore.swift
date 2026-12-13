import Foundation

/// Shared settings between the main iOS app and the Keyboard Extension.
/// Uses App Group UserDefaults when signed with an App Group entitlement,
/// falling back cleanly to standard UserDefaults for unsigned/sideloaded builds.
public final class SettingsStore {
    public static let shared = SettingsStore()
    public static let appGroupId = "group.com.grammartool.ios"

    private enum Keys {
        static let baseUrl = "hermes_base_url"
        static let model = "hermes_model"
        static let apiKey = "hermes_api_key"
        static let targetLang = "target_lang"
        static let autoCheck = "auto_check_enabled"
    }

    private let defaults: UserDefaults

    private init() {
        if let groupDefaults = UserDefaults(suiteName: Self.appGroupId) {
            self.defaults = groupDefaults
        } else {
            self.defaults = UserDefaults.standard
        }
    }

    public var baseUrl: String {
        get {
            let saved = defaults.string(forKey: Keys.baseUrl)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let saved, !saved.isEmpty { return saved }
            return "https://api.hermesgate.app/v1"
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.baseUrl)
        }
    }

    public var model: String {
        get {
            let saved = defaults.string(forKey: Keys.model)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let saved, !saved.isEmpty { return saved }
            return "minimax-m3.1-flash"
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.model)
        }
    }

    public var apiKey: String {
        get {
            let saved = defaults.string(forKey: Keys.apiKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let saved, !saved.isEmpty { return saved }
            if let plistKey = Bundle.main.object(forInfoDictionaryKey: "HERMES_API_KEY") as? String,
               !plistKey.isEmpty,
               !plistKey.hasPrefix("$(") {
                return plistKey
            }
            return ""
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.apiKey)
        }
    }

    public var targetLang: String {
        get { defaults.string(forKey: Keys.targetLang) ?? "en-US" }
        set { defaults.set(newValue, forKey: Keys.targetLang) }
    }

    public var autoCheckEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.autoCheck) == nil { return true }
            return defaults.bool(forKey: Keys.autoCheck)
        }
        set { defaults.set(newValue, forKey: Keys.autoCheck) }
    }
}
