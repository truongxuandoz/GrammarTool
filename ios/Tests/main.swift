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

print("KeyboardCoreTests finished: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
