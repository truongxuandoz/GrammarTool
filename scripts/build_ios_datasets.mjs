#!/usr/bin/env node
/**
 * Builds compact statistical word-frequency tables and bilingual EN/VI emoji index
 * for GrammarTool iOS Keyboard Extension from open-source datasets:
 *  - FrequencyWords (OpenSubtitles 2018) by Hermit Dave (CC BY-SA 4.0)
 *  - Unicode CLDR Emoji Annotations (en + vi) by Unicode, Inc. (Unicode License v3)
 *  - Emojibase Compact Data (en) by Miles Johnson (MIT)
 *  - Wikipedia Lists of Common Misspellings (CC BY-SA 4.0) -> test fixture only
 *
 * Output files contain ONLY word-frequency statistics and keyword indexes (zero source text).
 */

import fs from "node:fs";
import path from "node:path";

const SCRATCH_DIR = process.argv[2] ||
  "C:/Users/Dylan/.gemini/antigravity/brain/ffa7f908-79d7-489d-81d3-a498d28121ee/scratch";
const REPO_ROOT = path.resolve(import.meta.dirname, "..");
const RESOURCES_DIR = path.join(REPO_ROOT, "ios", "GrammarKeyboard", "Resources");
const TEST_FIXTURES_DIR = path.join(REPO_ROOT, "ios", "Tests", "fixtures");

fs.mkdirSync(RESOURCES_DIR, { recursive: true });
fs.mkdirSync(TEST_FIXTURES_DIR, { recursive: true });

// ---------------------------------------------------------------------------
// 1. Vietnamese Phonotactics Filter (strict single-syllable validator)
// ---------------------------------------------------------------------------

const VOWEL_TABLE = {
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
};

const DECOMP = new Map();
for (const [base, vars] of Object.entries(VOWEL_TABLE)) {
  vars.forEach((ch, tone) => DECOMP.set(ch, { base, tone }));
}

const VALID_ONSETS = new Set([
  "", "b", "c", "d", "đ", "g", "h", "k", "l", "m", "n", "p", "q", "r", "s", "t", "v", "x",
  "ch", "gh", "gi", "kh", "ng", "nh", "ph", "qu", "th", "tr", "ngh",
]);
const VALID_CODAS = new Set(["", "c", "m", "n", "p", "t", "ch", "ng", "nh"]);
const CHECKED_CODAS = new Set(["c", "p", "t", "ch"]);

function isStrictVietnameseSyllable(word) {
  const chars = [...word.normalize("NFC").toLowerCase()];
  if (chars.length < 1 || chars.length > 8) return false;

  let idx = 0;
  let onset = "";
  while (idx < chars.length && !DECOMP.has(chars[idx])) {
    onset += chars[idx];
    idx++;
  }
  if (onset === "q" && idx < chars.length && chars[idx] === "u") {
    onset = "qu";
    idx++;
  } else if (
    onset === "g" && idx < chars.length && chars[idx] === "i" &&
    idx + 1 < chars.length && DECOMP.has(chars[idx + 1])
  ) {
    onset = "gi";
    idx++;
  }
  if (!VALID_ONSETS.has(onset)) return false;

  let vowelCount = 0;
  let tone = 0;
  let toneCount = 0;
  while (idx < chars.length && DECOMP.has(chars[idx])) {
    const info = DECOMP.get(chars[idx]);
    if (info.tone !== 0) {
      tone = info.tone;
      toneCount++;
    }
    vowelCount++;
    idx++;
  }
  if (vowelCount < 1 || vowelCount > 3 || toneCount > 1) return false;

  let coda = "";
  while (idx < chars.length) {
    if (DECOMP.has(chars[idx])) return false;
    coda += chars[idx];
    idx++;
  }
  if (!VALID_CODAS.has(coda)) return false;

  // Checked syllables (-c, -p, -t, -ch) in Vietnamese ONLY take sắc (1) or nặng (5) tone.
  if (CHECKED_CODAS.has(coda) && tone !== 1 && tone !== 5) {
    return false;
  }

  return true;
}

// ---------------------------------------------------------------------------
// 2. Build word_stats.tsv (FrequencyWords OpenSubtitles 2018 EN + VI)
// ---------------------------------------------------------------------------

function loadFrequencyFile(filePath) {
  const map = new Map();
  let total = 0;
  const raw = fs.readFileSync(filePath, "utf8");
  for (const line of raw.split(/\r?\n/)) {
    const parts = line.trim().split(/\s+/);
    if (parts.length < 2) continue;
    const w = parts[0].normalize("NFC").toLowerCase();
    const count = Number(parts[1]);
    if (!Number.isFinite(count) || count <= 0) continue;
    map.set(w, (map.get(w) || 0) + count);
    total += count;
  }
  return { map, total };
}

function quantizeLogProb(count, total) {
  // log10(p) typically ranges from -1.3 to -7.2
  // score = round((log10(p) + 7.5) * 40) in [1, 255]
  const logp = Math.log10(count / total);
  return Math.max(1, Math.min(255, Math.round((logp + 7.5) * 40)));
}

const enRaw = loadFrequencyFile(path.join(SCRATCH_DIR, "en_50k.txt"));
const viRaw = loadFrequencyFile(path.join(SCRATCH_DIR, "vi_50k.txt"));

// Top 20,000 pure alphabetic English words
const enEntries = new Map();
const enSorted = [...enRaw.map.entries()]
  .filter(([w]) => /^[a-z]{1,16}$/.test(w) && (w.length >= 2 || w === "i" || w === "a"))
  .sort((a, b) => b[1] - a[1])
  .slice(0, 20000);

for (const [w, c] of enSorted) {
  enEntries.set(w, quantizeLogProb(c, enRaw.total));
}

// Supplement modern tech/mobile/Vietlish English words often under-represented in 2018 movie subtitles
const modernTechBoost = [
  ["ios", 145], ["swift", 140], ["xcode", 130], ["github", 145], ["gmail", 145],
  ["safari", 145], ["chrome", 145], ["cursor", 145], ["commit", 145], ["branch", 145],
  ["merge", 140], ["repo", 140], ["deploy", 140], ["config", 140], ["api", 150],
  ["sdk", 140], ["json", 145], ["html", 145], ["css", 145], ["url", 150],
  ["wifi", 150], ["app", 160], ["dev", 145], ["ui", 145], ["ux", 140],
  ["ai", 160], ["ml", 135], ["llm", 135], ["gpt", 145], ["emoji", 145],
  ["telex", 140], ["sync", 145], ["diff", 140], ["docs", 145], ["chat", 155],
  ["mail", 155], ["link", 160], ["file", 165], ["note", 160], ["task", 155],
  ["team", 165], ["tool", 155], ["type", 165], ["view", 160], ["bug", 155],
  ["fix", 170], ["log", 150], ["post", 165], ["list", 165], ["test", 175],
  ["user", 165], ["core", 155], ["more", 195], ["sort", 160], ["port", 150],
  ["soft", 155], ["backend", 140], ["frontend", 140], ["database", 145],
  ["keyboard", 150], ["workflow", 140], ["pipeline", 135], ["cache", 140],
  ["token", 145], ["payload", 135], ["timeout", 140], ["fallback", 135],
  ["docker", 140], ["linux", 145], ["macos", 140], ["iphone", 155], ["ipad", 150],
  ["slack", 140], ["zoom", 150], ["figma", 140], ["notion", 140], ["vercel", 135],
  ["supabase", 135], ["react", 150], ["nextjs", 135], ["rust", 145], ["python", 145],
  ["typescript", 140], ["javascript", 145], ["vibe", 145], ["chill", 150],
  ["flex", 145], ["deadline", 150], ["review", 160], ["order", 165], ["ship", 155],
  ["inbox", 145], ["comment", 155], ["share", 165], ["like", 205], ["feedback", 150],
  ["meeting", 165], ["report", 160], ["update", 165], ["upgrade", 150],
  ["feature", 155], ["release", 155], ["version", 155], ["design", 160],
  ["screen", 160], ["server", 155], ["client", 155], ["folder", 145],
  ["editor", 145], ["browser", 145], ["plugin", 140], ["script", 150],
  ["prompt", 145], ["model", 160], ["agent", 160], ["debug", 145],
  ["build", 165], ["push", 165], ["pull", 165], ["issue", 160], ["patch", 145],
  ["proxy", 140], ["query", 145], ["route", 150], ["state", 165], ["store", 160],
  ["style", 160], ["theme", 150], ["title", 155], ["value", 160], ["watch", 170],
];

for (const [w, minScore] of modernTechBoost) {
  const cur = enEntries.get(w) || 0;
  if (minScore > cur) enEntries.set(w, minScore);
}

// Strict Vietnamese single-syllable inventory from OpenSubtitles VI
// Exclude pure-ASCII common English function words that leak into Vietnamese subtitles
const englishLeaksInViSubtitles = new Set([
  "i", "a", "the", "of", "and", "to", "in", "is", "you", "for", "that", "it", "with", "on", "are",
  "this", "as", "be", "at", "my", "we", "he", "she", "they", "was", "were", "from", "not",
  "have", "has", "had", "but", "or", "if", "so", "up", "out", "all", "can", "will", "just",
  "now", "more", "here", "there", "no", "yes", "ok", "okay", "hey", "hi", "bye", "wow",
  "oh", "uh", "mr", "ms", "dr", "sir", "new", "one", "two", "man", "men", "boy", "guy",
  "day", "way", "car", "bar", "war", "far", "fun", "run", "sun", "gun", "son", "don",
  "her", "his", "him", "our", "who", "why", "how", "too", "see", "get", "got", "let",
  "put", "set", "cut", "but", "not", "hot", "lot", "top", "big", "bad", "sad", "mad",
  "red", "bed", "led", "end", "old", "own", "use", "try", "cry", "dry", "fly", "sky",
  "say", "may", "pay", "lay", "gay", "ray", "bay", "box", "fox", "six", "mix", "fix",
  "tax", "max", "sex", "bus", "gas", "us", "by", "go", "do", "am", "an", "of", "if",
  "test", "best", "last", "list", "post", "cost", "most", "must", "rest", "lost", "host",
  "cast", "past", "fast", "east", "west", "just", "part", "port", "sort", "left", "soft",
  "room", "soon", "moon", "noon", "boom", "zoom", "seen", "been", "teen", "keep", "deep",
  "meet", "feet", "need", "seed", "feed", "good", "food", "mood", "wood", "cool", "pool",
  "tool", "fool", "look", "book", "cook", "took", "door", "poor", "root", "boot", "foot",
  "john", "jack", "sam", "tom", "ben", "dan", "max", "alex", "mike", "nick", "paul",
  "mark", "luke", "adam", "anna", "emma", "kate", "jane", "mary", "sara", "lisa",
]);

const viEntries = new Map();
for (const [w, c] of viRaw.map.entries()) {
  if (!isStrictVietnameseSyllable(w)) continue;
  // Require at least 3 occurrences in VI subtitles to filter OCR typos
  if (c < 3) continue;
  const isPureAscii = /^[a-z]+$/.test(w);
  if (isPureAscii && englishLeaksInViSubtitles.has(w)) continue;
  viEntries.set(w, quantizeLogProb(c, viRaw.total));
}

// Keep essential Vietnamese unaccented syllables that are super high-frequency in VI context
// (e.g., "ba", "ban", "can", "con", "cho", "co", "em", "ga", "ha", "hoa", "la", "lam", "ma", "me", "nam", "nghe", "nha", "nhau", "ra", "sa", "ta", "tay", "tha", "thanh", "theo", "thu", "tim", "tin", "to", "tra", "trang", "trong", "va", "xe", "xem", "xin", "xong", "yeu")
// Note: none of those are in englishLeaksInViSubtitles except "no"/"so"/"do"/"to"/"go"/"me"/"he"/"be"/"by"/"my"/"we"/"on"/"in"/"an"/"at" —
// let's make sure real Vietnamese words "do" ("do đó"), "no" ("ăn no"), "so" ("so sánh"), "to" ("to lớn"), "me" ("quả me"), "ba" ("ba mẹ"), "ta" ("chúng ta"), "em" ("anh em"), "anh", "con", "cho", "nha", "xe", "xem", "xin", "xong" are preserved cleanly!
const keepRealViAscii = [
  "do", "no", "so", "to", "me", "ba", "ta", "em", "anh", "con", "cho", "nha", "xe", "xem",
  "xin", "xong", "ban", "can", "co", "da", "de", "di", "ga", "ha", "hoa", "la", "lam",
  "ma", "minh", "mua", "nam", "nghe", "nhau", "ra", "sa", "tay", "tha", "thanh", "theo",
  "thu", "tim", "tin", "tra", "trang", "trong", "va", "xanh", "xau", "yeu", "hay", "ngay",
  "nay", "say", "bay", "may", "cay", "day", "gay", "lay", "ray", "vay", "chay", "thay",
  "quay", "trai", "hai", "mai", "tai", "sai", "dai", "gai", "lai", "nai", "vai", "khai",
  "ngai", "phai", "thai", "ai", "oi", "ui", "ao", "eo", "au", "eu", "iu", "uu", "ia", "ua",
];
for (const w of keepRealViAscii) {
  const c = viRaw.map.get(w);
  if (c && c >= 20 && isStrictVietnameseSyllable(w)) {
    viEntries.set(w, quantizeLogProb(c, viRaw.total));
  }
}

const wordStatsLines = ["#E"];
for (const [w, s] of [...enEntries.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))) {
  wordStatsLines.push(`${w}\t${s}`);
}
wordStatsLines.push("#V");
for (const [w, s] of [...viEntries.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))) {
  wordStatsLines.push(`${w}\t${s}`);
}

const wordStatsPath = path.join(RESOURCES_DIR, "word_stats.tsv");
fs.writeFileSync(wordStatsPath, wordStatsLines.join("\n") + "\n", "utf8");
console.log(
  `Built word_stats.tsv: ${enEntries.size} EN words + ${viEntries.size} VI syllables (${(
    fs.statSync(wordStatsPath).size / 1024
  ).toFixed(1)} KB)`
);

// ---------------------------------------------------------------------------
// 3. Build emoji_index.tsv (Unicode CLDR EN+VI + Emojibase EN)
// ---------------------------------------------------------------------------

function parseCldrXml(xmlPath) {
  const xml = fs.readFileSync(xmlPath, "utf8");
  const tagsMap = new Map();
  const ttsMap = new Map();
  const re = /<annotation\s+cp="([^"]+)"(?:\s+type="([^"]+)")?[^>]*>([^<]+)<\/annotation>/g;
  let m;
  while ((m = re.exec(xml)) !== null) {
    const cp = m[1].replace(/\uFE0F/g, "");
    const type = m[2] || "";
    const text = m[3].trim();
    if (type === "tts") {
      ttsMap.set(cp, text);
    } else {
      const parts = text.split("|").map((s) => s.trim()).filter(Boolean);
      tagsMap.set(cp, parts);
    }
  }
  return { tagsMap, ttsMap };
}

const emojibaseFullPath = path.join(SCRATCH_DIR, "emojibase_en_full.json");
const emojibase = JSON.parse(
  fs.readFileSync(
    fs.existsSync(emojibaseFullPath) ? emojibaseFullPath : path.join(SCRATCH_DIR, "emojibase_en.json"),
    "utf8"
  )
);
const cldrVi = parseCldrXml(path.join(SCRATCH_DIR, "cldr_vi.xml"));
const cldrEn = parseCldrXml(path.join(SCRATCH_DIR, "cldr_en.xml"));

// Map Emojibase groups (0..9) into our 7 compact UI categories (0..6):
// 0: Smileys & Emotion (group 0)
// 1: People & Gestures (group 1)
// 2: Animals & Nature (group 3)
// 3: Food & Drink (group 4)
// 4: Travel & Places (group 5)
// 5: Activities & Objects (group 6, 7)
// 6: Symbols & Flags (group 8, 9 — keep top common flags only to stay lean)
const GROUP_TO_CAT = { 0: 0, 1: 1, 3: 2, 4: 3, 5: 4, 6: 5, 7: 5, 8: 6, 9: 6 };
const TOP_FLAGS = new Set(["🇻🇳", "🇺🇸", "🇬🇧", "🇯🇵", "🇰🇷", "🇨🇳", "🇫🇷", "🇩🇪", "🇸🇬", "🇦🇺", "🇨🇦", "🇹🇭", "🏁", "🚩", "🏳️‍🌈"]);

// Curated everyday Vietnamese colloquial emoji aliases (supplements formal CLDR names)
const VI_SLANG_ALIASES = {
  "😂": ["cuoi ra nuoc mat", "haha", "hihi", "cuoi", "mac cuoi"],
  "🤣": ["cuoi lan", "haha", "cuoi"],
  "😄": ["cuoi", "vui", "hanh phuc"],
  "😊": ["cuoi", "vui", "ngai", "de thuong"],
  "🥰": ["yeu", "thuong", "tim", "hanh phuc"],
  "😍": ["me", "yeu", "tim", "thich"],
  "😘": ["hon", "yeu", "chut"],
  "😭": ["khoc", "huhu", "buon"],
  "😢": ["khoc", "buon", "huhu"],
  "🥺": ["nan ni", "thuong", "buon"],
  "😡": ["gian", "tuc", "cay"],
  "😤": ["tuc", "gian", "hon"],
  "🤔": ["nghi", "suy nghi", "thac mac"],
  "😱": ["so", "soc", "hoang"],
  "😴": ["ngu", "buon ngu"],
  "🤒": ["om", "benh", "sot"],
  "🥳": ["chuc mung", "sinh nhat", "tiec", "party"],
  "😎": ["ngau", "chat", "kinh ram"],
  "👍": ["ok", "oke", "duoc", "like", "tot", "tuyet"],
  "👎": ["khong", "te", "che"],
  "👌": ["ok", "oke", "chuan"],
  "🙏": ["cam on", "xin loi", "lay", "lam on"],
  "👏": ["vo tay", "chuc mung", "gioi"],
  "🤝": ["bat tay", "hop tac", "chot"],
  "💪": ["co len", "manh me", "khoe"],
  "❤️": ["tim", "yeu", "thuong", "trai tim"],
  "🔥": ["lua", "chay", "hot", "dinh", "xin"],
  "✨": ["lap lanh", "dep", "xinh", "xin"],
  "💯": ["chuan", "100", "tuyet doi"],
  "✅": ["xong", "duyet", "ok", "check", "dung"],
  "❌": ["sai", "huy", "khong"],
  "🎉": ["chuc mung", "tiec", "sinh nhat"],
  "🎂": ["sinh nhat", "banh kem", "banh"],
  "☕️": ["ca phe", "cafe", "tra"],
  "🧋": ["tra sua", "trasua"],
  "🍜": ["pho", "mi", "bun"],
  "🍺": ["bia", "nhau", "cheers"],
  "🐶": ["cho", "cun"],
  "🐱": ["meo"],
  "🌧️": ["mua"],
  "☀️": ["nang", "mat troi"],
  "🚀": ["ten lua", "bay", "nhanh", "launch"],
  "💻": ["may tinh", "laptop", "code"],
  "📱": ["dien thoai", "iphone"],
  "💰": ["tien", "luong", "giau"],
  "⏰": ["dong ho", "gio", "deadline"],
};

const emojiRows = [];
const seenEmoji = new Set();

const sortedEmojis = [...emojibase]
  .filter((e) => {
    const glyph = e.emoji || e.unicode;
    if (!glyph || typeof e.group !== "number" || !(e.group in GROUP_TO_CAT)) return false;
    // Keep Unicode Emoji <= 15.0 for 100% native iOS 16+ rendering (no tofu boxes)
    if (typeof e.version === "number" && e.version > 15.0) return false;
    return true;
  })
  .sort((a, b) => (a.order ?? 99999) - (b.order ?? 99999));

for (const e of sortedEmojis) {
  const glyph = e.emoji || e.unicode;
  if (seenEmoji.has(glyph)) continue;
  // Filter out regional indicator letters & hundreds of obscure flags to keep picker crisp
  if (e.group === 9 && !TOP_FLAGS.has(glyph)) continue;

  const key = glyph.replace(/\uFE0F/g, "");
  const cat = GROUP_TO_CAT[e.group];

  const enTokens = new Set();
  if (glyph === "❤️" || glyph === "❤") enTokens.add("heart");
  if (glyph === "🔥") enTokens.add("fire");
  if (glyph === "😂") enTokens.add("laugh");
  if (glyph === "☕️" || glyph === "☕") enTokens.add("coffee");
  if (glyph === "🚀") enTokens.add("rocket");
  if (e.label) enTokens.add(e.label.toLowerCase());
  for (const t of e.tags || []) enTokens.add(t.toLowerCase());
  for (const t of cldrEn.tagsMap.get(key) || []) enTokens.add(t.toLowerCase());

  const viTokens = new Set();
  // Put everyday Vietnamese slang aliases first so they are never truncated
  for (const t of VI_SLANG_ALIASES[glyph] || VI_SLANG_ALIASES[key] || []) {
    viTokens.add(t.toLowerCase());
  }
  const viTts = cldrVi.ttsMap.get(key);
  if (viTts) viTokens.add(viTts.toLowerCase());
  for (const t of cldrVi.tagsMap.get(key) || []) viTokens.add(t.toLowerCase());

  // Keep up to 8 English + 8 Vietnamese concise keywords per emoji
  const enList = [...enTokens].filter((s) => s.length >= 2 && s.length <= 28).slice(0, 8);
  const viList = [...viTokens].filter((s) => s.length >= 2 && s.length <= 32).slice(0, 8);

  if (enList.length === 0 && viList.length === 0) continue;
  seenEmoji.add(glyph);
  emojiRows.push(`${glyph}\t${cat}\t${enList.join(",")}\t${viList.join(",")}`);
}

const emojiIndexPath = path.join(RESOURCES_DIR, "emoji_index.tsv");
fs.writeFileSync(emojiIndexPath, emojiRows.join("\n") + "\n", "utf8");
console.log(
  `Built emoji_index.tsv: ${emojiRows.length} emojis (${(
    fs.statSync(emojiIndexPath).size / 1024
  ).toFixed(1)} KB)`
);

// ---------------------------------------------------------------------------
// 4. Build Wikipedia Common Misspellings test fixture (NOT bundled in app)
// ---------------------------------------------------------------------------

const wikiRaw = fs.readFileSync(path.join(SCRATCH_DIR, "wiki_misspellings.txt"), "utf8");
const wikiPairs = [];
for (const line of wikiRaw.split(/\r?\n/)) {
  const m = /^([a-z]{3,16})->([a-z]{3,16})(?:,|$)/.exec(line.trim());
  if (!m) continue;
  const [, wrong, right] = m;
  if (wrong === right) continue;
  const rightScore = enEntries.get(right) || 0;
  // Keep high-frequency everyday English words (score >= 120) so benchmark reflects real typing
  if (rightScore >= 120) {
    wikiPairs.push({ wrong, right, rightScore });
  }
}
wikiPairs.sort((a, b) => b.rightScore - a.rightScore || a.wrong.localeCompare(b.wrong));
const topWiki = wikiPairs.slice(0, 250);
const wikiFixturePath = path.join(TEST_FIXTURES_DIR, "wiki_misspellings_sample.tsv");
fs.writeFileSync(
  wikiFixturePath,
  topWiki.map((p) => `${p.wrong}\t${p.right}`).join("\n") + "\n",
  "utf8"
);
console.log(
  `Built wiki_misspellings_sample.tsv (test-only): ${topWiki.length} pairs (${(
    fs.statSync(wikiFixturePath).size / 1024
  ).toFixed(1)} KB)`
);
