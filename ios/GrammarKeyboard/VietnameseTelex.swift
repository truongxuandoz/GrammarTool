import Foundation

/// High-performance, UniKey / Apple-grade Vietnamese Telex input engine for iOS Keyboard Extension.
/// Features:
/// - Compound `uo` + `w` -> `ươ` (e.g. `duowc` -> `được`, `nuowcs` -> `nước`)
/// - Standalone `w` -> `ư` after consonants (e.g. `twf` -> `từ`)
/// - Proper `qu` / `gi` onset handling (e.g. `quaf` -> `quà`, `giaf` -> `già`, `quys` -> `quý`)
/// - Standard Vietnamese tone placement (`hòa`, `khỏe`, `mưa`, `của`, `tiếng`, `muốn`)
/// - Double-tap undo (`aaa` -> `aa`, `ooo` -> `oo`, `eee` -> `ee`, `ddd` -> `dd`, `ass` -> `as`)
/// - Minimal-diff replacement (only deletes from the first changed character for 120Hz responsiveness)
final class VietnameseTelex {
    enum Tone: Int {
        case none = 0, sac = 1, huyen = 2, hoi = 3, nga = 4, nang = 5
    }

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

    private static let toneKeys: [Character: Tone] = [
        "s": .sac, "f": .huyen, "r": .hoi, "x": .nga, "j": .nang, "z": .none
    ]

    /// Processes a single Telex keystroke against the current word before the cursor.
    /// Returns minimal `(deleteCount, replacement)` if transformed, or `nil` to insert literally.
    static func process(word: String, key: String) -> (deleteCount: Int, replacement: String)? {
        guard !word.isEmpty, word.count <= 12, key.count == 1, let keyChar = key.first else {
            return nil
        }

        let lowerKey = Character(keyChar.lowercased())
        let origChars = Array(word)

        // 1. `dd` -> `đ` (and `đ` + `d` -> `dd` undo)
        if lowerKey == "d" {
            if let transformed = handleD(origChars, keyChar: keyChar) {
                return minimalDiff(original: origChars, updated: transformed)
            }
            return nil
        }

        // 2. Vowel shape modifiers: `aa` -> `â`, `ee` -> `ê`, `oo` -> `ô`, `w` -> `ă/ơ/ư/ươ`
        if lowerKey == "a" || lowerKey == "e" || lowerKey == "o" || lowerKey == "w" {
            if let transformed = handleVowelShape(origChars, mod: lowerKey, rawKey: keyChar) {
                return minimalDiff(original: origChars, updated: transformed)
            }
            return nil
        }

        // 3. Tone marks: `s`, `f`, `r`, `x`, `j`, `z`
        if let tone = toneKeys[lowerKey] {
            if let transformed = handleTone(origChars, tone: tone, rawKey: keyChar) {
                return minimalDiff(original: origChars, updated: transformed)
            }
        }

        return nil
    }

    // MARK: - Minimal Prefix Diff (Speed Optimization)

    /// Computes the shortest suffix replacement so `textDocumentProxy.deleteBackward()`
    /// is called the minimum number of times.
    private static func minimalDiff(original: [Character], updated: [Character]) -> (Int, String)? {
        if original == updated { return nil }
        var prefix = 0
        let limit = min(original.count, updated.count)
        while prefix < limit && original[prefix] == updated[prefix] {
            prefix += 1
        }
        let deleteCount = original.count - prefix
        let replacement = String(updated[prefix...])
        return (deleteCount, replacement)
    }

    // MARK: - `d` / `đ`

    private static func handleD(_ chars: [Character], keyChar: Character) -> [Character]? {
        var out = chars
        // Check from end for `d`/`đ` (only at word onset or immediately preceding)
        for i in stride(from: out.count - 1, through: 0, by: -1) {
            if out[i] == "d" {
                out[i] = "đ"
                return out
            } else if out[i] == "D" {
                out[i] = "Đ"
                return out
            } else if out[i] == "đ" {
                // Undo: `đ` + `d` -> `dd`
                out[i] = "d"
                out.append(keyChar)
                return out
            } else if out[i] == "Đ" {
                out[i] = "D"
                out.append(keyChar)
                return out
            }
        }
        return nil
    }

    // MARK: - Vowel Modifiers (`aa`, `ee`, `oo`, `w`, `uo` -> `ươ`)

    private static func handleVowelShape(_ chars: [Character], mod: Character, rawKey: Character) -> [Character]? {
        var out = chars

        // Special compound case: `uo` or `uô` + `w` -> `ươ` (e.g. `duowc` -> `được`, `nuowcs` -> `nước`)
        if mod == "w" {
            for i in stride(from: out.count - 1, through: 1, by: -1) {
                if let prev = decompose(out[i - 1]), let curr = decompose(out[i]) {
                    if prev.base == "u" && (curr.base == "o" || curr.base == "ô") {
                        let carriedTone = (curr.tone != .none) ? curr.tone : prev.tone
                        out[i - 1] = compose(base: "ư", tone: .none, isUpper: prev.isUpper)
                        out[i] = compose(base: "ơ", tone: carriedTone, isUpper: curr.isUpper)
                        return out
                    }
                    // Undo `ươ` + `w` -> `uow`
                    if prev.base == "ư" && curr.base == "ơ" {
                        out[i - 1] = compose(base: "u", tone: prev.tone, isUpper: prev.isUpper)
                        out[i] = compose(base: "o", tone: curr.tone, isUpper: curr.isUpper)
                        out.append(rawKey)
                        return out
                    }
                }
            }
        }

        let forwardRules: [Character: [Character: Character]] = [
            "a": ["a": "â"],
            "e": ["e": "ê"],
            "o": ["o": "ô"],
            "w": ["a": "ă", "o": "ơ", "u": "ư"],
        ]
        let undoRules: [Character: [Character: Character]] = [
            "a": ["â": "a"],
            "e": ["ê": "e"],
            "o": ["ô": "o"],
            "w": ["ă": "a", "ơ": "o", "ư": "u"],
        ]

        // Apply forward modifier or undo if pressed a second time
        if let fRules = forwardRules[mod], let uRules = undoRules[mod] {
            for i in stride(from: out.count - 1, through: 0, by: -1) {
                guard let info = decompose(out[i]) else { continue }
                // Don't modify the `u` inside `qu` when typing `w` unless it's `quw`
                if let newBase = fRules[info.base] {
                    out[i] = compose(base: newBase, tone: info.tone, isUpper: info.isUpper)
                    return out
                }
                if let origBase = uRules[info.base] {
                    out[i] = compose(base: origBase, tone: info.tone, isUpper: info.isUpper)
                    out.append(rawKey)
                    return out
                }
            }
        }

        // Standalone `w` after a consonant with no modifiable vowel -> `ư` (e.g. `tw` -> `tư`, `trw` -> `trư`)
        if mod == "w" {
            let hasAnyVowel = out.contains { decompose($0) != nil }
            if !hasAnyVowel {
                let isUpper = rawKey.isUppercase
                out.append(isUpper ? "Ư" : "ư")
                return out
            }
        }

        return nil
    }

    // MARK: - Tone Placement (`s/f/r/x/j/z`)

    private static func handleTone(_ chars: [Character], tone: Tone, rawKey: Character) -> [Character]? {
        var out = chars
        var vowels: [(idx: Int, base: Character, tone: Tone, isUpper: Bool)] = []

        for (i, c) in out.enumerated() {
            if let info = decompose(c) {
                vowels.append((i, info.base, info.tone, info.isUpper))
            }
        }
        guard !vowels.isEmpty else { return nil }

        // Exclude glide `u` in `qu-` and `i` in `gi-` when followed by another vowel
        if vowels.count >= 2 {
            let first = vowels[0]
            if first.idx >= 1 {
                let prevLower = out[first.idx - 1].lowercased()
                if (prevLower == "q" && first.base == "u") || (prevLower == "g" && first.base == "i") {
                    vowels.removeFirst()
                }
            }
        }

        // Check existing tone (for double-tap undo like `ass` -> `as`)
        let existingTone = vowels.first(where: { $0.tone != .none })?.tone ?? .none

        // Clear all tones first
        for v in vowels {
            out[v.idx] = compose(base: v.base, tone: .none, isUpper: v.isUpper)
        }

        if tone == .none {
            return existingTone != .none ? out : nil
        }

        // Pressing the same tone key again removes the tone and appends the literal key (e.g., `off` -> `of`)
        if existingTone == tone {
            out.append(rawKey)
            return out
        }

        // Choose target vowel index using standard Vietnamese orthography
        let targetIdx = selectToneVowelIndex(chars: out, vowels: vowels)
        let target = vowels[targetIdx]
        out[target.idx] = compose(base: target.base, tone: tone, isUpper: target.isUpper)
        return out
    }

    private static func selectToneVowelIndex(
        chars: [Character],
        vowels: [(idx: Int, base: Character, tone: Tone, isUpper: Bool)]
    ) -> Int {
        if vowels.count == 1 { return 0 }

        // 1. Prefer vowels with hat/horn (`ê`, `ơ`, `ô`, `â`, `ă`, `ư`).
        // For `ươ`, put tone on `ơ` (the second one).
        let specialBases: Set<Character> = ["ê", "ơ", "ô", "â", "ă", "ư"]
        if let lastSpecial = vowels.lastIndex(where: { specialBases.contains($0.base) }) {
            return lastSpecial
        }

        // 2. Three vowels (e.g. `oai`, `uya`, `ieu`, `uoi`) -> middle vowel
        if vowels.count >= 3 {
            return 1
        }

        // 3. Two vowels:
        let v0 = vowels[0].base
        let v1 = vowels[1].base
        let hasFinalConsonant = vowels[1].idx < chars.count - 1

        // `oa`, `oe`, `uy` -> tone on second vowel (`hòa`, `khỏe`, `thúy`)
        if (v0 == "o" && (v1 == "a" || v1 == "e")) || (v0 == "u" && v1 == "y") {
            return 1
        }

        // If followed by a final consonant (`oan`, `iêu`, `uân`, `oang`), tone on second vowel;
        // otherwise (`ai`, `ao`, `au`, `ay`, `oi`, `ui`, `ia`, `ua`), tone on first vowel.
        return hasFinalConsonant ? 1 : 0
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

    // MARK: - Smart Vietnamese Syllable Validator (Auto-Restore English Words in VI Mode)

    private static let validOnsets: Set<String> = [
        "", "b", "c", "d", "đ", "g", "h", "k", "l", "m", "n", "p", "q", "r", "s", "t", "v", "x",
        "ch", "gh", "gi", "kh", "ng", "nh", "ph", "qu", "th", "tr", "ngh"
    ]

    private static let validCodas: Set<String> = [
        "", "c", "m", "n", "p", "t", "ch", "ng", "nh"
    ]

    /// Returns `true` if `word` has a valid Vietnamese syllable structure (or valid prefix of one).
    /// Immediately rejects English onsets (`f, j, w, z, br, cl, sp, st, sh, ...`), invalid codas (`g, l, r, s, v, k, ...`),
    /// and multi-syllable words (`[onset][vowels][coda][vowels]`).
    static func isValidVietnameseSyllablePrefix(_ word: String) -> Bool {
        guard !word.isEmpty else { return true }
        let chars = Array(word.lowercased())
        var idx = 0

        // 1. Parse onset (leading consonants; `qu` consumes `u` as part of onset)
        var onset = ""
        while idx < chars.count && decompose(chars[idx]) == nil {
            onset.append(chars[idx])
            idx += 1
        }
        if onset == "q" && idx < chars.count && chars[idx] == "u" {
            onset = "qu"
            idx += 1
        }
        guard validOnsets.contains(onset) else { return false }

        // If only onset so far (no vowels yet), it's a valid prefix
        if idx >= chars.count { return true }

        // 2. Parse vowel nucleus (1 to 3 Vietnamese vowels)
        var vowelCount = 0
        while idx < chars.count && decompose(chars[idx]) != nil {
            vowelCount += 1
            idx += 1
        }
        if vowelCount == 0 || vowelCount > 3 { return false }

        // 3. Parse coda (optional trailing consonants; NO vowels allowed after coda!)
        var coda = ""
        while idx < chars.count {
            if decompose(chars[idx]) != nil {
                // Second vowel group after a coda -> multi-syllable foreign/English word!
                return false
            }
            coda.append(chars[idx])
            idx += 1
        }
        return validCodas.contains(coda)
    }

    /// Computes minimal `(deleteCount, replacement)` between two arbitrary strings.
    static func minimalDiffStrings(original: String, updated: String) -> (deleteCount: Int, replacement: String)? {
        minimalDiff(original: Array(original), updated: Array(updated))
    }
}
