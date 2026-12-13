pub mod ai_checker;
mod custom_rules;

pub use ai_checker::{
    AiConfig, AiGrammarChecker, BandSynonymItem, PracticeEvaluation, RewriteVariant,
    SynonymBandReport, SynonymItem,
};
use harper_core::linting::{LintGroup, Linter, Suggestion};
use harper_core::parsers::PlainEnglish;
use harper_core::spell::FstDictionary;
use harper_core::{Dialect, Document};
use serde::{Deserialize, Serialize};

/// Represents a single grammar or spelling issue detected in text.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct GrammarIssue {
    /// Start index in Unicode scalar values (chars), matching UIA character offsets.
    pub char_start: usize,
    /// Exclusive end index in Unicode scalar values (chars).
    pub char_end: usize,
    /// The original problematic substring.
    pub original_text: String,
    /// Human-readable explanation of the issue.
    pub message: String,
    /// Category of the lint (e.g., Spelling, Grammar, Style).
    pub kind: String,
    /// Suggested replacements (formatted for display).
    pub suggestions: Vec<String>,
}

/// Offline grammar checker powered by `harper-core` + custom rules.
pub struct GrammarEngine {
    linter_us: LintGroup,
    linter_uk: LintGroup,
    parser: PlainEnglish,
}

impl GrammarEngine {
    /// Creates a new engine with Harper's curated dictionaries (US & UK English).
    pub fn new() -> Self {
        let dict = FstDictionary::curated();
        let linter_us = LintGroup::new_curated(dict.clone(), Dialect::American);
        let linter_uk = LintGroup::new_curated(dict, Dialect::British);
        Self {
            linter_us,
            linter_uk,
            parser: PlainEnglish,
        }
    }

    /// Checks English (US) text with default Vietnamese exclusion.
    pub fn check(&mut self, text: &str) -> Vec<GrammarIssue> {
        self.check_with_options(text, "en-US", &["vi".to_string()])
    }

    /// Checks `text` according to `target_lang` (`en-US`, `en-GB`, `vi`) and `excluded_langs`.
    pub fn check_with_options(
        &mut self,
        text: &str,
        target_lang: &str,
        excluded_langs: &[String],
    ) -> Vec<GrammarIssue> {
        if text.trim().is_empty() || should_skip_by_excluded_languages(text, excluded_langs) {
            return Vec::new();
        }

        // Tier-1 (harper-core + custom rules) only applies to English targets.
        if !target_lang.starts_with("en") {
            return Vec::new();
        }

        let document = Document::new_curated(text, &self.parser);
        let lints = if target_lang == "en-GB" {
            self.linter_uk.lint(&document)
        } else {
            self.linter_us.lint(&document)
        };
        let chars: Vec<char> = text.chars().collect();

        let mut issues: Vec<GrammarIssue> = lints
            .into_iter()
            .filter_map(|lint| {
                let start = lint.span.start;
                let end = lint.span.end;
                if start > end || end > chars.len() {
                    return None;
                }

                let original_text: String = chars[start..end].iter().collect();
                let suggestions = lint
                    .suggestions
                    .iter()
                    .map(|s| match s {
                        Suggestion::ReplaceWith(replacement) => replacement.iter().collect(),
                        Suggestion::Remove => "<remove>".to_string(),
                        Suggestion::InsertAfter(insertion) => {
                            format!("{}{}", original_text, insertion.iter().collect::<String>())
                        }
                    })
                    .collect();

                Some(GrammarIssue {
                    char_start: start,
                    char_end: end,
                    original_text,
                    message: lint.message,
                    kind: format!("{:?}", lint.lint_kind),
                    suggestions,
                })
            })
            .collect();

        let custom = custom_rules::check_custom_rules(text, &issues);
        issues.extend(custom);
        issues.sort_by_key(|i| i.char_start);
        issues
    }
}

impl Default for GrammarEngine {
    fn default() -> Self {
        Self::new()
    }
}

/// Returns true if `text` predominantly belongs to any language in `excluded_langs`
/// (`"vi"`, `"ja"`, `"ko"`, `"zh"`, `"ru"`, `"fr"`).
pub fn should_skip_by_excluded_languages(text: &str, excluded_langs: &[String]) -> bool {
    if excluded_langs.is_empty() {
        return false;
    }

    let mut alpha = 0usize;
    let mut vi_cnt = 0usize;
    let mut ja_cnt = 0usize;
    let mut ko_cnt = 0usize;
    let mut zh_cnt = 0usize;
    let mut ru_cnt = 0usize;
    let mut fr_cnt = 0usize;

    for ch in text.chars() {
        if ch.is_alphabetic() {
            alpha += 1;
        }
        if is_vietnamese_diacritic(ch) {
            vi_cnt += 1;
        }
        match ch {
            '\u{3040}'..='\u{30FF}' => ja_cnt += 1,
            '\u{AC00}'..='\u{D7AF}' | '\u{1100}'..='\u{11FF}' => ko_cnt += 1,
            '\u{4E00}'..='\u{9FFF}' => zh_cnt += 1,
            '\u{0400}'..='\u{04FF}' => ru_cnt += 1,
            'ç' | 'Ç' | 'œ' | 'Œ' | 'é' | 'É' | 'è' | 'È' | 'à' | 'À' | 'ù' | 'Ù' => fr_cnt += 1,
            _ => {}
        }
    }

    for lang in excluded_langs {
        match lang.as_str() {
            "vi" if vi_cnt >= 2 || (alpha > 0 && vi_cnt * 20 >= alpha) => return true,
            "ja" if ja_cnt >= 2 => return true,
            "ko" if ko_cnt >= 2 => return true,
            "zh" if zh_cnt >= 2 && ja_cnt == 0 => return true,
            "ru" if ru_cnt >= 2 => return true,
            "fr" if fr_cnt >= 2 && vi_cnt == 0 => return true,
            _ => {}
        }
    }

    false
}

fn is_vietnamese_diacritic(ch: char) -> bool {
    matches!(
        ch,
        '\u{1EA0}'..='\u{1EF9}' // Latin Extended Additional (Vietnamese vowels with tones)
            | 'ă' | 'Ă' | 'đ' | 'Đ' | 'ơ' | 'Ơ' | 'ư' | 'Ư'
            | 'â' | 'Â' | 'ê' | 'Ê' | 'ô' | 'Ô'
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_basic_english_error() {
        let mut engine = GrammarEngine::new();
        let issues = engine.check("This is an test.");
        assert!(!issues.is_empty(), "Expected at least one grammar issue");
    }

    #[test]
    fn detects_this_are_an_test() {
        let mut engine = GrammarEngine::new();
        let issues = engine.check("this are an test");
        let words: Vec<&str> = issues.iter().map(|i| i.original_text.as_str()).collect();
        assert!(words.contains(&"this"), "Expected capitalization issue on 'this', got {words:?}");
        assert!(words.contains(&"are"), "Expected agreement issue on 'are', got {words:?}");
        assert!(words.contains(&"an"), "Expected article issue on 'an', got {words:?}");
    }

    #[test]
    fn detects_user_grammar_benchmark_suite() {
        let mut engine = GrammarEngine::new();

        let cases: &[(&str, &str)] = &[
            // 1. Subject-Verb Agreement
            ("She don't like coffee.", "don't"),
            ("The list of items are on the desk.", "are"),
            ("Everyone in the room have a ticket.", "have"),
            // 2. Verb Tenses
            ("I have seen that movie yesterday.", "have seen"),
            ("She is working here since 2020.", "is working"),
            // 3. Conditionals
            ("If I would have known, I would have helped.", "would have"),
            ("If it will rain tomorrow, we will stay home.", "will"),
            // 4. Articles, Prepositions, Pronouns
            ("He gave me a good advice.", "a"),
            ("She studies at an university.", "an"),
            ("We discussed about the project.", "about"),
            ("I look forward to see you soon.", "see"),
            ("Keep this secret between you and I.", "I"),
            // 5. Syntax & Parallelism
            ("Could you tell me where is the nearest bank?", "where is"),
            ("Although it was raining, but we went out.", "but"),
            ("I enjoy reading, swimming, and to hike.", "to hike"),
        ];

        for (sentence, expected_span) in cases {
            let issues = engine.check(sentence);
            let expected_lower = expected_span.to_lowercase();
            let matched = issues
                .iter()
                .any(|i| i.original_text.to_lowercase().contains(&expected_lower));
            assert!(
                matched,
                "Failed to catch `{expected_span}` in: \"{sentence}\"\nGot: {issues:#?}"
            );
        }
    }
}
