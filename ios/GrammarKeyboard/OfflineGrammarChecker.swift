import UIKit

/// Instant (<2ms) 100% offline English spell & grammar checker using Apple's UITextChecker
/// plus curated English grammar rules. Works even without network or Full Access.
final class OfflineGrammarChecker {
    private let textChecker = UITextChecker()

    private let contractions: [String: String] = [
        "dont": "don't",
        "doesnt": "doesn't",
        "didnt": "didn't",
        "cant": "can't",
        "wont": "won't",
        "isnt": "isn't",
        "arent": "aren't",
        "wasnt": "wasn't",
        "werent": "weren't",
        "havent": "haven't",
        "hasnt": "hasn't",
        "hadnt": "hadn't",
        "wouldnt": "wouldn't",
        "couldnt": "couldn't",
        "shouldnt": "shouldn't",
        "im": "I'm",
        "ive": "I've",
        "id": "I'd",
        "ill": "I'll",
        "youre": "you're",
        "theyre": "they're",
        "hes": "he's",
        "shes": "she's",
        "thats": "that's",
        "whats": "what's",
    ]

    private let phraseRules: [(pattern: String, replacement: String, kind: String, message: String)] = [
        ("this are", "this is", "Agreement", "Use 'is' with singular 'this'."),
        ("that are", "that is", "Agreement", "Use 'is' with singular 'that'."),
        ("he are", "he is", "Agreement", "Use 'is' with 'he'."),
        ("she are", "she is", "Agreement", "Use 'is' with 'she'."),
        ("it are", "it is", "Agreement", "Use 'is' with 'it'."),
        ("he were", "he was", "Agreement", "Use 'was' with 'he'."),
        ("she were", "she was", "Agreement", "Use 'was' with 'she'."),
        ("it were", "it was", "Agreement", "Use 'was' with 'it'."),
        ("she don't", "she doesn't", "Agreement", "Use 'doesn't' with 'she'."),
        ("he don't", "he doesn't", "Agreement", "Use 'doesn't' with 'he'."),
        ("it don't", "it doesn't", "Agreement", "Use 'doesn't' with 'it'."),
        ("they is", "they are", "Agreement", "Use 'are' with 'they'."),
        ("we is", "we are", "Agreement", "Use 'are' with 'we'."),
        ("you is", "you are", "Agreement", "Use 'are' with 'you'."),
        ("these is", "these are", "Agreement", "Use 'are' with 'these'."),
        ("those is", "those are", "Agreement", "Use 'are' with 'those'."),
        ("discussed about", "discussed", "Preposition", "'Discuss' does not take 'about'."),
        ("discussing about", "discussing", "Preposition", "'Discuss' does not take 'about'."),
        ("look forward to see", "look forward to seeing", "Grammar", "Use gerund 'seeing' after 'look forward to'."),
        ("looking forward to see", "looking forward to seeing", "Grammar", "Use gerund 'seeing' after 'looking forward to'."),
        ("between you and I", "between you and me", "Pronoun", "Use object pronoun 'me' after 'between'."),
        ("a good advice", "good advice", "Article", "'Advice' is uncountable."),
        ("an university", "a university", "Article", "Use 'a' before consonant sound 'yu'."),
        ("an unique", "a unique", "Article", "Use 'a' before consonant sound 'yu'."),
    ]

    func check(text: String) -> [GrammarSuggestion] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !containsVietnamese(trimmed) else { return [] }

        var results: [GrammarSuggestion] = []
        let lower = trimmed.lowercased()

        // 1. Curated grammar phrase rules
        for rule in phraseRules {
            if let range = lower.range(of: rule.pattern) {
                let original = String(trimmed[range])
                results.append(GrammarSuggestion(
                    original: original,
                    suggestion: matchLeadingCase(rule.replacement, like: original),
                    kind: rule.kind,
                    message: rule.message
                ))
            }
        }

        // 2. Quick contraction & standalone `i` checks
        let words = trimmed.split(whereSeparator: { !$0.isLetter && $0 != "'" })
        for sub in words {
            let word = String(sub)
            let wLower = word.lowercased()
            if word == "i" {
                results.append(GrammarSuggestion(
                    original: "i",
                    suggestion: "I",
                    kind: "Capitalization",
                    message: "Always capitalize pronoun 'I'."
                ))
                continue
            }
            if let fixed = contractions[wLower],
               !results.contains(where: { $0.original.lowercased() == wLower }) {
                results.append(GrammarSuggestion(
                    original: word,
                    suggestion: matchLeadingCase(fixed, like: word),
                    kind: "Spelling",
                    message: "Missing apostrophe in contraction."
                ))
                continue
            }
        }

        // 3. Apple UITextChecker for general English misspellings (e.g. recieve -> receive)
        let nsText = trimmed as NSString
        var offset = 0
        while offset < nsText.length && results.count < 4 {
            let misspelled = textChecker.rangeOfMisspelledWord(
                in: trimmed,
                range: NSRange(location: offset, length: nsText.length - offset),
                startingAt: offset,
                wrap: false,
                language: "en_US"
            )
            if misspelled.location == NSNotFound { break }
            let badWord = nsText.substring(with: misspelled)
            offset = misspelled.location + misspelled.length

            if results.contains(where: { $0.original.lowercased() == badWord.lowercased() }) {
                continue
            }
            if let guesses = textChecker.guesses(forWordRange: misspelled, in: trimmed, language: "en_US"),
               let top = guesses.first {
                results.append(GrammarSuggestion(
                    original: badWord,
                    suggestion: top,
                    kind: "Spelling",
                    message: "Did you mean '\(top)'?"
                ))
            }
        }

        return results
    }

    private func containsVietnamese(_ text: String) -> Bool {
        var count = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x1EA0...0x1EF9).contains(v) || "ăĂđĐơƠưƯâÂêÊôÔ".unicodeScalars.contains(scalar) {
                count += 1
                if count >= 2 { return true }
            }
        }
        return false
    }

    private func matchLeadingCase(_ replacement: String, like original: String) -> String {
        guard let firstOrig = original.first, firstOrig.isUppercase, let firstRepl = replacement.first else {
            return replacement
        }
        return firstRepl.uppercased() + replacement.dropFirst()
    }
}
