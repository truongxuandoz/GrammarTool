import Foundation

/// High-performance, order-independent Vietnamese Telex input engine for iOS Keyboard Extension.
/// Benchmarked against ptrinh/VietTelex TypingMatrixTests:
/// - Order-independent `ươ` propagation (`dduowcj`, `dduwocj`, `dduwojc`, `dduowjc` -> `được`;
///   `truowngf`, `truwongf`, `truwowngf` -> `trường`; open `thuở`, `huơ`, `quở` stay `uơ`)
/// - Dynamic tone re-placement when appending vowels/codas (`toasn` -> `toán`, `hoafng` -> `hoàng`,
///   `casp` -> `cáp`, `bajt` -> `bạt`) and on Backspace (`toán` + ⌫ -> `tóa`)
/// - Full `qu-` / `gi-` onset handling (`quý`, `quýt`, `quỳnh`, `quyển`, `già`, `giữ`, `giếc`, `giường`)
/// - Double-tap undo (`aaa` -> `aa`, `ooo` -> `oo`, `eee` -> `ee`, `ddd` -> `dd`, `ass` -> `as`)
/// - Minimal-diff replacement & Vietnamese syllable validator for English auto-restore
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
    /// Returns minimal `(deleteCount, replacement)` if transformed (including `ươ` propagation or
    /// dynamic tone repositioning when appending a vowel/coda), or `nil` to insert literally.
    static func process(word: String, key: String, modernTone: Bool = false) -> (deleteCount: Int, replacement: String)? {
        guard !word.isEmpty, word.count <= 12, key.count == 1, let keyChar = key.first else {
            return nil
        }

        let lowerKey = Character(keyChar.lowercased())
        let origChars = Array(word)

        // 1. `dd` -> `đ` (and `đ` + `d` -> `dd` undo)
        if lowerKey == "d" {
            if let transformed = handleD(origChars, keyChar: keyChar) {
                let normalized = normalizeWord(transformed, modernTone: modernTone)
                return minimalDiff(original: origChars, updated: normalized)
            }
        }

        // 2. Vowel shape modifiers: `aa` -> `â`, `ee` -> `ê`, `oo` -> `ô`, `w` -> `ă/ơ/ư/ươ`
        if lowerKey == "a" || lowerKey == "e" || lowerKey == "o" || lowerKey == "w" {
            if let transformed = handleVowelShape(origChars, mod: lowerKey, rawKey: keyChar) {
                let normalized = normalizeWord(transformed, modernTone: modernTone)
                return minimalDiff(original: origChars, updated: normalized)
            }
        }

        // 3. Tone marks: `s`, `f`, `r`, `x`, `j`, `z`
        if let tone = toneKeys[lowerKey] {
            if let transformed = handleTone(origChars, tone: tone, rawKey: keyChar, modernTone: modernTone) {
                return minimalDiff(original: origChars, updated: transformed)
            }
        }

        // 4. Regular letter append (vowel or consonant):
        // Check if appending `keyChar` triggers `uơ`/`ưo` -> `ươ` propagation (e.g. `duow`+`c` -> `đươc`,
        // `duwo`+`c` -> `đươc`, `trưo`+`n` -> `trươn`) or dynamic tone repositioning (`toas`+`n` -> `toán`,
        // `hoaf`+`n` -> `hoàn`).
        var appended = origChars
        appended.append(keyChar)
        let normalized = normalizeWord(appended, modernTone: modernTone)
        if normalized != appended {
            return minimalDiff(original: origChars, updated: normalized)
        }

        return nil
    }

    /// Computes minimal edit when Backspace deletes the last character of `word`,
    /// re-positioning any remaining tone onto the new nucleus (e.g. `toán` + ⌫ -> `tóa`).
    /// Returns `nil` if a simple single `deleteBackward()` is already exact.
    static func afterBackspace(word: String, modernTone: Bool = false) -> (deleteCount: Int, replacement: String)? {
        let origChars = Array(word)
        guard origChars.count >= 2 else { return nil }
        let dropped = Array(origChars.dropLast())
        let normalized = repositionToneOnly(dropped, modernTone: modernTone)
        if normalized == dropped { return nil }
        return minimalDiff(original: origChars, updated: normalized)
    }

    /// Pure composition helper (useful for unit tests and TouchTarget scoring).
    static func composeSequence(_ keys: String, modernTone: Bool = false) -> String {
        var word = ""
        for ch in keys {
            let k = String(ch)
            if let res = process(word: word, key: k, modernTone: modernTone) {
                let keep = max(0, word.count - res.deleteCount)
                word = String(word.prefix(keep)) + res.replacement
            } else {
                word.append(ch)
            }
        }
        return word
    }

    // MARK: - Normalization (`ươ` propagation + dynamic tone repositioning)

    private static func normalizeWord(_ chars: [Character], modernTone: Bool) -> [Character] {
        var out = propagateUow(chars)
        out = repositionToneOnly(out, modernTone: modernTone)
        return out
    }

    /// Propagates `uơ` / `ưo` / `ưô` -> `ươ` when closed by a final consonant or offglide
    /// (excluding `qu-` onset so `quở` stays `quở`).
    private static func propagateUow(_ chars: [Character]) -> [Character] {
        var out = chars
        guard out.count >= 3 else { return out }
        for i in 1..<(out.count - 1) {
            // Skip `u` that belongs to `qu-` onset
            if i >= 2 && out[i - 2].lowercased() == "q" { continue }
            guard let prev = decompose(out[i - 1]), let curr = decompose(out[i]) else { continue }
            let nextLower = out[i + 1].lowercased()
            // Valid closers after `ươ`: `c, m, n, p, t, i, u`
            guard "cmnptiu".contains(nextLower) else { continue }

            if (prev.base == "u" && curr.base == "ơ") || (prev.base == "ư" && (curr.base == "o" || curr.base == "ô")) {
                let carriedTone = (curr.tone != .none) ? curr.tone : prev.tone
                out[i - 1] = compose(base: "ư", tone: .none, isUpper: prev.isUpper)
                out[i] = compose(base: "ơ", tone: carriedTone, isUpper: curr.isUpper)
                return out
            }
        }
        return out
    }

    /// If any vowel in `chars` carries a tone, moves it to the canonical Vietnamese nucleus vowel.
    private static func repositionToneOnly(_ chars: [Character], modernTone: Bool) -> [Character] {
        var out = chars
        let allVowels = extractAllVowels(out)
        guard let existingTone = allVowels.first(where: { $0.tone != .none })?.tone else {
            return out
        }

        for v in allVowels {
            out[v.idx] = compose(base: v.base, tone: .none, isUpper: v.isUpper)
        }
        let nucleus = extractNucleusVowels(out)
        guard !nucleus.isEmpty else { return out }
        let targetIdx = selectToneVowelIndex(chars: out, vowels: nucleus, modernTone: modernTone)
        let target = nucleus[targetIdx]
        out[target.idx] = compose(base: target.base, tone: existingTone, isUpper: target.isUpper)
        return out
    }

    private static func extractAllVowels(_ chars: [Character]) -> [(idx: Int, base: Character, tone: Tone, isUpper: Bool)] {
        var vowels: [(idx: Int, base: Character, tone: Tone, isUpper: Bool)] = []
        for (i, c) in chars.enumerated() {
            if let info = decompose(c) {
                vowels.append((i, info.base, info.tone, info.isUpper))
            }
        }
        return vowels
    }

    /// Extracts vowel slots belonging to the nucleus (excluding glide `u` in `qu-` and `i` in `gi-` when followed by another vowel).
    private static func extractNucleusVowels(_ chars: [Character]) -> [(idx: Int, base: Character, tone: Tone, isUpper: Bool)] {
        var vowels = extractAllVowels(chars)
        if vowels.count >= 2 {
            let first = vowels[0]
            if first.idx >= 1 {
                let prevLower = chars[first.idx - 1].lowercased()
                if (prevLower == "q" && first.base == "u") || (prevLower == "g" && first.base == "i") {
                    vowels.removeFirst()
                }
            }
        }
        return vowels
    }

    // MARK: - Minimal Prefix Diff (Speed Optimization)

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
        for i in stride(from: out.count - 1, through: 0, by: -1) {
            if out[i] == "d" {
                out[i] = "đ"
                return out
            } else if out[i] == "D" {
                out[i] = "Đ"
                return out
            } else if out[i] == "đ" {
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

    // MARK: - Vowel Modifiers (`aa`, `ee`, `oo`, `w`, `uo` -> `uơ` / `ươ`)

    private static func handleVowelShape(_ chars: [Character], mod: Character, rawKey: Character) -> [Character]? {
        var out = chars

        if mod == "w" {
            for i in stride(from: out.count - 1, through: 1, by: -1) {
                guard let prev = decompose(out[i - 1]), let curr = decompose(out[i]) else { continue }
                let isQu = (i >= 2 && out[i - 2].lowercased() == "q")

                // Case 1: `uo` / `uô` + `w`
                if !isQu && prev.base == "u" && (curr.base == "o" || curr.base == "ô") {
                    let carriedTone = (curr.tone != .none) ? curr.tone : prev.tone
                    let hasCloser = (i < out.count - 1)
                    // Open syllable (`thuow`, `huow`) stays `uơ`; closed (`duoc`+`w`, `truong`+`w`) becomes `ươ`
                    out[i - 1] = compose(base: hasCloser ? "ư" : "u", tone: .none, isUpper: prev.isUpper)
                    out[i] = compose(base: "ơ", tone: carriedTone, isUpper: curr.isUpper)
                    return out
                }
                // Case 2: `ưo` / `ưô` + `w` -> `ươ` (handles `truwowngf`, `nuwowcs`, `nguwowif`)
                if prev.base == "ư" && (curr.base == "o" || curr.base == "ô") {
                    let carriedTone = (curr.tone != .none) ? curr.tone : prev.tone
                    out[i - 1] = compose(base: "ư", tone: .none, isUpper: prev.isUpper)
                    out[i] = compose(base: "ơ", tone: carriedTone, isUpper: curr.isUpper)
                    return out
                }
                // Case 3: Undo `ươ` + `w` -> `uow`
                if prev.base == "ư" && curr.base == "ơ" {
                    let carriedTone = (curr.tone != .none) ? curr.tone : prev.tone
                    out[i - 1] = compose(base: "u", tone: .none, isUpper: prev.isUpper)
                    out[i] = compose(base: "o", tone: carriedTone, isUpper: curr.isUpper)
                    out.append(rawKey)
                    return out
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

        if let fRules = forwardRules[mod], let uRules = undoRules[mod] {
            for i in stride(from: out.count - 1, through: 0, by: -1) {
                guard let info = decompose(out[i]) else { continue }
                // Don't horn the `u` inside `qu-` when another vowel exists or `q` precedes it
                if mod == "w" && info.base == "u" && i >= 1 && out[i - 1].lowercased() == "q" {
                    continue
                }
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

    private static func handleTone(_ chars: [Character], tone: Tone, rawKey: Character, modernTone: Bool) -> [Character]? {
        var out = chars
        let allVowels = extractAllVowels(out)
        guard !allVowels.isEmpty else { return nil }

        let existingTone = allVowels.first(where: { $0.tone != .none })?.tone ?? .none

        for v in allVowels {
            out[v.idx] = compose(base: v.base, tone: .none, isUpper: v.isUpper)
        }

        if tone == .none {
            return existingTone != .none ? out : nil
        }

        if existingTone == tone {
            out.append(rawKey)
            return out
        }

        let nucleus = extractNucleusVowels(out)
        guard !nucleus.isEmpty else { return nil }
        let targetIdx = selectToneVowelIndex(chars: out, vowels: nucleus, modernTone: modernTone)
        let target = nucleus[targetIdx]
        out[target.idx] = compose(base: target.base, tone: tone, isUpper: target.isUpper)
        return out
    }

    private static func selectToneVowelIndex(
        chars: [Character],
        vowels: [(idx: Int, base: Character, tone: Tone, isUpper: Bool)],
        modernTone: Bool
    ) -> Int {
        if vowels.count == 1 { return 0 }

        // 1. Prefer vowels with hat/horn (`ê`, `ơ`, `ô`, `â`, `ă`, `ư`).
        // For `ươ`, put tone on `ơ` (the last special vowel).
        // Special case: `ưa` (`chưa`, `mưa`, `nữa`, `bữa`) has `ư` (special) + `a` -> `ư` wins naturally!
        let specialBases: Set<Character> = ["ê", "ơ", "ô", "â", "ă", "ư"]
        if let lastSpecial = vowels.lastIndex(where: { specialBases.contains($0.base) }) {
            return lastSpecial
        }

        // 2. Three vowels (e.g. `oai`, `uya`, `ieu`, `uoi`) -> middle vowel
        if vowels.count >= 3 {
            return 1
        }

        // 3. Two vowels without hat/horn:
        let v0 = vowels[0].base
        let v1 = vowels[1].base
        let hasFinalConsonant = vowels[1].idx < chars.count - 1

        // Closed syllable (`toán`, `hoàng`, `huýt`, `tuýt`) -> always 2nd vowel
        if hasFinalConsonant {
            return 1
        }

        // Open `oa`, `oe`, `uy`:
        // - Old-style (default, matches VietTelex TypingMatrixTests.realWords): 1st vowel (`hóa`, `hòa`, `khỏe`, `hòe`, `thúy`, `thủy`)
        // - Modern style: 2nd vowel (`hoá`, `hoà`, `khoẻ`, `hoè`, `thuý`, `thuỷ`)
        if (v0 == "o" && (v1 == "a" || v1 == "e")) || (v0 == "u" && v1 == "y") {
            return modernTone ? 1 : 0
        }

        // Falling diphthongs (`ai`, `ao`, `au`, `ay`, `oi`, `ui`, `ia`, `ua`) -> 1st vowel
        return 0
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
    static func isValidVietnameseSyllablePrefix(_ word: String) -> Bool {
        guard !word.isEmpty else { return true }
        let chars = Array(word.lowercased())
        var idx = 0

        // 1. Parse onset (leading consonants; `qu` consumes `u` as part of onset; `gi` consumes `i` if followed by another vowel)
        var onset = ""
        while idx < chars.count && decompose(chars[idx]) == nil {
            onset.append(chars[idx])
            idx += 1
        }
        if onset == "q" && idx < chars.count && chars[idx] == "u" {
            onset = "qu"
            idx += 1
        } else if onset == "g" && idx < chars.count && chars[idx] == "i" {
            if idx + 1 < chars.count && decompose(chars[idx + 1]) != nil {
                onset = "gi"
                idx += 1
            }
        }
        guard validOnsets.contains(onset) else { return false }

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
