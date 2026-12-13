use crate::{should_skip_by_excluded_languages, GrammarIssue};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::Path;
use std::time::Duration;

/// Configuration for the OpenAI-compatible Tier-2 AI grammar checker.
#[derive(Debug, Clone)]
pub struct AiConfig {
    pub api_key: String,
    pub base_url: String,
    pub model: String,
}

impl AiConfig {
    /// Loads `HERMES_API_KEY`, `HERMES_BASE_URL`, and `HERMES_MODEL` from environment variables,
    /// falling back to a local `.env` file in the current or ancestor directories.
    pub fn load() -> Option<Self> {
        let dotenv = load_dotenv_map();

        let get = |key: &str| -> Option<String> {
            std::env::var(key)
                .ok()
                .filter(|v| !v.trim().is_empty())
                .or_else(|| dotenv.get(key).cloned())
        };

        let api_key = get("HERMES_API_KEY")?;
        let base_url = get("HERMES_BASE_URL")
            .unwrap_or_else(|| "https://api.hermesgate.app/v1".to_string())
            .trim_end_matches('/')
            .to_string();
        let model = get("HERMES_MODEL").unwrap_or_else(|| "minimax-m3.1-flash".to_string());

        Some(Self {
            api_key,
            base_url,
            model,
        })
    }
}

#[derive(Debug, Deserialize)]
struct ChatCompletionResponse {
    choices: Vec<ChatChoice>,
}

#[derive(Debug, Deserialize)]
struct ChatChoice {
    message: ChatMessage,
}

#[derive(Debug, Deserialize)]
struct ChatMessage {
    content: Option<String>,
}

#[derive(Debug, Deserialize)]
struct AiRawIssue {
    original: String,
    suggestion: String,
    #[serde(default = "default_kind")]
    kind: String,
    message: String,
}

/// Structured evaluation returned for the Daily Writing Practice screen.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PracticeEvaluation {
    pub overall: String,
    pub cefr: String,
    pub grammar: String,
    pub vocabulary: String,
    pub coherence: String,
    pub clarity: String,
    pub native_version: String,
    pub feedback_vi: String,
}

/// One AI-generated rewrite option.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RewriteVariant {
    pub label: String,
    pub text: String,
}

/// One contextual synonym suggestion with CEFR level and Vietnamese meaning.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SynonymItem {
    pub word: String,
    pub level: String,
    pub meaning_vi: String,
}

/// Detailed synonym entry for the Band Comparison tab.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BandSynonymItem {
    pub word: String,
    #[serde(default)]
    pub pos: String,
    #[serde(default)]
    pub cefr: String,
    pub meaning_vi: String,
    pub usage_note_vi: String,
    pub example: String,
    #[serde(default)]
    pub collocations: Vec<String>,
}

/// Band-grouped synonym comparison report (Band 5.0-6.0 / 6.5-7.5 / 8.0+).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SynonymBandReport {
    pub target_word: String,
    pub summary_vi: String,
    #[serde(default)]
    pub band_5_6: Vec<BandSynonymItem>,
    #[serde(default)]
    pub band_65_75: Vec<BandSynonymItem>,
    #[serde(default)]
    pub band_8_plus: Vec<BandSynonymItem>,
}

fn default_kind() -> String {
    "AI Grammar".to_string()
}

/// Client for Tier-2 deep semantic grammar checking (dangling modifiers, run-on sentences,
/// tense sequence, subtle syntax errors).
pub struct AiGrammarChecker {
    config: AiConfig,
    agent: ureq::Agent,
}

impl AiGrammarChecker {
    pub fn new(config: AiConfig) -> Self {
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(5))
            .timeout_read(Duration::from_secs(15))
            .timeout_write(Duration::from_secs(5))
            .build();
        Self { config, agent }
    }

    pub fn from_env() -> Option<Self> {
        AiConfig::load().map(Self::new)
    }

    pub fn model_name(&self) -> &str {
        &self.config.model
    }

    /// Calls the AI model to find deep grammar issues in `text` (default English US, excluding Vietnamese).
    pub fn check(&self, text: &str) -> Result<Vec<GrammarIssue>, String> {
        self.check_with_options(text, "en-US", &["vi".to_string()])
    }

    /// Calls the AI model with explicit `target_lang` (`en-US`, `en-GB`, `vi`) and `excluded_langs`.
    pub fn check_with_options(
        &self,
        text: &str,
        target_lang: &str,
        excluded_langs: &[String],
    ) -> Result<Vec<GrammarIssue>, String> {
        let trimmed = text.trim();
        if trimmed.is_empty()
            || trimmed.split_whitespace().count() < 3
            || should_skip_by_excluded_languages(text, excluded_langs)
        {
            return Ok(Vec::new());
        }

        // Cap text sent to AI to keep latency fast and costs minimal.
        let check_slice: String = text.chars().take(1500).collect();

        let target_label = match target_lang {
            "en-GB" => "British English (en-GB)",
            "vi" => "Vietnamese (Tiếng Việt)",
            _ => "American English (en-US)",
        };

        let url = format!("{}/chat/completions", self.config.base_url);
        let system_prompt = format!(
            "You are a precise {target_label} grammar checker like Grammarly. \
            Find ONLY genuine {target_label} grammar, spelling, tense, conditional, modifier, run-on sentence, \
            parallelism, preposition, article, or subject-verb agreement errors. \
            Do NOT nitpick stylistic preferences if the sentence is grammatically correct. \
            Return ONLY a valid JSON array (no markdown, no extra text). \
            If there are no errors, return []. \
            Each item MUST have exact keys: \
            {{\"original\": \"<exact substring from input>\", \
            \"suggestion\": \"<corrected replacement>\", \
            \"kind\": \"<Tense|Modifier|Run-on|Syntax|Agreement|Spelling|Grammar>\", \
            \"message\": \"<concise 1-sentence explanation>\"}}. \
            Keep `original` as the shortest exact span needed to fix the error."
        );

        let payload = serde_json::json!({
            "model": self.config.model,
            "stream": false,
            "temperature": 0.0,
            "messages": [
                { "role": "system", "content": system_prompt },
                { "role": "user", "content": check_slice }
            ]
        });

        let response = self
            .agent
            .post(&url)
            .set("Authorization", &format!("Bearer {}", self.config.api_key))
            .set("Content-Type", "application/json")
            .set("Accept-Encoding", "identity")
            .send_json(payload)
            .map_err(|e| format!("AI HTTP request failed: {e}"))?;

        let raw_body = response
            .into_string()
            .map_err(|e| format!("Failed to read AI HTTP body: {e}"))?;

        let parsed: ChatCompletionResponse = serde_json::from_str(&raw_body)
            .map_err(|e| format!("Failed to parse AI HTTP JSON ({e}): {}", &raw_body[..raw_body.len().min(300)]))?;

        let content = parsed
            .choices
            .into_iter()
            .next()
            .and_then(|c| c.message.content)
            .unwrap_or_default();

        let json_str = extract_json_array(&content);
        let raw_issues: Vec<AiRawIssue> = serde_json::from_str(json_str)
            .map_err(|e| format!("Failed to parse AI issues JSON ({e}): {content}"))?;

        let mut results = Vec::new();
        for item in raw_issues {
            if item.original.is_empty() || item.original == item.suggestion {
                continue;
            }
            if let Some((char_start, char_end)) = find_char_span(&check_slice, &item.original) {
                results.push(GrammarIssue {
                    char_start,
                    char_end,
                    original_text: item.original,
                    message: item.message,
                    kind: format!("AI: {}", item.kind),
                    suggestions: if item.suggestion.is_empty() {
                        vec!["<remove>".to_string()]
                    } else {
                        vec![item.suggestion]
                    },
                });
            }
        }

        Ok(results)
    }

    /// Rewrites `text` into a single polished version for the requested tone.
    pub fn rewrite(&self, text: &str, tone: &str) -> Result<String, String> {
        let instruction = tone_instruction(tone);
        let prompt = format!("{instruction} Return ONLY the rewritten text with no quotes or commentary.");
        let content = self.chat(&prompt, text, 0.25)?;
        Ok(strip_think(&content).trim().to_string())
    }

    /// Generates 3 distinct rewritten variations of `text` in the requested tone.
    pub fn rewrite_variants(
        &self,
        text: &str,
        tone: &str,
    ) -> Result<Vec<RewriteVariant>, String> {
        let instruction = tone_instruction(tone);
        let system = format!(
            "{instruction} Provide 3 distinct, natural variations (Option 1, Option 2, Option 3). \
            Return ONLY a valid JSON array (no markdown fences, no extra text) where each item has exact keys: \
            {{\"label\": \"<short 1-2 word focus label>\", \"text\": \"<rewritten sentence or paragraph>\"}}."
        );
        let content = self.chat(&system, text, 0.35)?;
        let json_str = extract_json_array(&content);
        serde_json::from_str(json_str)
            .map_err(|e| format!("Failed to parse rewrite variants JSON ({e}): {content}"))
    }

    /// Finds 5-6 contextual synonyms for `word` within `context`, with CEFR level and Vietnamese meaning.
    pub fn find_synonyms(
        &self,
        word: &str,
        context: &str,
    ) -> Result<Vec<SynonymItem>, String> {
        let system = concat!(
            "You are an English lexicographer for Vietnamese learners. ",
            "Given a target word and its sentence context, return 6 contextual synonyms that fit naturally in place of the word. ",
            "Return ONLY a valid JSON array (no markdown fences, no extra text). ",
            "Each item MUST have exact keys: ",
            "{\"word\": \"<synonym matching grammar form>\", ",
            "\"level\": \"<B1|B2|C1>\", ",
            "\"meaning_vi\": \"<short 2-5 word Vietnamese nuance>\"}"
        );
        let user = format!("Target word: \"{word}\"\nContext: \"{context}\"");
        let content = self.chat(system, &user, 0.2)?;
        let json_str = extract_json_array(&content);
        serde_json::from_str(json_str)
            .map_err(|e| format!("Failed to parse synonyms JSON ({e}): {content}"))
    }

    /// Explains a grammar correction clearly in Vietnamese (1–2 concise sentences).
    pub fn explain_vietnamese(
        &self,
        original: &str,
        suggestion: &str,
        context: &str,
    ) -> Result<String, String> {
        let system = "Bạn là gia sư tiếng Anh cho người Việt. Hãy giải thích ngắn gọn (1-2 câu tiếng Việt dễ hiểu, không dùng emoji) tại sao cần sửa lỗi ngữ pháp/từ vựng này.";
        let user = format!(
            "Câu gốc: \"{context}\"\nCụm cần sửa: \"{original}\" -> \"{suggestion}\""
        );
        let content = self.chat(system, &user, 0.1)?;
        Ok(strip_think(&content).trim().to_string())
    }

    /// Compares synonyms for `word` across 3 IELTS/CEFR band tiers with Vietnamese usage notes.
    pub fn compare_synonyms_by_band(
        &self,
        word: &str,
        context: &str,
    ) -> Result<SynonymBandReport, String> {
        let system = concat!(
            "You are an IELTS & English vocabulary coach for Vietnamese learners. ",
            "Given a word (and optional context), return a compact JSON object comparing synonyms across 3 tiers: ",
            "band_5_6 (IELTS 5.0-6.0 / B1 everyday), band_65_75 (IELTS 6.5-7.5 / B2 professional), and band_8_plus (IELTS 8.0+ / C1-C2 academic). ",
            "Include EXACTLY 2 words per tier (6 words total). Keep every field concise (usage_note_vi under 16 words, 2 collocations max). No emojis. ",
            "Return ONLY valid JSON (no markdown fences, no extra text) with exact keys: ",
            "{\"target_word\": \"<word>\", ",
            "\"summary_vi\": \"<1 concise Vietnamese sentence on choosing the right band>\", ",
            "\"band_5_6\": [{\"word\": \"...\", \"pos\": \"adj|verb|noun|adv\", \"cefr\": \"B1\", \"meaning_vi\": \"...\", \"usage_note_vi\": \"<concise Vietnamese tip>\", \"example\": \"<short English sentence>\", \"collocations\": [\"...\", \"...\"]}], ",
            "\"band_65_75\": [...], ",
            "\"band_8_plus\": [...]}"
        );
        let user = if context.trim().is_empty() {
            format!("Target word: \"{word}\"")
        } else {
            format!("Target word: \"{word}\"\nContext sentence: \"{context}\"")
        };
        let content = self.chat(system, &user, 0.25)?;
        let json_str = extract_json_object(&content);
        serde_json::from_str(json_str)
            .map_err(|e| format!("Failed to parse synonym band report JSON ({e}): {content}"))
    }

    /// Evaluates a writing practice draft and returns 4-criteria scores, a native version, and Vietnamese feedback.
    pub fn evaluate_practice(
        &self,
        prompt: &str,
        draft: &str,
    ) -> Result<PracticeEvaluation, String> {
        let system = concat!(
            "You are an IELTS & Business English writing coach for Vietnamese learners. ",
            "Evaluate the user's draft against the prompt. ",
            "Return ONLY a valid JSON object (no markdown fences, no extra text) with exact keys: ",
            "{\"overall\": \"7.5 / 9.0\", \"cefr\": \"B2+\", ",
            "\"grammar\": \"7.0\", \"vocabulary\": \"7.5\", \"coherence\": \"8.0\", \"clarity\": \"8.0\", ",
            "\"native_version\": \"<rewritten natural native English version>\", ",
            "\"feedback_vi\": \"<2-3 concise sentences in Vietnamese explaining the key improvements, no emojis>\"}"
        );
        let user = format!("Prompt: {prompt}\n\nUser draft:\n{draft}");
        let content = self.chat(system, &user, 0.2)?;
        let json_str = extract_json_object(&content);
        serde_json::from_str(json_str)
            .map_err(|e| format!("Failed to parse evaluation JSON ({e}): {content}"))
    }

    fn chat(&self, system: &str, user: &str, temperature: f32) -> Result<String, String> {
        let url = format!("{}/chat/completions", self.config.base_url);
        let payload = serde_json::json!({
            "model": self.config.model,
            "stream": false,
            "temperature": temperature,
            "max_tokens": 2048,
            "messages": [
                { "role": "system", "content": system },
                { "role": "user", "content": user }
            ]
        });

        let response = self
            .agent
            .post(&url)
            .set("Authorization", &format!("Bearer {}", self.config.api_key))
            .set("Content-Type", "application/json")
            .set("Accept-Encoding", "identity")
            .send_json(payload)
            .map_err(|e| format!("AI HTTP request failed: {e}"))?;

        let raw_body = response
            .into_string()
            .map_err(|e| format!("Failed to read AI HTTP body: {e}"))?;

        let parsed: ChatCompletionResponse = serde_json::from_str(&raw_body).map_err(|e| {
            format!(
                "Failed to parse AI HTTP JSON ({e}): {}",
                &raw_body[..raw_body.len().min(300)]
            )
        })?;

        Ok(parsed
            .choices
            .into_iter()
            .next()
            .and_then(|c| c.message.content)
            .unwrap_or_default())
    }
}

fn tone_instruction(tone: &str) -> &'static str {
    match tone {
        "natural" => "Rewrite the following English text so it sounds fluent, idiomatic, and natural like a native speaker, while preserving the exact meaning.",
        "professional" => "Rewrite the following text into polished, clear professional business English.",
        "concise" => "Rewrite the following text to be sharper, shorter, and more concise without losing key information.",
        "expand" => "Expand and enrich the following text with clearer detail and smoother flow while staying faithful to the original idea.",
        "polite" => "Rewrite the following text to sound warmer, diplomatic, and more polite.",
        "ielts" => "Rewrite the following text into Band 8.0+ Academic / IELTS C1 English with strong cohesion and precise vocabulary.",
        "vietlish" => "The input may be Vietnamese or Vietnamese-influenced English (Vietlish). Translate and rewrite it into natural, idiomatic native English.",
        _ => "Improve the grammar, clarity, and naturalness of the following English text.",
    }
}

fn strip_think(raw: &str) -> &str {
    match raw.rfind("</think>") {
        Some(idx) => &raw[idx + "</think>".len()..],
        None => raw,
    }
}

fn extract_json_object(raw: &str) -> &str {
    let clean = strip_think(raw);
    if let (Some(start), Some(end)) = (clean.find('{'), clean.rfind('}')) {
        if start <= end {
            return &clean[start..=end];
        }
    }
    "{}"
}

/// Strips optional `<think>...</think>` blocks and markdown fences, returning the JSON array slice.
fn extract_json_array(raw: &str) -> &str {
    // Strip reasoning tags if present (e.g., `<think>...</think>`).
    let after_think = match raw.rfind("</think>") {
        Some(idx) => &raw[idx + "</think>".len()..],
        None => raw,
    };

    if let (Some(start), Some(end)) = (after_think.find('['), after_think.rfind(']')) {
        if start <= end {
            return &after_think[start..=end];
        }
    }
    "[]"
}

/// Finds the first occurrence of `needle` in `haystack` and returns `(char_start, char_end)`.
fn find_char_span(haystack: &str, needle: &str) -> Option<(usize, usize)> {
    let byte_idx = haystack.find(needle)?;
    let char_start = haystack[..byte_idx].chars().count();
    let char_len = needle.chars().count();
    Some((char_start, char_start + char_len))
}

fn load_dotenv_map() -> HashMap<String, String> {
    let mut map = HashMap::new();
    let mut search_roots = Vec::new();
    if let Ok(cwd) = std::env::current_dir() {
        search_roots.push(cwd);
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(parent) = exe.parent() {
            search_roots.push(parent.to_path_buf());
        }
    }

    for mut dir in search_roots {
        for _ in 0..4 {
            let candidate = dir.join(".env");
            if Path::new(&candidate).exists() {
                if let Ok(contents) = fs::read_to_string(&candidate) {
                    for line in contents.lines() {
                        let trimmed = line.trim();
                        if trimmed.is_empty() || trimmed.starts_with('#') {
                            continue;
                        }
                        if let Some((k, v)) = trimmed.split_once('=') {
                            let key = k.trim().to_string();
                            let val = v
                                .trim()
                                .trim_matches('"')
                                .trim_matches('\'')
                                .to_string();
                            map.insert(key, val);
                        }
                    }
                }
                return map;
            }
            if !dir.pop() {
                break;
            }
        }
    }

    map
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore]
    fn live_hermes_ai_catches_hard_semantic_errors() {
        let checker = AiGrammarChecker::from_env()
            .expect("HERMES_API_KEY must be set in env or .env for live AI test");

        let cases = [
            "When I arrived at the station, the train already left.",
            "Walking down the street, the trees looked beautiful.",
            "I love reading books I go to the library every week.",
        ];

        for sentence in cases {
            let issues = checker.check(sentence).expect("AI request failed");
            println!("=== {sentence} ===\n{issues:#?}\n");
            assert!(
                !issues.is_empty(),
                "Expected AI to catch semantic grammar error in: {sentence}"
            );
        }
    }
}
