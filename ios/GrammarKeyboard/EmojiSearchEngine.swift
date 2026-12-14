import Foundation

/// Bilingual English & Vietnamese emoji search & suggestion engine powered by
/// Unicode CLDR Annotations (Unicode License v3) and Emojibase (MIT).
final class EmojiSearchEngine {
    static let shared = EmojiSearchEngine()

    struct Entry {
        let glyph: String
        let category: Int
        let order: Int
        let enKeywords: [String]
        let viKeywords: [String]
        let viFolded: [String]
    }

    private var entries: [Entry] = []
    private var byCategory: [[String]] = Array(repeating: [], count: 7)
    /// Exact single-token lookup for O(1) live toolbar emoji suggestions while typing.
    private var exactIndex: [String: [Int]] = [:]
    private var isLoaded = false
    private let lock = NSLock()

    /// Generic stop words that should NOT trigger automatic toolbar emoji suggestions.
    private static let stopWords: Set<String> = [
        // English function words
        "a", "an", "am", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it",
        "me", "my", "no", "of", "on", "or", "so", "to", "up", "us", "we",
        "the", "and", "for", "are", "but", "not", "you", "all", "can", "had", "her", "was",
        "one", "our", "out", "day", "get", "has", "him", "his", "how", "man", "new", "now",
        "old", "see", "two", "way", "who", "boy", "did", "its", "let", "put", "say", "she",
        "too", "use", "face", "hand", "eye", "eyes", "mouth", "head", "body", "sign", "mark",
        "button", "symbol", "person", "people", "open", "closed", "with", "from", "that", "this",
        // Vietnamese function & overly broad CLDR words
        "la", "va", "co", "cua", "cho", "voi", "khong", "duoc", "mot", "hai", "ba", "bon", "nam",
        "nhung", "cac", "nay", "do", "khi", "tu", "da", "se", "dang", "rat", "qua", "lai", "thi",
        "ma", "de", "vao", "ra", "len", "xuong", "mat", "nguoi", "tay", "mieng", "dau", "hinh",
        "mau", "nho", "lon", "to", "mo", "dong", "tren", "duoi", "trong", "ngoai", "nhu", "bi",
        "tai", "vi", "nen", "cung", "con", "het", "roi", "di", "ve", "den", "o", "em", "anh", "chi",
        "toi", "minh", "ban", "ho", "chung", "ta", "ai", "gi", "sao", "nao", "dau", "the", "vay"
    ]

    init(filePath: String? = nil) {
        if let filePath {
            load(fromPath: filePath)
        }
    }

    func ensureLoaded() {
        lock.lock()
        defer { lock.unlock() }
        if isLoaded { return }
        isLoaded = true

        let bundle = Bundle(for: EmojiSearchEngine.self)
        if let url = bundle.url(forResource: "emoji_index", withExtension: "tsv")
            ?? bundle.url(forResource: "emoji_index", withExtension: "tsv", subdirectory: "Resources") {
            parseFile(at: url)
        }
    }

    @discardableResult
    func load(fromPath path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll(keepingCapacity: true)
        byCategory = Array(repeating: [], count: 7)
        exactIndex.removeAll(keepingCapacity: true)
        isLoaded = true
        return parseFile(at: URL(fileURLWithPath: path))
    }

    @discardableResult
    private func parseFile(at url: URL) -> Bool {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return false }
        entries.reserveCapacity(1700)

        var order = 0
        content.enumerateLines { line, _ in
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 4 else { return }
            let glyph = String(cols[0])
            guard let cat = Int(cols[1]), cat >= 0 && cat < 7 else { return }
            let enList = cols[2].isEmpty ? [] : cols[2].split(separator: ",").map { String($0) }
            let viList = cols[3].isEmpty ? [] : cols[3].split(separator: ",").map { String($0) }
            let viFolded = viList.map { Self.foldVietnamese($0) }

            let idx = self.entries.count
            let entry = Entry(
                glyph: glyph,
                category: cat,
                order: order,
                enKeywords: enList,
                viKeywords: viList,
                viFolded: viFolded
            )
            self.entries.append(entry)
            self.byCategory[cat].append(glyph)

            // Index exact phrases and single words for O(1) live toolbar suggestions
            for kw in enList {
                self.exactIndex[kw, default: []].append(idx)
            }
            for kw in viList {
                self.exactIndex[kw, default: []].append(idx)
            }
            for kw in viFolded {
                self.exactIndex[kw, default: []].append(idx)
            }
            order += 1
        }
        return !entries.isEmpty
    }

    var totalEmojiCount: Int {
        ensureLoaded()
        return entries.count
    }

    func emojis(inCategory index: Int) -> [String] {
        ensureLoaded()
        guard index >= 0 && index < byCategory.count else { return [] }
        return byCategory[index]
    }

    /// Interactive emoji search supporting English, accented Vietnamese, and unaccented Vietnamese queries.
    func search(query: String, limit: Int = 40) -> [String] {
        ensureLoaded()
        let qRaw = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !qRaw.isEmpty else { return [] }
        let qFold = Self.foldVietnamese(qRaw)

        var scored: [(idx: Int, score: Int)] = []
        scored.reserveCapacity(64)

        for (idx, e) in entries.enumerated() {
            var best = 0

            for (ki, kw) in e.enKeywords.enumerated() {
                if kw == qRaw {
                    best = max(best, ki == 0 ? 150 : 120)
                } else if kw.hasPrefix(qRaw) {
                    best = max(best, 75)
                } else if qRaw.count >= 3 && kw.contains(qRaw) {
                    best = max(best, 35)
                }
            }

            for (ki, kw) in e.viKeywords.enumerated() {
                if kw == qRaw {
                    best = max(best, ki == 0 ? 155 : 130)
                } else if kw.hasPrefix(qRaw) {
                    best = max(best, 80)
                } else if qRaw.count >= 2 && kw.contains(qRaw) {
                    best = max(best, 40)
                }
            }

            if best < 120 {
                for (ki, kw) in e.viFolded.enumerated() {
                    if kw == qFold {
                        best = max(best, ki == 0 ? 145 : 115)
                    } else if kw.hasPrefix(qFold) {
                        best = max(best, 70)
                    } else if qFold.count >= 2 && kw.contains(qFold) {
                        best = max(best, 32)
                    }
                }
            }

            if best > 0 {
                // Slight tie-breaker favoring more canonical earlier emojis
                let popularityBonus = max(0, 20 - (e.order / 85))
                scored.append((idx, best + popularityBonus))
            }
        }

        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return entries[a.idx].order < entries[b.idx].order
        }

        var out: [String] = []
        out.reserveCapacity(min(limit, scored.count))
        for item in scored.prefix(limit) {
            out.append(entries[item.idx].glyph)
        }
        return out
    }

    /// Instant O(1) emoji suggestions for the active word or last 2-word Vietnamese phrase (e.g. `cà phê`, `trà sữa`, `trái tim`).
    func suggestForContext(word: String, previousWord: String? = nil, limit: Int = 3) -> [String] {
        ensureLoaded()
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard w.count >= 2 else { return [] }
        let wFold = Self.foldVietnamese(w)

        // 1. Check 2-word phrase first (e.g. "cà phê", "trà sữa", "trái tim", "sinh nhật", "chúc mừng", "cảm ơn", "thumbs up")
        if let prev = previousWord?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), prev.count >= 2 {
            let phrase = "\(prev) \(w)"
            let phraseFold = Self.foldVietnamese(phrase)
            if let matches = exactIndex[phrase] ?? exactIndex[phraseFold], !matches.isEmpty {
                return uniqueTopGlyphs(from: matches, limit: limit)
            }
        }

        // 2. Single-word exact match (skip generic stop words)
        guard !Self.stopWords.contains(w), !Self.stopWords.contains(wFold) else { return [] }
        if let matches = exactIndex[w] ?? exactIndex[wFold], !matches.isEmpty {
            return uniqueTopGlyphs(from: matches, limit: limit)
        }
        return []
    }

    private func uniqueTopGlyphs(from indices: [Int], limit: Int) -> [String] {
        let sorted = indices.sorted { entries[$0].order < entries[$1].order }
        var seen = Set<String>()
        var out: [String] = []
        for idx in sorted {
            let g = entries[idx].glyph
            if seen.insert(g).inserted {
                out.append(g)
                if out.count >= limit { break }
            }
        }
        return out
    }

    /// Strips Vietnamese accents and converts `đ` -> `d` for accent-insensitive search.
    static func foldVietnamese(_ text: String) -> String {
        let replaced = text.lowercased()
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
        return replaced.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
    }
}
