import Foundation

/// Shared settings between the main iOS app and the Keyboard Extension.
public final class SettingsStore {
    public static let shared = SettingsStore()
    public static let appGroupId = "group.com.grammartool.ios"

    private enum Keys {
        static let baseUrl = "hermes_base_url"
        static let model = "hermes_model"
        static let apiKey = "hermes_api_key"
        static let targetLang = "target_lang"
        static let autoCheck = "auto_check_enabled"
        static let hapticEnabled = "kb_haptic_enabled"
        static let autoCapEnabled = "kb_auto_cap_enabled"
        static let doubleSpacePeriod = "kb_double_space_period"
        static let defaultInputLang = "kb_default_input_lang"
        static let keyboardSize = "kb_size_preset"
        static let ignoredWords = "kb_ignored_words"
        static let fixesCount = "stats_fixes_count"
    }

    private let defaults: UserDefaults
    public let isAppGroupAvailable: Bool

    private init() {
        let hasGroupContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupId) != nil
        if hasGroupContainer, let groupDefaults = UserDefaults(suiteName: Self.appGroupId) {
            self.defaults = groupDefaults
            self.isAppGroupAvailable = true
        } else {
            self.defaults = UserDefaults.standard
            self.isAppGroupAvailable = false
        }
    }

    public func syncNow() {
        defaults.synchronize()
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
        get { defaults.object(forKey: Keys.autoCheck) == nil ? true : defaults.bool(forKey: Keys.autoCheck) }
        set { defaults.set(newValue, forKey: Keys.autoCheck) }
    }

    public var hapticEnabled: Bool {
        get { defaults.object(forKey: Keys.hapticEnabled) == nil ? true : defaults.bool(forKey: Keys.hapticEnabled) }
        set { defaults.set(newValue, forKey: Keys.hapticEnabled) }
    }

    public var autoCapEnabled: Bool {
        get { defaults.object(forKey: Keys.autoCapEnabled) == nil ? true : defaults.bool(forKey: Keys.autoCapEnabled) }
        set { defaults.set(newValue, forKey: Keys.autoCapEnabled) }
    }

    public var doubleSpacePeriod: Bool {
        get { defaults.object(forKey: Keys.doubleSpacePeriod) == nil ? true : defaults.bool(forKey: Keys.doubleSpacePeriod) }
        set { defaults.set(newValue, forKey: Keys.doubleSpacePeriod) }
    }

    /// `"EN"` or `"VI"`
    public var defaultInputLang: String {
        get { defaults.string(forKey: Keys.defaultInputLang) ?? "EN" }
        set { defaults.set(newValue, forKey: Keys.defaultInputLang) }
    }

    /// `"compact"`, `"standard"`, or `"large"`
    public var keyboardSize: String {
        get { defaults.string(forKey: Keys.keyboardSize) ?? "standard" }
        set { defaults.set(newValue, forKey: Keys.keyboardSize) }
    }

    public var ignoredWords: [String] {
        get { defaults.stringArray(forKey: Keys.ignoredWords) ?? [] }
        set { defaults.set(newValue, forKey: Keys.ignoredWords) }
    }

    public var fixesCount: Int {
        get { defaults.integer(forKey: Keys.fixesCount) }
        set { defaults.set(newValue, forKey: Keys.fixesCount) }
    }

    public func isIgnored(_ word: String) -> Bool {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ignoredWords.contains(where: { $0.lowercased() == key })
    }

    public func addIgnored(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isIgnored(trimmed) else { return }
        var list = ignoredWords
        list.insert(trimmed, at: 0)
        ignoredWords = list
    }

    public func removeIgnored(_ word: String) {
        ignoredWords = ignoredWords.filter { $0.lowercased() != word.lowercased() }
    }
}
