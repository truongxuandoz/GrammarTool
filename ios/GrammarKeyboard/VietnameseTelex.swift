import Foundation

/// Lightweight, standard Vietnamese Telex input engine for iOS Keyboard Extension.
/// Supports `aa/aw/ee/oo/ow/uw/dd` and tone marks `s/f/r/x/j/z` with proper vowel placement.
final class VietnameseTelex {
    enum Tone: Int {
        case none = 0, sac = 1, huyen = 2, hoi = 3, nga = 4, nang = 5
    }

    // Vowel table: base -> [none, sac, huyen, hoi, nga, nang]
    private static let vowelTable: [Character: [Character]] = [
        "a": ["a", "á", "à", "ả", "ã", "ạ"],
        "ă": ["ă", "ắ", "ằ", "ẳ", "ẵ", "ặ"],
        "â": ["â", "ấ", "ầ", "ẩ", "ẫ", "ậ"],
        "e": ["e", "é", "è", "ẻ", "ẽ", "ẹ"],
        "ê": ["ê", "ế", "ề", "ể", "ễ", "ệ"],
        "i": ["i", "í", "ì", "ỉ", "ĩ", "ị"],
        "o": ["o", "ó", "ò", "ỏ", "õ", "ọ"],
        "ô": ["ô", "ố", "ồ", "ổ", "ỗ", "ộ"],
        "ơ": ["ơ", "ớ", "ờ", "ở", "ỡ", "ợ"],
        "u": ["u", "ú", "ù", "ủ", "ũ", "ụ"],
        "ư": ["ư", "ứ", "ừ", "ử", "ữ", "ự"],
        "y": ["y", "ý", "ỳ", "ỷ", "ỹ", "ỵ"],
    ]

    /// Attempts to apply a Telex keystroke `inputChar` to the current word `word`.
    /// Returns `(deleteCount, replacement)` if the word was transformed, or `nil` to insert literally.
    static func process(word: String, key: String) -> (deleteCount: Int, replacement: String)? {
        guard !word.isEmpty, key.count == 1, let ch = key.first else { return nil }
        let lower = Character(ch.lowercased())

        // 1. `dd` -> `đ` / `Đ`
        if lower == "d" {
            var chars = Array(word)
            for idx in stride(from: chars.count - 1, through: 0, by: -1) {
                if chars[idx] == "d" {
                    chars[idx] = "đ"
                    return (word.count, String(chars))
                } else if chars[idx] == "D" {
                    chars[idx] = "Đ"
                    return (word.count, String(chars))
                }
            }
            return nil
        }

        // 2. Vowel shape modifiers: aa -> â, ee -> ê, oo -> ô, aw -> ă, ow -> ơ, uw -> ư
        if let transformed = applyVowelModifier(word: word, mod: lower) {
            return (word.count, transformed)
        }

        // 3. Tone marks: s, f, r, x, j, z
        let toneMap: [Character: Tone] = [
            "s": .sac, "f": .huyen, "r": .hoi, "x": .nga, "j": .nang, "z": .none
        ]
        if let tone = toneMap[lower] {
            if let transformed = applyTone(word: word, tone: tone) {
                return (word.count, transformed)
            }
        }

        return nil
    }

    private static func decompose(_ c: Character) -> (base: Character, tone: Tone, isUpper: Bool)? {
        let isUpper = c.isUppercase
        let lower = Character(c.lowercased())
        for (base, variants) in vowelTable {
            if let idx = variants.firstIndex(of: lower), let tone = Tone(rawValue: idx) {
                return (base, tone, isUpper)
            }
        }
        return nil
    }

    private static func compose(base: Character, tone: Tone, isUpper: Bool) -> Character {
        guard let variants = vowelTable[base] else { return base }
        let c = variants[tone.rawValue]
        return isUpper ? Character(c.uppercased()) : c
    }

    private static func applyVowelModifier(word: String, mod: Character) -> String? {
        var chars = Array(word)
        let targetMap: [Character: [Character: Character]] = [
            "a": ["a": "â"],
            "e": ["e": "ê"],
            "o": ["o": "ô"],
            "w": ["a": "ă", "o": "ơ", "u": "ư"],
        ]
        guard let rules = targetMap[mod] else { return nil }

        for idx in stride(from: chars.count - 1, through: 0, by: -1) {
            if let info = decompose(chars[idx]), let newBase = rules[info.base] {
                chars[idx] = compose(base: newBase, tone: info.tone, isUpper: info.isUpper)
                return String(chars)
            }
        }
        return nil
    }

    private static func applyTone(word: String, tone: Tone) -> String? {
        var chars = Array(word)
        var vowelIndices: [(idx: Int, base: Character, tone: Tone, isUpper: Bool)] = []

        for (i, c) in chars.enumerated() {
            if let info = decompose(c) {
                vowelIndices.append((i, info.base, info.tone, info.isUpper))
            }
        }
        guard !vowelIndices.isEmpty else { return nil }

        // Clear any existing tone first.
        var hadTone = false
        for v in vowelIndices {
            if v.tone != .none { hadTone = true }
            chars[v.idx] = compose(base: v.base, tone: .none, isUpper: v.isUpper)
        }

        if tone == .none {
            return hadTone ? String(chars) : nil
        }

        // Choose target vowel using standard Vietnamese tone placement rules:
        // Prefer modified vowels (ê, ơ, ô, â, ă, ư), otherwise middle/penultimate vowel.
        let priorityBases: Set<Character> = ["ê", "ơ", "ô", "â", "ă", "ư"]
        let chosen: (idx: Int, base: Character, tone: Tone, isUpper: Bool)
        if let modVowel = vowelIndices.first(where: { priorityBases.contains($0.base) }) {
            chosen = modVowel
        } else if vowelIndices.count >= 2 {
            // If word ends with a consonant after the vowels, put tone on the second vowel; else first.
            let lastVowelIdx = vowelIndices.last!.idx
            let hasFinalConsonant = lastVowelIdx < chars.count - 1
            chosen = hasFinalConsonant ? vowelIndices[vowelIndices.count - 1] : vowelIndices[vowelIndices.count - 2]
        } else {
            chosen = vowelIndices[0]
        }

        // Pressing the same tone key twice cancels the tone (returns literal keystroke).
        if chosen.tone == tone {
            return nil
        }

        chars[chosen.idx] = compose(base: chosen.base, tone: tone, isUpper: chosen.isUpper)
        return String(chars)
    }
}
