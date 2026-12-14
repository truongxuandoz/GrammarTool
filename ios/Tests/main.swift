import Foundation
import CoreGraphics

// Standalone automated verification suite for GrammarTool iOS Keyboard Core:
//  - Priority 1: VietTelex TypingMatrixTests (100+ real words, ươ convergence, tone-before-coda, all-caps, modern tone, backspace tone reposition)
//  - Priority 2: CompositionSync + HostMirror (delayed host echo vs real cursor jump, fail-safe delete, sư+Space+⌫+r)
//  - Priority 3: TouchTarget (center core never overridden, boundary Telex disambiguation, ⌫/Shift/Space strictly isolated)

var passed = 0
var failed = 0

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual == expected {
        passed += 1
    } else {
        failed += 1
        print("FAIL [\(label)]: expected '\(expected)', got '\(actual)'")
    }
}

func expectTrue(_ cond: Bool, _ label: String) {
    if cond {
        passed += 1
    } else {
        failed += 1
        print("FAIL [\(label)]")
    }
}

func telexKeys(_ word: String, upperTone: Bool = false) -> String {
    let markExpansion: [Character: String] = [
        "â": "aa", "ă": "aw", "ê": "ee", "ô": "oo", "ơ": "ow", "ư": "uw", "đ": "dd"
    ]
    let vowelTable: [Character: [Character]] = [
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
    let toneMap: [Int: Character] = [1: "s", 2: "f", 3: "r", 4: "x", 5: "j"]

    var out = ""
    var tone: Character?
    for ch in word {
        let isUpper = ch.isUppercase
        let lower = Character(ch.lowercased())
        var toneless = lower
        for (base, variants) in vowelTable {
            if let idx = variants.firstIndex(of: lower) {
                toneless = base
                if idx > 0 { tone = toneMap[idx] }
                break
            }
        }
        let exp = markExpansion[toneless] ?? String(toneless)
        out += isUpper ? exp.uppercased() : exp
    }
    if let tone {
        out.append(upperTone ? Character(tone.uppercased()) : tone)
    }
    return out
}

// MARK: - Priority 1: VietTelex TypingMatrixTests

let realWords: [String] = [
    "ba", "bà", "bá", "bả", "bã", "bạ",
    "me", "mé", "mè", "mẻ", "mẽ", "mẹ",
    "ly", "lý", "lỳ", "lỷ", "lỹ", "lỵ",
    "cô", "cố", "cồ", "cổ", "cỗ", "cộ",
    "mơ", "mớ", "mờ", "mở", "mỡ", "mợ",
    "thư", "thứ", "thừ", "thử", "thữ", "thự",
    "bê", "bế", "bề", "bể", "bễ", "bệ",
    "ăn", "ắng", "ằng", "ẳng", "ẵng", "ặng",
    "âm", "ấm", "ầm", "ẩm", "ẫm", "ậm",
    "đây", "đâu", "đông", "được", "đường", "đủ", "đỏ",
    "tây", "tăng", "tơ", "tư", "cân", "sân",
    "trường", "nước", "người", "sương", "thương", "mười", "tươi", "mượn", "vượt",
    "thuở", "huơ", "quở", "quờ",
    "mùa", "múa", "của", "chưa", "mưa", "nữa", "bữa", "mía", "kia", "tia",
    "quý", "quà", "quân", "quốc", "quyển", "già", "giữ", "gì", "giá", "giường",
    "quýt", "quỳnh", "quých", "quỵt", "giếc", "giệc", "huýt", "tuýt",
    "hóa", "hòa", "khỏe", "hòe", "thúy", "thủy", "khuya", "tuyển",
    "bàn", "bãng", "bảnh", "làm", "còn", "cảng", "sáng", "vàng", "mảnh",
    "bát", "bạt", "sách", "học", "cáp", "việt", "ngọc", "tập", "một",
    "ngoài", "ngoáy", "nguyễn", "khuyên", "chuyện", "nghiêng", "tiếng",
    "nam", "con", "ban", "cám", "đồng", "đấu", "chuyển", "nghĩ", "nghe", "yêu", "uống",
]

for w in realWords {
    let keys = telexKeys(w)
    expectEqual(VietnameseTelex.composeSequence(keys), w, "realWord \(w) [\(keys)]")
    expectTrue(VietnameseTelex.isValidVietnameseSyllablePrefix(w), "validSyllable \(w)")
}

for w in ["VIỆT", "NƯỚC", "ĐƯỜNG", "NGƯỜI", "HÓA", "TRƯỜNG", "ĐÂY", "QUỐC"] {
    let keys = telexKeys(w, upperTone: true)
    expectEqual(VietnameseTelex.composeSequence(keys), w, "allCaps \(w) [\(keys)]")
}

// ươ convergence (order-independent)
for keys in ["dduowcj", "dduwocj", "dduwojc", "dduowjc"] {
    expectEqual(VietnameseTelex.composeSequence(keys), "được", "uow được [\(keys)]")
}
for keys in ["truowngf", "truwongf", "truwowngf"] {
    expectEqual(VietnameseTelex.composeSequence(keys), "trường", "uow trường [\(keys)]")
}
for keys in ["nuowcs", "nuwocs", "nuwowcs"] {
    expectEqual(VietnameseTelex.composeSequence(keys), "nước", "uow nước [\(keys)]")
}
for keys in ["nguowif", "nguwoif", "nguwowif"] {
    expectEqual(VietnameseTelex.composeSequence(keys), "người", "uow người [\(keys)]")
}

// Tone position relative to coda & vowel append
for (keys, want) in [
    ("casp", "cáp"), ("caps", "cáp"),
    ("batj", "bạt"), ("bajt", "bạt"),
    ("toasn", "toán"), ("toans", "toán"),
    ("hoafng", "hoàng"), ("hoangf", "hoàng"),
    ("gifa", "già"), ("qufa", "quà"),
] {
    expectEqual(VietnameseTelex.composeSequence(keys), want, "toneOrder [\(keys)]")
}

// Modern tone table
for (keys, want) in [
    ("hoas", "hoá"), ("hoaf", "hoà"), ("khoer", "khoẻ"),
    ("hoef", "hoè"), ("thuys", "thuý"), ("thuyr", "thuỷ"), ("quys", "quý"),
] {
    expectEqual(VietnameseTelex.composeSequence(keys, modernTone: true), want, "modernTone [\(keys)]")
}

// Backspace tone repositioning (`toán` + ⌫ -> `tóa`)
if let bs = VietnameseTelex.afterBackspace(word: "toán") {
    let keep = max(0, "toán".count - bs.deleteCount)
    let after = String("toán".prefix(keep)) + bs.replacement
    expectEqual(after, "tóa", "backspace toán -> tóa")
} else {
    expectTrue(false, "backspace toán should reposition tone")
}

// MARK: - Priority 2: CompositionSync + HostMirror

var mirror = HostMirror()
mirror.willEdit { "xin " }
mirror.inserted("s", now: 1.00)
mirror.inserted("u", now: 1.02)
mirror.deletedBackward(now: 1.04)
mirror.inserted("ư", now: 1.04)
// Delayed echo from Safari/Messenger showing earlier state "xin su"
let echo = mirror.hostReported("xin su", now: 1.10)
expectTrue(echo.isDelayedEcho, "HostMirror detects delayed echo")
expectEqual(echo.effective, "xin sư", "HostMirror keeps belief during lag")
expectTrue(CompositionSync.canDelete(2, expected: "sư", context: { mirror.overrideContext(now: 1.12) }), "canDelete allows edit during lag")

// User taps onto another word "hello " right after (within 0.1s!) -> NOT a delayed echo!
let jump = mirror.hostReported("hello ", now: 1.15)
expectTrue(!jump.isDelayedEcho, "HostMirror immediately detects cursor jump to different word")
expectEqual(jump.effective, "hello ", "HostMirror adopts new cursor context")
expectTrue(!CompositionSync.canDelete(2, expected: "sư", context: { jump.effective }), "canDelete blocks deleting old word length at new cursor")

// sư -> Space -> ⌫ -> r = sử
var m2 = HostMirror()
m2.willEdit { "" }
m2.inserted("sư", now: 2.00)
m2.inserted(" ", now: 2.05)
m2.deletedBackward(now: 2.10)
expectEqual(m2.belief, "sư", "HostMirror tracks sư + Space + ⌫ -> sư")
expectTrue(CompositionSync.canDelete(1, expected: "sư", context: { m2.belief }), "canDelete allows r on sư")

// MARK: - Priority 3: TouchTarget (Core protection + Boundary disambiguation + Non-letter isolation)

let rects: [CGRect] = [
    CGRect(x: 0, y: 0, width: 36, height: 46),   // 0: f
    CGRect(x: 42, y: 0, width: 36, height: 46),  // 1: g
    CGRect(x: 84, y: 0, width: 44, height: 46),  // 2: ⌫ (non-letter -> nil)
]
let keys: [Character?] = ["f", "g", nil]
let prior = TouchTarget.telexBoundaryPrior(composingWord: "nhiêu", isVietnamese: true, bypassTelex: false)!

// 1. Center/core of `g` MUST stay `g` even though `f` is much more probable after `nhiêu`
let centerG = CGPoint(x: 60, y: 23)
expectEqual(TouchTarget.choose(centerG, rects: rects, keys: keys, nearest: 1, prior: prior), 1, "TouchTarget core of g stays g")

// 2. Boundary tap right at the left edge of `g` (closer to `g` by 1pt, outside core) -> picks `f` (`nhiều`)!
let borderFG = CGPoint(x: 43, y: 23)
expectEqual(TouchTarget.choose(borderFG, rects: rects, keys: keys, nearest: 1, prior: prior), 0, "TouchTarget boundary f/g picks f after nhiêu")

// 3. Boundary tap near Backspace (`⌫`, index 2) MUST NEVER switch to a letter key
let edgeDel = CGPoint(x: 85, y: 23)
expectEqual(TouchTarget.choose(edgeDel, rects: rects, keys: keys, nearest: 2, prior: prior), 2, "TouchTarget never bleeds letter into Backspace")

// MARK: - Priority 4: Statistical EN/VI Auto-Restore & VietMix Code-Switching Benchmark

let model = WordLanguageModel.shared
let loadedStats = model.load(fromPath: "ios/GrammarKeyboard/Resources/word_stats.tsv")
expectTrue(loadedStats, "word_stats.tsv loads cleanly")
expectTrue(model.englishVocabCount >= 19_000, "word_stats EN vocab >= 19k (\(model.englishVocabCount))")
expectTrue(model.vietnameseVocabCount >= 7_000, "word_stats VI vocab >= 7k (\(model.vietnameseVocabCount))")

// TouchTarget with live statistical frequency model loaded
let livePrior = TouchTarget.telexBoundaryPrior(composingWord: "nhiêu", isVietnamese: true, bypassTelex: false)!
expectEqual(TouchTarget.choose(centerG, rects: rects, keys: keys, nearest: 1, prior: livePrior), 1, "TouchTarget live-LM core stays g")
expectEqual(TouchTarget.choose(borderFG, rects: rects, keys: keys, nearest: 1, prior: livePrior), 0, "TouchTarget live-LM boundary picks f")
expectEqual(TouchTarget.choose(edgeDel, rects: rects, keys: keys, nearest: 2, prior: livePrior), 2, "TouchTarget live-LM isolates Backspace")

/// Simulates typing a space-separated sentence in smart VI single-mode (mid-word structural restore + space-time statistical restore).
func simulateSmartVietnameseSentence(_ rawSentence: String) -> String {
    let rawWords = rawSentence.split(separator: " ").map(String.init)
    var committed: [String] = []

    for raw in rawWords {
        // Pure punctuation or digits pass straight through
        if raw.allSatisfy({ !$0.isLetter }) {
            committed.append(raw)
            continue
        }

        var composing = ""
        var rawKeys = ""
        var bypassed = false

        for ch in raw {
            let k = String(ch)
            if bypassed {
                composing.append(ch)
                rawKeys.append(ch)
                continue
            }
            let nextRaw = rawKeys + k
            let telexRes = VietnameseTelex.process(word: composing, key: k)
            let candidate: String
            if let r = telexRes {
                let keep = max(0, composing.count - r.deleteCount)
                candidate = String(composing.prefix(keep)) + r.replacement
            } else {
                candidate = composing + k
            }
            if !VietnameseTelex.isValidVietnameseSyllablePrefix(candidate) {
                bypassed = true
                composing = nextRaw
                rawKeys = nextRaw
            } else {
                composing = candidate
                rawKeys = nextRaw
            }
        }

        let preceding = committed.joined(separator: " ")
        if !bypassed && composing != rawKeys &&
            model.shouldRestoreEnglish(raw: rawKeys, telex: composing, precedingContext: preceding) {
            composing = rawKeys
        }
        committed.append(composing)
    }

    return committed.joined(separator: " ")
}

// 4A. Pure Vietnamese sentences containing high-collision Telex sequences (ZERO false EN restores!)
let pureViCases: [(raw: String, expected: String)] = [
    ("taast car moij nguowif", "tất cả mọi người"),
    ("tooi cos theer lamf dduowcj", "tôi có thể làm được"),
    ("tôi có theer làm được", "tôi có thể làm được"),
    ("nhuw thees nayf", "như thế này"),
    ("camr own banj nhieeuf", "cảm ơn bạn nhiều"),
    ("ở been canhj tôi", "ở bên cạnh tôi"),
    ("teen laf gif", "tên là gì"),
    ("hocj moon toans", "học môn toán"),
    ("awn too phowr", "ăn tô phở"),
    ("trowif rest quas", "trời rét quá"),
    ("cacs this sinh", "các thí sinh"),
    ("keoj must ngotj", "kẹo mút ngọt"),
    ("rust tieenf ngay", "rút tiền ngay"),
    ("ddowij mootj last", "đợi một lát"),
    ("uoongs 2 list nuowcs", "uống 2 lít nước"),
    ("anh sex ddi ngay", "anh sẽ đi ngay"),
    ("ddi ddaau thees", "đi đâu thế"),
]

for c in pureViCases {
    expectEqual(simulateSmartVietnameseSentence(c.raw), c.expected, "pureVI [\(c.expected)]")
}

// 4B. Pure English sentences typed directly inside VI single-mode
let pureEnCases: [String] = [
    "this is the best test for more user cases",
    "there are too many bugs left to fix now",
    "I did my own part and kept it simple",
    "she has been working on safari cursor bug",
    "please check my car near the moon room",
    "yes I can see her dad at the post",
    "turn left or sort the list soon",
]

for enSentence in pureEnCases {
    expectEqual(simulateSmartVietnameseSentence(enSentence), enSentence, "pureEN [\(enSentence)]")
}

// 4C. VietMix-style code-switching sentences (Vietnamese + embedded English tech/everyday words)
let vietMixCases: [(raw: String, expected: String)] = [
    ("ddeer em test laij", "để em test lại"),
    ("guwir baif post nayf", "gửi bài post này"),
    ("vaof room hopj nhes", "vào room họp nhé"),
    ("hopj meet lucs 9h", "họp meet lúc 9h"),
    ("fix bug safari rooif", "fix bug safari rồi"),
    ("looxi cursor rooif", "lỗi cursor rồi"),
    ("caanf more data nhes", "cần more data nhé"),
    ("dungf sort nayf cho nhanh", "dùng sort này cho nhanh"),
    ("check user nayf giups anh", "check user này giúp anh"),
]

for c in vietMixCases {
    expectEqual(simulateSmartVietnameseSentence(c.raw), c.expected, "vietMix [\(c.expected)]")
}

// MARK: - Priority 5: ViLexNorm-style Teencode & Wikipedia Misspellings Benchmark

// Teencode & Vietnamese slang must never be mangled into bogus English
for slang in ["ko", "k", "dc", "mng", "uhm", "huhu", "hehe", "haha", "oke", "oki", "xịn", "đỉnh"] {
    expectTrue(!model.shouldRestoreEnglish(raw: slang, telex: slang, precedingContext: "mình"), "teencode safe [\(slang)]")
}

// Verify Wikipedia common misspellings fixture (CC BY-SA 4.0) loads & every target correction is in EN vocab
if let wikiRaw = try? String(contentsOfFile: "ios/Tests/fixtures/wiki_misspellings_sample.tsv", encoding: .utf8) {
    var wikiCount = 0
    var wikiInVocab = 0
    wikiRaw.enumerateLines { line, _ in
        let parts = line.split(separator: "\t")
        guard parts.count == 2 else { return }
        wikiCount += 1
        if model.englishScore(String(parts[1])) > 0 {
            wikiInVocab += 1
        }
    }
    expectTrue(wikiCount >= 200, "Wikipedia misspellings fixture >= 200 pairs (\(wikiCount))")
    expectEqual(wikiInVocab, wikiCount, "All Wikipedia misspelling targets present in EN vocab")
} else {
    expectTrue(false, "wiki_misspellings_sample.tsv should load")
}

// MARK: - Priority 6: CLDR + Emojibase Bilingual Emoji Search & Live Suggestions

let emojiEngine = EmojiSearchEngine.shared
let loadedEmoji = emojiEngine.load(fromPath: "ios/GrammarKeyboard/Resources/emoji_index.tsv")
expectTrue(loadedEmoji, "emoji_index.tsv loads cleanly")
expectTrue(emojiEngine.totalEmojiCount >= 1500, "emoji catalog >= 1500 (\(emojiEngine.totalEmojiCount))")

let emojiSearchCases: [(query: String, mustContainOneOf: [String])] = [
    ("cười", ["😂", "😄", "😀", "🤣", "😊"]),
    ("cuoi", ["😂", "😄", "😀", "🤣", "😊"]),
    ("tim", ["❤️", "🥰", "😍", "💕", "💖"]),
    ("lửa", ["🔥"]),
    ("lua", ["🔥"]),
    ("cà phê", ["☕️", "☕"]),
    ("ca phe", ["☕️", "☕"]),
    ("mèo", ["🐱", "🐈"]),
    ("meo", ["🐱", "🐈"]),
    ("fire", ["🔥"]),
    ("heart", ["❤️", "🧡", "💛", "💚", "💙", "💜"]),
    ("rocket", ["🚀"]),
    ("coffee", ["☕️", "☕"]),
    ("laugh", ["😂", "🤣", "😄", "😆"]),
]

for tc in emojiSearchCases {
    let res = emojiEngine.search(query: tc.query, limit: 15)
    let matched = tc.mustContainOneOf.contains(where: { res.contains($0) })
    expectTrue(matched, "emojiSearch '\(tc.query)' got \(res.prefix(5))")
}

// Live phrase & word suggestions (including stop-word suppression)
expectTrue(!emojiEngine.suggestForContext(word: "phê", previousWord: "cà").isEmpty, "live emoji phrase 'cà phê'")
expectTrue(!emojiEngine.suggestForContext(word: "fire").isEmpty, "live emoji word 'fire'")
expectTrue(emojiEngine.suggestForContext(word: "the").isEmpty, "live emoji ignores stopword 'the'")
expectTrue(emojiEngine.suggestForContext(word: "không").isEmpty, "live emoji ignores stopword 'không'")

print("KeyboardCoreTests finished: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
