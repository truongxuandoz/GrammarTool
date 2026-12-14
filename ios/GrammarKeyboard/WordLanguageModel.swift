import Foundation

/// Statistical English / Vietnamese unigram + context language model for smart single-mode typing.
/// Powered by compact quantized word-frequency statistics compiled from open datasets
/// (FrequencyWords OpenSubtitles 2018 EN + VI). Contains ONLY numeric frequency scores, zero source text.
final class WordLanguageModel {
    static let shared = WordLanguageModel()

    /// Quantized log10 probability scores in [1, 255]: log10(P) = Double(score) / 40.0 - 7.5
    private var enScores: [String: UInt8] = [:]
    private var viScores: [String: UInt8] = [:]
    private var isLoaded = false
    private let lock = NSLock()

    /// Vietnamese measurement / quantity words that strongly signal a Vietnamese unit syllable (`2 lít`, `một tô`).
    private static let viQuantityTriggers: Set<String> = [
        "một", "hai", "ba", "bốn", "năm", "sáu", "bảy", "tám", "chín", "mười",
        "vài", "mấy", "nửa", "chục", "trăm", "nghìn", "ngàn", "triệu", "nhiều", "ít"
    ]

    private static let viUnitSyllables: Set<String> = [
        "lít", "mét", "tấn", "tạ", "cân", "gam", "tô", "bát", "ly", "cốc", "chai", "lon"
    ]

    init(filePath: String? = nil) {
        if let filePath {
            load(fromPath: filePath)
        }
    }

    // MARK: - Lazy Loading

    func ensureLoaded() {
        lock.lock()
        defer { lock.unlock() }
        if isLoaded { return }
        isLoaded = true

        let bundle = Bundle(for: WordLanguageModel.self)
        if let url = bundle.url(forResource: "word_stats", withExtension: "tsv")
            ?? bundle.url(forResource: "word_stats", withExtension: "tsv", subdirectory: "Resources") {
            parseFile(at: url)
        }
    }

    /// Explicit loader for CLI unit tests and benchmarks.
    @discardableResult
    func load(fromPath path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let url = URL(fileURLWithPath: path)
        enScores.removeAll(keepingCapacity: true)
        viScores.removeAll(keepingCapacity: true)
        isLoaded = true
        return parseFile(at: url)
    }

    @discardableResult
    private func parseFile(at url: URL) -> Bool {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return false }
        enScores.reserveCapacity(20_500)
        viScores.reserveCapacity(8_000)

        var section: UInt8 = 0 // 1 = EN, 2 = VI
        content.enumerateLines { line, _ in
            if line == "#E" { section = 1; return }
            if line == "#V" { section = 2; return }
            guard section != 0, let tab = line.firstIndex(of: "\t") else { return }
            let word = String(line[..<tab])
            let scoreStr = line[line.index(after: tab)...]
            guard let score = UInt8(scoreStr) else { return }
            if section == 1 {
                self.enScores[word] = score
            } else {
                self.viScores[word] = score
            }
        }
        return !enScores.isEmpty && !viScores.isEmpty
    }

    // MARK: - Lookup Helpers

    var englishVocabCount: Int {
        ensureLoaded()
        return enScores.count
    }

    var vietnameseVocabCount: Int {
        ensureLoaded()
        return viScores.count
    }

    func englishScore(_ word: String) -> UInt8 {
        ensureLoaded()
        return enScores[word.lowercased()] ?? 0
    }

    func vietnameseScore(_ word: String) -> UInt8 {
        ensureLoaded()
        return viScores[word.lowercased()] ?? 0
    }

    private func logProb(_ score: UInt8) -> Double {
        score == 0 ? -8.0 : (Double(score) / 40.0 - 7.5)
    }

    // MARK: - Smart EN/VI Word-Completion Decision

    /// Decides whether a word typed in Vietnamese Telex mode (`raw` keys -> `telex` syllable)
    /// should be automatically restored to its raw English spelling on Space / punctuation.
    ///
    /// - Parameters:
    ///   - raw: Exact raw key sequence typed by the user (e.g. `"test"`, `"more"`, `"there"`, `"car"`).
    ///   - telex: Resulting Vietnamese Telex string (e.g. `"tét"`, `"mỏe"`, `"thể"`, `"cả"`).
    ///   - precedingContext: Text immediately before the current word (used for sentence-level language prior).
    /// - Returns: `true` if `raw` is statistically much more likely to be English than `telex` is Vietnamese.
    func shouldRestoreEnglish(raw: String, telex: String, precedingContext: String) -> Bool {
        ensureLoaded()
        guard raw != telex, raw.count >= 2 else { return false }

        let rawLower = raw.lowercased()
        let telexLower = telex.precomposedStringWithCanonicalMapping.lowercased()

        let enS = enScores[rawLower] ?? 0
        guard enS > 0 else { return false }

        let viS = viScores[telexLower] ?? 0

        // 1. Telex output is NOT a valid real Vietnamese syllable in our 7.5k inventory
        //    (e.g. `more` -> `mỏe`, `post` -> `pót`, `left` -> `lèt`, `safari` -> `sẩi`, `cursor` -> `củo`)
        //    while `raw` is a genuine English word.
        if viS == 0 {
            return enS >= 75
        }

        // 2. Both `raw` (EN) and `telex` (VI) are real words -> evaluate Bayesian LLR + Context Prior.
        let prevTokens = extractTrailingTokens(from: precedingContext, maxCount: 3)

        // Numeric / Vietnamese quantity guard (`2 lít`, `một tô`, `3 mét` stay Vietnamese)
        if let lastTok = prevTokens.last, Self.viUnitSyllables.contains(telexLower) {
            if lastTok.first?.isNumber == true || Self.viQuantityTriggers.contains(lastTok.lowercased()) {
                return false
            }
        }

        var llr = logProb(enS) - logProb(viS)

        // Split double-letter modifier bonus:
        // Canonical Vietnamese Telex types `ddi` -> `đi`, `theer` -> `thể`, `thees` -> `thế`, `theem` -> `thêm`.
        // English words like `did`, `dad`, `there`, `these`, `theme`, `here`, `defend` split the modifier
        // across another letter (`d_d`, `e_e`, `a_a`, `o_o`) — a strong signal that the user typed English.
        if Self.hasSplitTelexModifier(raw: rawLower, telex: telexLower) {
            llr += 1.65
        }

        let ctxSignal = computeContextSignal(tokens: prevTokens)

        // Base prior in VI single-mode is -1.35 (favors Vietnamese by ~22x when neutral).
        // Preceding English words shift quickly into English bias (enabling `I did`, `my own`, `my car`, `has been`).
        // Preceding Vietnamese words tighten the Vietnamese bias (protecting `các thí sinh`, `kẹo mút`, `ăn tô phở`, `trời rét`).
        let bias: Double
        if ctxSignal > 0.0 {
            bias = -1.35 + min(3.2, ctxSignal * 2.1)
        } else {
            bias = -1.35 + ctxSignal * 0.68
        }

        return (llr + bias) > 0.0
    }

    /// Detects when an English key sequence triggered `đ`/`â`/`ê`/`ô` via non-adjacent split letters
    /// (e.g. `did` -> `đi`, `dad` -> `đa`, `there` -> `thể`, `these` -> `thế`, `theme` -> `thêm`, `defend` -> `đền`).
    private static func hasSplitTelexModifier(raw: String, telex: String) -> Bool {
        let checks: [(char: Character, telexResult: String)] = [
            ("d", "đ"),
            ("e", "êếềểễệ"),
            ("a", "âấầẩẫậ"),
            ("o", "ôốồổỗộ"),
        ]
        let chars = Array(raw)
        for check in checks {
            guard telex.contains(where: { check.telexResult.contains($0) }) else { continue }
            var positions: [Int] = []
            for (idx, c) in chars.enumerated() where c == check.char {
                positions.append(idx)
            }
            if positions.count >= 2 {
                var hasAdjacent = false
                for i in 1..<positions.count where positions[i] == positions[i - 1] + 1 {
                    hasAdjacent = true
                    break
                }
                if !hasAdjacent {
                    return true
                }
            }
        }
        return false
    }

    /// Computes sentence-level language signal from the last 1–3 words before the current word.
    /// Positive = English context, Negative = Vietnamese context, ~0 = Neutral/start of sentence.
    func computeContextSignal(tokens: [String]) -> Double {
        guard !tokens.isEmpty else { return 0.0 }
        let weights: [Double] = [1.0, 0.65, 0.40] // most recent token first
        var sum = 0.0

        for (offset, tok) in tokens.reversed().enumerated() {
            guard offset < weights.count else { break }
            let w = weights[offset]
            let lower = tok.precomposedStringWithCanonicalMapping.lowercased()
            guard lower.first?.isLetter == true else { continue }

            if Self.hasVietnameseDiacritic(lower) {
                sum -= 1.25 * w
                continue
            }

            let eS = enScores[lower] ?? 0
            let vS = viScores[lower] ?? 0

            if eS > 0 && vS == 0 {
                sum += 1.15 * w
            } else if vS > 0 && eS == 0 {
                sum -= 0.85 * w
            } else if eS > 0 && vS > 0 {
                let diff = logProb(eS) - logProb(vS)
                let clamped = max(-0.75, min(0.75, diff * 0.45))
                sum += clamped * w
            }
        }

        return max(-2.2, min(2.4, sum))
    }

    /// Lightweight character continuation prior for `TouchTarget` boundary disambiguation.
    /// Boosts next-key candidates that form valid Vietnamese syllables or high-frequency English words.
    func boundaryContinuationBonus(candidate: String, isVietnamese: Bool) -> Float {
        ensureLoaded()
        let lower = candidate.lowercased()
        if isVietnamese {
            if let v = viScores[lower], v > 0 {
                return 0.14 + Float(v) / 1800.0
            }
        }
        if let e = enScores[lower], e > 0 {
            return 0.10 + Float(e) / 2200.0
        }
        return 0.0
    }

    // MARK: - Tokenization & Vietnamese Diacritic Detection

    private func extractTrailingTokens(from text: String, maxCount: Int) -> [String] {
        guard !text.isEmpty else { return [] }
        // Stop at sentence/line boundaries so previous sentences don't bias a new sentence.
        let slice: Substring
        if let boundary = text.lastIndex(where: { $0 == "\n" || $0 == "." || $0 == "!" || $0 == "?" }) {
            slice = text[text.index(after: boundary)...]
        } else {
            slice = text[...]
        }

        var tokens: [String] = []
        var current = ""
        for ch in slice {
            if ch.isLetter || ch.isNumber {
                current.append(ch)
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        if tokens.count > maxCount {
            return Array(tokens.suffix(maxCount))
        }
        return tokens
    }

    static func hasVietnameseDiacritic(_ word: String) -> Bool {
        for scalar in word.unicodeScalars {
            let v = scalar.value
            // Vietnamese Extended Additional (U+1EA0..U+1EF9) + Latin diacritics used in Vietnamese
            if (0x1EA0...0x1EF9).contains(v) { return true }
            switch v {
            case 0x00C0, 0x00C1, 0x00C2, 0x00C3, 0x00C8, 0x00C9, 0x00CA, 0x00CC, 0x00CD,
                 0x00D2, 0x00D3, 0x00D4, 0x00D5, 0x00D9, 0x00DA, 0x00DD,
                 0x00E0, 0x00E1, 0x00E2, 0x00E3, 0x00E8, 0x00E9, 0x00EA, 0x00EC, 0x00ED,
                 0x00F2, 0x00F3, 0x00F4, 0x00F5, 0x00F9, 0x00FA, 0x00FD,
                 0x0102, 0x0103, 0x0110, 0x0111, 0x0128, 0x0129, 0x0168, 0x0169,
                 0x01A0, 0x01A1, 0x01AF, 0x01B0:
                return true
            default:
                continue
            }
        }
        return false
    }
}
