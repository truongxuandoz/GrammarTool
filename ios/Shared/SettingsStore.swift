import Foundation
import Security

/// Shared settings between the main iOS app and the Keyboard Extension.
public final class SettingsStore {
    public static let shared = SettingsStore()
    public static let appGroupId = "group.com.grammartool.ios"
    public static let syncPrefix = "GT_SYNC_V1:"

    private static let keychainService = "com.grammartool.settings.v1"
    private static let keychainAccount = "snapshot"

    public struct SettingsSnapshot: Codable {
        public let baseUrl: String
        public let model: String
        public let apiKey: String
        public let targetLang: String
        public let autoCheckEnabled: Bool
        public let hapticEnabled: Bool
        public let autoCapEnabled: Bool
        public let doubleSpacePeriod: Bool
        public let defaultInputLang: String
        public let keyboardSize: String
        public let shortcutsEnabled: Bool
        public let textShortcuts: [String: String]
        public let ignoredWords: [String]
        public let updatedAt: TimeInterval
    }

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
        static let shortcutsEnabled = "kb_shortcuts_enabled"
        static let textShortcuts = "kb_text_shortcuts"
        static let ignoredWords = "kb_ignored_words"
        static let recentEmojis = "kb_recent_emojis"
        static let fixesCount = "stats_fixes_count"
        static let updatedAt = "sync_updated_at"
    }

    private let defaults: UserDefaults
    public let isAppGroupAvailable: Bool
    public let sharedKeychainGroup: String?
    public private(set) var isSharedKeychainAvailable: Bool = false

    private init() {
        let hasGroupContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupId) != nil
        if hasGroupContainer, let groupDefaults = UserDefaults(suiteName: Self.appGroupId) {
            self.defaults = groupDefaults
            self.isAppGroupAvailable = true
        } else {
            self.defaults = UserDefaults.standard
            self.isAppGroupAvailable = false
        }
        self.sharedKeychainGroup = Self.detectTeamAccessGroup()
        self.isSharedKeychainAvailable = Self.verifySharedKeychainAccess(group: self.sharedKeychainGroup)
    }

    private static func detectTeamAccessGroup() -> String? {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.grammartool.team.probe",
            kSecAttrAccount as String: "id"
        ]
        var fetchQuery = baseQuery
        fetchQuery[kSecReturnAttributes as String] = true
        fetchQuery[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        var status = SecItemCopyMatching(fetchQuery as CFDictionary, &result)
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = Data("1".utf8)
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            addQuery[kSecReturnAttributes as String] = true
            status = SecItemAdd(addQuery as CFDictionary, &result)
        }
        guard status == errSecSuccess,
              let dict = result as? [String: Any],
              let defaultGroup = dict[kSecAttrAccessGroup as String] as? String,
              let dotIdx = defaultGroup.firstIndex(of: ".") else {
            return nil
        }
        let teamPrefix = String(defaultGroup[..<dotIdx])
        guard !teamPrefix.isEmpty else { return nil }
        return "\(teamPrefix).com.grammartool.shared"
    }

    private static func verifySharedKeychainAccess(group: String?) -> Bool {
        guard let group else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.grammartool.team.probe.shared",
            kSecAttrAccount as String: "ok",
            kSecAttrAccessGroup as String: group
        ]
        var check = query
        check[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(check as CFDictionary, nil)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = Data("1".utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            return addStatus == errSecSuccess || addStatus == errSecDuplicateItem
        }
        return false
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

    public var shortcutsEnabled: Bool {
        get { defaults.object(forKey: Keys.shortcutsEnabled) == nil ? true : defaults.bool(forKey: Keys.shortcutsEnabled) }
        set { defaults.set(newValue, forKey: Keys.shortcutsEnabled) }
    }

    public static let defaultShortcuts: [String: String] = [
        "ko": "không",
        "dc": "được",
        "đc": "được",
        "mn": "mọi người",
        "ntn": "như thế nào",
        "bt": "bình thường",
        "sp": "sản phẩm",
        "omw": "On my way!",
        "ty": "Thank you!"
    ]

    public var textShortcuts: [String: String] {
        get {
            if let dict = defaults.dictionary(forKey: Keys.textShortcuts) as? [String: String] {
                return dict
            }
            return Self.defaultShortcuts
        }
        set {
            defaults.set(newValue, forKey: Keys.textShortcuts)
        }
    }

    public func addShortcut(key: String, value: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !v.isEmpty else { return }
        var map = textShortcuts
        map[k] = v
        textShortcuts = map
        pushToKeychain()
    }

    public func removeShortcut(key: String) {
        var map = textShortcuts
        map.removeValue(forKey: key.lowercased())
        textShortcuts = map
        pushToKeychain()
    }

    public func expandShortcut(_ word: String) -> String? {
        guard shortcutsEnabled, !word.isEmpty else { return nil }
        let lower = word.lowercased()
        guard let target = textShortcuts[lower] else { return nil }
        if word.count > 1 && word == word.uppercased() {
            return target.uppercased()
        }
        if let first = word.first, first.isUppercase, let tFirst = target.first {
            return String(tFirst).uppercased() + target.dropFirst()
        }
        return target
    }

    public var ignoredWords: [String] {
        get { defaults.stringArray(forKey: Keys.ignoredWords) ?? [] }
        set { defaults.set(newValue, forKey: Keys.ignoredWords) }
    }

    public var recentEmojis: [String] {
        get { defaults.stringArray(forKey: Keys.recentEmojis) ?? ["😂", "❤️", "👍", "🙏", "🔥", "😊", "😭", "🥰", "😍", "✨", "🎉", "👌"] }
        set { defaults.set(newValue, forKey: Keys.recentEmojis) }
    }

    public func recordRecentEmoji(_ emoji: String) {
        var list = recentEmojis.filter { $0 != emoji }
        list.insert(emoji, at: 0)
        if list.count > 32 {
            list = Array(list.prefix(32))
        }
        recentEmojis = list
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
        pushToKeychain()
    }

    public func removeIgnored(_ word: String) {
        ignoredWords = ignoredWords.filter { $0.lowercased() != word.lowercased() }
        pushToKeychain()
    }

    // MARK: - Cross-Process Sync (Keychain + 1-Tap Clipboard Fallback for KSign/Sideload)

    public func currentSnapshot() -> SettingsSnapshot {
        SettingsSnapshot(
            baseUrl: baseUrl,
            model: model,
            apiKey: apiKey,
            targetLang: targetLang,
            autoCheckEnabled: autoCheckEnabled,
            hapticEnabled: hapticEnabled,
            autoCapEnabled: autoCapEnabled,
            doubleSpacePeriod: doubleSpacePeriod,
            defaultInputLang: defaultInputLang,
            keyboardSize: keyboardSize,
            shortcutsEnabled: shortcutsEnabled,
            textShortcuts: textShortcuts,
            ignoredWords: ignoredWords,
            updatedAt: Date().timeIntervalSince1970
        )
    }

    private func applySnapshot(_ snap: SettingsSnapshot) {
        if !snap.baseUrl.isEmpty { baseUrl = snap.baseUrl }
        if !snap.model.isEmpty { model = snap.model }
        if !snap.apiKey.isEmpty { apiKey = snap.apiKey }
        targetLang = snap.targetLang
        autoCheckEnabled = snap.autoCheckEnabled
        hapticEnabled = snap.hapticEnabled
        autoCapEnabled = snap.autoCapEnabled
        doubleSpacePeriod = snap.doubleSpacePeriod
        defaultInputLang = snap.defaultInputLang
        keyboardSize = snap.keyboardSize
        shortcutsEnabled = snap.shortcutsEnabled
        textShortcuts = snap.textShortcuts
        ignoredWords = snap.ignoredWords
        defaults.set(snap.updatedAt, forKey: Keys.updatedAt)
        defaults.synchronize()
    }

    /// Saves a snapshot into the shared Team-ID Keychain (works automatically on KSign wildcard certs).
    public func pushToKeychain() {
        let snap = currentSnapshot()
        defaults.set(snap.updatedAt, forKey: Keys.updatedAt)
        defaults.synchronize()
        guard let data = try? JSONEncoder().encode(snap) else { return }

        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount
        ]
        if let sharedGroup = sharedKeychainGroup {
            query[kSecAttrAccessGroup as String] = sharedGroup
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                isSharedKeychainAvailable = (sharedKeychainGroup != nil)
            }
        } else if status == errSecSuccess {
            isSharedKeychainAvailable = (sharedKeychainGroup != nil)
        }
    }

    /// Pulls newer settings from Keychain if available (returns true if updated).
    @discardableResult
    public func pullFromKeychainIfNewer() -> Bool {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if let sharedGroup = sharedKeychainGroup {
            query[kSecAttrAccessGroup as String] = sharedGroup
        }
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let snap = try? JSONDecoder().decode(SettingsSnapshot.self, from: data) else {
            return false
        }
        let localTs = defaults.double(forKey: Keys.updatedAt)
        if snap.updatedAt > localTs + 0.01 {
            applySnapshot(snap)
            return true
        }
        return false
    }

    /// Encodes all settings into a compact clipboard string for 1-tap KSign sync.
    public func exportSyncPayload() -> String {
        pushToKeychain()
        let snap = currentSnapshot()
        guard let data = try? JSONEncoder().encode(snap) else { return "" }
        return Self.syncPrefix + data.base64EncodedString()
    }

    /// Imports settings from a clipboard payload produced by `exportSyncPayload()`.
    @discardableResult
    public func importSyncPayload(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(Self.syncPrefix) else { return false }
        let b64 = String(trimmed.dropFirst(Self.syncPrefix.count))
        guard let data = Data(base64Encoded: b64),
              let snap = try? JSONDecoder().decode(SettingsSnapshot.self, from: data) else {
            return false
        }
        applySnapshot(snap)
        return true
    }
}
