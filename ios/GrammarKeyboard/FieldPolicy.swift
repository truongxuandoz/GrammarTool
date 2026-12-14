import UIKit

/// Inspects `UITextDocumentProxy` traits (inspired by ptrinh/VietTelex FieldPolicy)
/// so the keyboard automatically disables Vietnamese Telex on passwords/emails/URLs
/// and disables auto-capitalization on Safari address/search bars.
struct FieldPolicy: Equatable {
    let isLiteralField: Bool
    let isAddressOrSearchField: Bool
    let shouldDisableGrammarCheck: Bool

    static let standard = FieldPolicy(
        isLiteralField: false,
        isAddressOrSearchField: false,
        shouldDisableGrammarCheck: false
    )

    init(isLiteralField: Bool, isAddressOrSearchField: Bool, shouldDisableGrammarCheck: Bool) {
        self.isLiteralField = isLiteralField
        self.isAddressOrSearchField = isAddressOrSearchField
        self.shouldDisableGrammarCheck = shouldDisableGrammarCheck
    }

    init(proxy: UITextDocumentProxy) {
        let isSecure = proxy.isSecureTextEntry == true
        let kbType = proxy.keyboardType ?? .default
        let retType = proxy.returnKeyType ?? .default

        var isSensitiveContent = false
        var isLiteralContent = false
        if let ct = proxy.textContentType {
            if ct == .password || ct == .newPassword || ct == .oneTimeCode || ct == .creditCardNumber {
                isSensitiveContent = true
            }
            if ct == .emailAddress || ct == .URL || ct == .username {
                isLiteralContent = true
            }
        }

        let isUrlOrEmailKb = (kbType == .URL || kbType == .emailAddress || kbType == .asciiCapable || kbType == .asciiCapableNumberPad)
        let isSearchKb = (kbType == .webSearch)
        let isSearchReturn = (retType == .go || retType == .search || retType == .google || retType == .yahoo)

        self.isLiteralField = isSecure || isSensitiveContent || isLiteralContent || isUrlOrEmailKb
        self.isAddressOrSearchField = !isSecure && (kbType == .URL || isSearchKb || isSearchReturn)
        self.shouldDisableGrammarCheck = isSecure || isSensitiveContent || isLiteralContent || isUrlOrEmailKb || isSearchKb
    }
}
