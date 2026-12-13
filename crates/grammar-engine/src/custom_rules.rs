use crate::GrammarIssue;

#[derive(Debug)]
struct WordToken {
    /// Start index in Unicode scalar values (chars).
    start: usize,
    /// Exclusive end index in Unicode scalar values (chars).
    end: usize,
    /// Original word text.
    text: String,
    /// Lowercased word text.
    lower: String,
    /// Sentence index (incremented on `.`, `!`, `?`, `\n`).
    sentence_idx: usize,
    /// True if first word of its sentence.
    at_sentence_start: bool,
    /// True if only whitespace separated the previous word from this word.
    adjacent_to_prev: bool,
    /// True if a comma appeared between the previous word and this word.
    comma_before: bool,
}

const MODALS: &[&str] = &[
    "can", "could", "will", "would", "shall", "should", "may", "might", "must", "to",
];

const SINGULAR_HEAD_NOUNS: &[&str] = &[
    "list",
    "box",
    "group",
    "pair",
    "set",
    "collection",
    "series",
    "pack",
    "bunch",
    "pile",
    "stack",
    "variety",
    "team",
    "family",
    "committee",
    "quality",
    "price",
    "cost",
    "result",
    "effect",
    "one",
    "each",
    "neither",
    "either",
];

const SINGULAR_INDEFINITE_PRONOUNS: &[&str] = &[
    "everyone",
    "everybody",
    "everything",
    "someone",
    "somebody",
    "something",
    "anyone",
    "anybody",
    "anything",
    "nobody",
    "nothing",
];

const UNCOUNTABLE_NOUNS: &[&str] = &[
    "advice",
    "information",
    "furniture",
    "equipment",
    "luggage",
    "baggage",
    "news",
    "research",
    "knowledge",
    "progress",
    "feedback",
    "software",
    "hardware",
    "traffic",
    "weather",
    "homework",
    "housework",
    "money",
    "music",
    "accommodation",
];

const UNCOUNTABLE_ADJ_ALLOWLIST: &[&str] = &[
    "good",
    "bad",
    "great",
    "useful",
    "helpful",
    "valuable",
    "important",
    "new",
    "old",
    "heavy",
    "nice",
    "big",
    "small",
    "more",
    "much",
    "little",
    "extra",
    "additional",
    "useful",
    "practical",
    "free",
    "honest",
    "quick",
    "brief",
    "detailed",
    "accurate",
    "reliable",
];

const COMMON_BARE_VERBS: &[&str] = &[
    "see", "hear", "meet", "work", "visit", "talk", "receive", "join", "learn", "go", "play",
    "read", "write", "come", "get", "make", "take", "have", "do", "be", "start", "build", "help",
    "speak", "watch", "travel", "hike", "run", "swim", "walk", "eat", "drink", "buy", "sell",
    "study", "teach", "find", "give", "keep", "know", "leave", "live", "look", "move", "open",
    "pay", "send", "show", "sit", "sleep", "spend", "stay", "try", "use", "wait", "win",
];

const PREPOSITIONS_BEFORE_OBJ_PRONOUN: &[&str] = &[
    "between", "for", "with", "to", "from", "of", "about", "at", "by", "without", "among",
];

const INDIRECT_Q_TRIGGERS: &[&str] = &[
    "tell", "know", "wonder", "wondering", "ask", "asked", "remember", "explain", "sure", "idea",
    "see", "understand",
];

const WH_WORDS: &[&str] = &["where", "what", "when", "why", "how", "who"];

/// Runs custom English grammar rules that complement `harper-core`.
pub fn check_custom_rules(text: &str, existing: &[GrammarIssue]) -> Vec<GrammarIssue> {
    let tokens = tokenize(text);
    if tokens.is_empty() {
        return Vec::new();
    }

    let mut extra = Vec::new();

    check_pronoun_subject_verb_agreement(&tokens, existing, &mut extra);
    check_head_noun_of_agreement(&tokens, existing, &mut extra);
    check_indefinite_pronoun_agreement(&tokens, existing, &mut extra);
    check_present_perfect_with_past_time(&tokens, existing, &mut extra);
    check_present_continuous_with_since_for(&tokens, existing, &mut extra);
    check_conditionals(&tokens, existing, &mut extra);
    check_uncountable_article(&tokens, existing, &mut extra);
    check_redundant_prepositions(&tokens, existing, &mut extra);
    check_gerund_after_preposition(&tokens, existing, &mut extra);
    check_object_pronoun_after_preposition(&tokens, existing, &mut extra);
    check_indirect_question_order(&tokens, existing, &mut extra);
    check_paired_conjunctions(&tokens, existing, &mut extra);
    check_parallelism_ing_and_to(&tokens, existing, &mut extra);
    check_sentence_capitalization(&tokens, existing, &mut extra);

    extra
}

/// 1a. Demonstrative & personal pronoun subject-verb agreement (`this are`, `she don't`, `they is`).
fn check_pronoun_subject_verb_agreement(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 1..tokens.len() {
        let prev = &tokens[i - 1];
        let curr = &tokens[i];
        if !curr.adjacent_to_prev {
            continue;
        }

        let prev_prev_is_modal = i >= 2
            && tokens[i - 1].adjacent_to_prev
            && MODALS.contains(&tokens[i - 2].lower.as_str());

        let suggestion: Option<(&str, &str)> = match (prev.lower.as_str(), curr.lower.as_str()) {
            ("this" | "that" | "he" | "she" | "it", "are") => Some((
                "is",
                "Singular subject does not agree with plural verb `are`.",
            )),
            ("this" | "that" | "he" | "she" | "it", "aren't") => Some((
                "isn't",
                "Singular subject does not agree with plural verb `aren't`.",
            )),
            ("this" | "that" | "he" | "she" | "it", "were") => Some((
                "was",
                "Singular subject usually takes `was` instead of `were`.",
            )),
            ("this" | "that" | "he" | "she" | "it", "weren't") => Some((
                "wasn't",
                "Singular subject usually takes `wasn't` instead of `weren't`.",
            )),
            ("this" | "that" | "he" | "she" | "it", "have") if !prev_prev_is_modal => Some((
                "has",
                "Singular subject takes `has` instead of `have`.",
            )),
            ("this" | "that" | "he" | "she" | "it", "do") if !prev_prev_is_modal => Some((
                "does",
                "Singular subject takes `does` instead of `do`.",
            )),
            ("this" | "that" | "he" | "she" | "it", "don't") => Some((
                "doesn't",
                "Third-person singular subject takes `doesn't` instead of `don't`.",
            )),
            ("these" | "those" | "they" | "we" | "you", "is") => Some((
                "are",
                "Plural/second-person subject does not agree with singular verb `is`.",
            )),
            ("these" | "those" | "they" | "we" | "you", "isn't") => Some((
                "aren't",
                "Plural/second-person subject does not agree with singular verb `isn't`.",
            )),
            ("these" | "those" | "they" | "we" | "you", "was") => Some((
                "were",
                "Plural/second-person subject takes `were` instead of `was`.",
            )),
            ("these" | "those" | "they" | "we" | "you", "wasn't") => Some((
                "weren't",
                "Plural/second-person subject takes `weren't` instead of `wasn't`.",
            )),
            ("these" | "those" | "they" | "we" | "you", "has") => Some((
                "have",
                "Plural/second-person subject takes `have` instead of `has`.",
            )),
            ("these" | "those" | "they" | "we" | "you", "does") => Some((
                "do",
                "Plural/second-person subject takes `do` instead of `does`.",
            )),
            ("these" | "those" | "they" | "we" | "you" | "i", "doesn't") => Some((
                "don't",
                "Use `don't` instead of `doesn't` with this subject.",
            )),
            ("i", "is" | "are") => Some(("am", "Use `am` with the pronoun `I`.")),
            ("i", "has") => Some(("have", "Use `have` with the pronoun `I`.")),
            ("i", "does") => Some(("do", "Use `do` with the pronoun `I`.")),
            _ => None,
        };

        if let Some((replacement, message)) = suggestion {
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: curr.start,
                    char_end: curr.end,
                    original_text: curr.text.clone(),
                    message: message.to_string(),
                    kind: "Agreement".to_string(),
                    suggestions: vec![match_case(replacement, &curr.text)],
                },
            );
        }
    }
}

/// 1b. Head noun agreement across `of`-phrase (`The list of items are` -> `is`).
fn check_head_noun_of_agreement(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 0..tokens.len() {
        let head = &tokens[i];
        if !SINGULAR_HEAD_NOUNS.contains(&head.lower.as_str()) {
            continue;
        }
        // Require `of` right after the head noun.
        let Some(of_tok) = tokens.get(i + 1) else {
            continue;
        };
        if of_tok.lower != "of" || of_tok.sentence_idx != head.sentence_idx {
            continue;
        }

        // Scan 1..=3 words after `of` for a plural verb (`are`, `were`, `have`, `aren't`, `weren't`).
        for offset in 2..=4 {
            let Some(verb) = tokens.get(i + offset) else {
                break;
            };
            if verb.sentence_idx != head.sentence_idx || verb.comma_before {
                break;
            }
            if let Some(repl) = singular_verb_for(&verb.lower) {
                push_if_unique(
                    extra,
                    existing,
                    GrammarIssue {
                        char_start: verb.start,
                        char_end: verb.end,
                        original_text: verb.text.clone(),
                        message: format!(
                            "The head noun `{}` is singular and requires `{}`.",
                            head.text, repl
                        ),
                        kind: "Agreement".to_string(),
                        suggestions: vec![match_case(repl, &verb.text)],
                    },
                );
                break;
            }
        }
    }
}

/// 1c. Indefinite singular pronouns (`Everyone ... have` -> `has`, `Nobody ... are` -> `is`).
fn check_indefinite_pronoun_agreement(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 0..tokens.len() {
        let pron = &tokens[i];
        if !SINGULAR_INDEFINITE_PRONOUNS.contains(&pron.lower.as_str()) {
            continue;
        }
        // Look ahead up to 5 tokens in the same sentence for a plural verb.
        for offset in 1..=5 {
            let Some(verb) = tokens.get(i + offset) else {
                break;
            };
            if verb.sentence_idx != pron.sentence_idx || verb.comma_before {
                break;
            }
            if matches!(
                verb.lower.as_str(),
                "and" | "or" | "but" | "who" | "that" | "which" | "will" | "would" | "can" | "could" | "should" | "must"
            ) {
                break;
            }
            if let Some(repl) = singular_verb_for(&verb.lower) {
                push_if_unique(
                    extra,
                    existing,
                    GrammarIssue {
                        char_start: verb.start,
                        char_end: verb.end,
                        original_text: verb.text.clone(),
                        message: format!(
                            "Indefinite pronoun `{}` is singular and takes `{}`.",
                            pron.text, repl
                        ),
                        kind: "Agreement".to_string(),
                        suggestions: vec![match_case(repl, &verb.text)],
                    },
                );
                break;
            }
        }
    }
}

/// 2a. Present perfect (`have/has + V3`) combined with a definite past time marker (`yesterday`, `ago`, `last ...`).
fn check_present_perfect_with_past_time(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 0..tokens.len() {
        let aux = &tokens[i];
        if aux.lower != "have" && aux.lower != "has" {
            continue;
        }
        let Some(participle) = tokens.get(i + 1) else {
            continue;
        };
        if !participle.adjacent_to_prev || participle.sentence_idx != aux.sentence_idx {
            continue;
        }
        // Heuristic: participle is either irregular common V3 or ends with `ed`/`en`.
        if !is_likely_past_participle(&participle.lower) {
            continue;
        }

        // Check if the same sentence contains a definite past marker.
        let mut has_past_marker = false;
        for j in (i + 2)..tokens.len() {
            let t = &tokens[j];
            if t.sentence_idx != aux.sentence_idx {
                break;
            }
            if t.lower == "yesterday" || t.lower == "ago" {
                has_past_marker = true;
                break;
            }
            if t.lower == "last" {
                if let Some(next) = tokens.get(j + 1) {
                    if matches!(
                        next.lower.as_str(),
                        "night"
                            | "week"
                            | "month"
                            | "year"
                            | "monday"
                            | "tuesday"
                            | "wednesday"
                            | "thursday"
                            | "friday"
                            | "saturday"
                            | "sunday"
                            | "summer"
                            | "winter"
                    ) {
                        has_past_marker = true;
                        break;
                    }
                }
            }
        }

        if has_past_marker {
            let simple_past = past_participle_to_simple_past(&participle.lower);
            let suggestions = match simple_past {
                Some(sp) => vec![match_case(sp, &aux.text)],
                None => vec![participle.text.clone()],
            };
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: aux.start,
                    char_end: participle.end,
                    original_text: format!("{} {}", aux.text, participle.text),
                    message: "Use the simple past tense instead of present perfect with a specific past time marker.".to_string(),
                    kind: "Tense".to_string(),
                    suggestions,
                },
            );
        }
    }
}

/// 2c. Present continuous (`am/is/are + V-ing`) with `since` or `for <duration>` -> Present perfect continuous.
fn check_present_continuous_with_since_for(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 0..tokens.len() {
        let aux = &tokens[i];
        if !matches!(aux.lower.as_str(), "am" | "is" | "are") {
            continue;
        }
        let Some(ving) = tokens.get(i + 1) else {
            continue;
        };
        if !ving.adjacent_to_prev
            || ving.sentence_idx != aux.sentence_idx
            || !ving.lower.ends_with("ing")
            || ving.lower.len() <= 4
        {
            continue;
        }

        let mut has_duration = false;
        for j in (i + 2)..tokens.len() {
            let t = &tokens[j];
            if t.sentence_idx != aux.sentence_idx {
                break;
            }
            if t.lower == "since" {
                has_duration = true;
                break;
            }
        }

        if has_duration {
            let repl = if aux.lower == "is" {
                format!("has been {}", ving.text)
            } else {
                format!("have been {}", ving.text)
            };
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: aux.start,
                    char_end: ving.end,
                    original_text: format!("{} {}", aux.text, ving.text),
                    message: "Use present perfect continuous (`has/have been + V-ing`) for actions continuing from the past until now.".to_string(),
                    kind: "Tense".to_string(),
                    suggestions: vec![match_case(&repl, &aux.text)],
                },
            );
        }
    }
}

/// 3. Conditionals: Type 3 (`If ... would have` -> `had`) and Type 1 (`If ... will` -> present simple).
fn check_conditionals(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 0..tokens.len() {
        if tokens[i].lower != "if" {
            continue;
        }
        let sent = tokens[i].sentence_idx;
        // Scan up to 4 tokens after `if` before any comma.
        for offset in 1..=4 {
            let Some(t) = tokens.get(i + offset) else {
                break;
            };
            if t.sentence_idx != sent || t.comma_before {
                break;
            }

            // Type 3: `if <subj> would have`
            if t.lower == "would" {
                if let Some(next) = tokens.get(i + offset + 1) {
                    if next.lower == "have" && next.adjacent_to_prev && next.sentence_idx == sent {
                        push_if_unique(
                            extra,
                            existing,
                            GrammarIssue {
                                char_start: t.start,
                                char_end: next.end,
                                original_text: format!("{} {}", t.text, next.text),
                                message: "Do not use `would have` in the `if`-clause of a 3rd conditional; use `had`.".to_string(),
                                kind: "Conditional".to_string(),
                                suggestions: vec!["had".to_string()],
                            },
                        );
                        break;
                    }
                }
            }

            // Type 1: `if <subj> will <verb>`
            if t.lower == "will" {
                push_if_unique(
                    extra,
                    existing,
                    GrammarIssue {
                        char_start: t.start,
                        char_end: t.end,
                        original_text: t.text.clone(),
                        message: "Avoid `will` in the `if`-clause of a 1st conditional; use the present simple tense.".to_string(),
                        kind: "Conditional".to_string(),
                        suggestions: vec!["<remove>".to_string()],
                    },
                );
                break;
            }
        }
    }
}

/// 4a. Indefinite article `a`/`an` before an uncountable noun (`a good advice`, `an information`).
fn check_uncountable_article(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 0..tokens.len() {
        let art = &tokens[i];
        if art.lower != "a" && art.lower != "an" {
            continue;
        }
        let Some(next1) = tokens.get(i + 1) else {
            continue;
        };
        if !next1.adjacent_to_prev || next1.sentence_idx != art.sentence_idx {
            continue;
        }

        let uncountable_match = if UNCOUNTABLE_NOUNS.contains(&next1.lower.as_str()) {
            Some(next1.text.as_str())
        } else if UNCOUNTABLE_ADJ_ALLOWLIST.contains(&next1.lower.as_str()) {
            tokens
                .get(i + 2)
                .filter(|n2| {
                    n2.adjacent_to_prev
                        && n2.sentence_idx == art.sentence_idx
                        && UNCOUNTABLE_NOUNS.contains(&n2.lower.as_str())
                })
                .map(|n2| n2.text.as_str())
        } else {
            None
        };

        if let Some(noun) = uncountable_match {
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: art.start,
                    char_end: art.end,
                    original_text: art.text.clone(),
                    message: format!(
                        "`{noun}` is an uncountable noun and should not take the indefinite article `{}`.",
                        art.text
                    ),
                    kind: "Article".to_string(),
                    suggestions: vec![match_case("some", &art.text), "<remove>".to_string()],
                },
            );
        }
    }
}

/// 4c. Redundant preposition immediately after a transitive verb (`discussed about`, `married with`).
fn check_redundant_prepositions(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 1..tokens.len() {
        let verb = &tokens[i - 1];
        let prep = &tokens[i];
        if !prep.adjacent_to_prev || prep.sentence_idx != verb.sentence_idx {
            continue;
        }

        let is_redundant = matches!(
            (verb.lower.as_str(), prep.lower.as_str()),
            ("discuss" | "discusses" | "discussed" | "discussing", "about")
                | ("mention" | "mentions" | "mentioned" | "mentioning", "about")
                | ("explain" | "explains" | "explained" | "explaining", "about")
                | ("describe" | "describes" | "described" | "describing", "about")
                | ("emphasize" | "emphasizes" | "emphasized" | "emphasizing", "on")
                | ("approach" | "approaches" | "approached" | "approaching", "to")
                | ("comprise" | "comprises" | "comprised", "of")
                | ("marry" | "marries" | "married", "with")
                | ("return" | "returns" | "returned" | "returning", "back")
                | ("repeat" | "repeats" | "repeated" | "repeating", "again")
        );

        if is_redundant {
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: prep.start,
                    char_end: prep.end,
                    original_text: prep.text.clone(),
                    message: format!(
                        "Redundant word `{}` after `{}`; remove it.",
                        prep.text, verb.text
                    ),
                    kind: "Preposition".to_string(),
                    suggestions: vec!["<remove>".to_string()],
                },
            );
        }
    }
}

/// 4d. Bare infinitive instead of gerund after prepositional phrases (`look forward to see` -> `seeing`).
fn check_gerund_after_preposition(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 2..tokens.len() {
        let t0 = &tokens[i - 2];
        let t1 = &tokens[i - 1];
        let verb = &tokens[i];
        if !t1.adjacent_to_prev || !verb.adjacent_to_prev || verb.sentence_idx != t0.sentence_idx {
            continue;
        }

        let is_to_gerund_phrase = matches!(
            (t0.lower.as_str(), t1.lower.as_str()),
            ("forward", "to")
                | ("accustomed", "to")
                | ("committed", "to")
                | ("dedicated", "to")
                | ("object", "to")
                | ("objected", "to")
        );

        if is_to_gerund_phrase && COMMON_BARE_VERBS.contains(&verb.lower.as_str()) {
            let gerund = to_gerund(&verb.lower);
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: verb.start,
                    char_end: verb.end,
                    original_text: verb.text.clone(),
                    message: format!(
                        "Use the gerund (`{gerund}`) after `{} to`.",
                        t0.text
                    ),
                    kind: "Grammar".to_string(),
                    suggestions: vec![match_case(&gerund, &verb.text)],
                },
            );
        }
    }
}

/// 4e. Subject pronoun `I` instead of object pronoun `me` after a preposition (`between you and I`).
fn check_object_pronoun_after_preposition(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 3..tokens.len() {
        let prep = &tokens[i - 3];
        let mid = &tokens[i - 2];
        let conj = &tokens[i - 1];
        let pron = &tokens[i];

        if !mid.adjacent_to_prev
            || !conj.adjacent_to_prev
            || !pron.adjacent_to_prev
            || pron.sentence_idx != prep.sentence_idx
        {
            continue;
        }

        if PREPOSITIONS_BEFORE_OBJ_PRONOUN.contains(&prep.lower.as_str())
            && (conj.lower == "and" || conj.lower == "or")
            && pron.lower == "i"
        {
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: pron.start,
                    char_end: pron.end,
                    original_text: pron.text.clone(),
                    message: format!(
                        "Use the object pronoun `me` instead of `I` after the preposition `{}`.",
                        prep.text
                    ),
                    kind: "Pronoun".to_string(),
                    suggestions: vec!["me".to_string()],
                },
            );
        }
    }
}

/// 5a. Inverted auxiliary in indirect questions (`tell me where is the nearest bank`).
fn check_indirect_question_order(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 0..tokens.len() {
        if !WH_WORDS.contains(&tokens[i].lower.as_str()) {
            continue;
        }
        let wh = &tokens[i];
        let Some(aux) = tokens.get(i + 1) else {
            continue;
        };
        if !aux.adjacent_to_prev
            || aux.sentence_idx != wh.sentence_idx
            || !matches!(aux.lower.as_str(), "is" | "are" | "was" | "were" | "does" | "do" | "did")
        {
            continue;
        }

        // Check that a trigger verb appeared within the previous 3 words of the same sentence.
        let has_trigger = (1..=3).any(|back| {
            i >= back
                && tokens[i - back].sentence_idx == wh.sentence_idx
                && INDIRECT_Q_TRIGGERS.contains(&tokens[i - back].lower.as_str())
        });
        // Make sure there is a subject after the auxiliary (e.g., `where is the bank`).
        let has_subject_after = tokens
            .get(i + 2)
            .map(|t| t.sentence_idx == wh.sentence_idx && t.adjacent_to_prev)
            .unwrap_or(false);

        if has_trigger && has_subject_after {
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: wh.start,
                    char_end: aux.end,
                    original_text: format!("{} {}", wh.text, aux.text),
                    message: "In an indirect question, use statement word order (subject before verb) instead of inverting the auxiliary.".to_string(),
                    kind: "Syntax".to_string(),
                    suggestions: Vec::new(),
                },
            );
        }
    }
}

/// 5b. Redundant paired conjunctions (`Although ... but`, `Because ... so`).
fn check_paired_conjunctions(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 0..tokens.len() {
        let opener = &tokens[i];
        let forbidden = match opener.lower.as_str() {
            "although" | "though" => "but",
            "because" => "so",
            _ => continue,
        };
        let sent = opener.sentence_idx;
        for j in (i + 2)..tokens.len() {
            let t = &tokens[j];
            if t.sentence_idx != sent {
                break;
            }
            if t.lower == forbidden {
                push_if_unique(
                    extra,
                    existing,
                    GrammarIssue {
                        char_start: t.start,
                        char_end: t.end,
                        original_text: t.text.clone(),
                        message: format!(
                            "Do not use `{}` together with `{}` in the same sentence.",
                            t.text, opener.text
                        ),
                        kind: "Syntax".to_string(),
                        suggestions: vec!["<remove>".to_string()],
                    },
                );
                break;
            }
        }
    }
}

/// 5c. Parallelism in gerund lists (`reading, swimming, and to hike` -> `hiking`).
fn check_parallelism_ing_and_to(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    for i in 3..tokens.len() {
        let w1 = &tokens[i - 3];
        let w2 = &tokens[i - 2];
        let and_tok = &tokens[i - 1];
        let to_tok = &tokens[i];
        let Some(verb) = tokens.get(i + 1) else {
            continue;
        };

        if verb.sentence_idx != w1.sentence_idx || !verb.adjacent_to_prev {
            continue;
        }

        if w1.lower.ends_with("ing")
            && w2.lower.ends_with("ing")
            && w2.comma_before
            && and_tok.lower == "and"
            && to_tok.lower == "to"
            && COMMON_BARE_VERBS.contains(&verb.lower.as_str())
        {
            let gerund = to_gerund(&verb.lower);
            push_if_unique(
                extra,
                existing,
                GrammarIssue {
                    char_start: to_tok.start,
                    char_end: verb.end,
                    original_text: format!("{} {}", to_tok.text, verb.text),
                    message: format!(
                        "Maintain parallel structure in the list by using `{gerund}`."
                    ),
                    kind: "Parallelism".to_string(),
                    suggestions: vec![gerund],
                },
            );
        }
    }
}

/// Sentence-start capitalization for short sentences (2+ words).
fn check_sentence_capitalization(
    tokens: &[WordToken],
    existing: &[GrammarIssue],
    extra: &mut Vec<GrammarIssue>,
) {
    if tokens.len() < 2 {
        return;
    }
    for tok in tokens {
        if !tok.at_sentence_start {
            continue;
        }
        let mut chars = tok.text.chars();
        if let Some(first) = chars.next() {
            if first.is_ascii_lowercase()
                && tok
                    .text
                    .chars()
                    .all(|c| c.is_ascii_alphabetic() || c == '\'')
            {
                let capitalized = format!("{}{}", first.to_ascii_uppercase(), chars.as_str());
                push_if_unique(
                    extra,
                    existing,
                    GrammarIssue {
                        char_start: tok.start,
                        char_end: tok.end,
                        original_text: tok.text.clone(),
                        message: "This sentence does not start with a capital letter.".to_string(),
                        kind: "Capitalization".to_string(),
                        suggestions: vec![capitalized],
                    },
                );
            }
        }
    }
}

fn singular_verb_for(lower: &str) -> Option<&'static str> {
    match lower {
        "are" => Some("is"),
        "aren't" => Some("isn't"),
        "were" => Some("was"),
        "weren't" => Some("wasn't"),
        "have" => Some("has"),
        "do" => Some("does"),
        "don't" => Some("doesn't"),
        _ => None,
    }
}

fn is_likely_past_participle(lower: &str) -> bool {
    matches!(
        lower,
        "seen"
            | "been"
            | "gone"
            | "done"
            | "taken"
            | "given"
            | "written"
            | "eaten"
            | "spoken"
            | "broken"
            | "chosen"
            | "driven"
            | "fallen"
            | "known"
            | "shown"
            | "met"
            | "bought"
            | "brought"
            | "sent"
            | "made"
            | "said"
            | "told"
            | "found"
            | "heard"
            | "left"
            | "lost"
            | "paid"
            | "read"
            | "sold"
            | "spent"
            | "won"
            | "had"
    ) || (lower.ends_with("ed") && lower.len() > 3)
}

fn past_participle_to_simple_past(lower: &str) -> Option<&'static str> {
    match lower {
        "seen" => Some("saw"),
        "gone" => Some("went"),
        "done" => Some("did"),
        "taken" => Some("took"),
        "given" => Some("gave"),
        "written" => Some("wrote"),
        "eaten" => Some("ate"),
        "spoken" => Some("spoke"),
        "broken" => Some("broke"),
        "chosen" => Some("chose"),
        "driven" => Some("drove"),
        "fallen" => Some("fell"),
        "known" => Some("knew"),
        "shown" => Some("showed"),
        _ => None,
    }
}

fn to_gerund(verb: &str) -> String {
    match verb {
        "be" => "being".to_string(),
        "see" => "seeing".to_string(),
        "run" => "running".to_string(),
        "swim" => "swimming".to_string(),
        "sit" => "sitting".to_string(),
        "get" => "getting".to_string(),
        _ if verb.ends_with('e') && !verb.ends_with("ee") => {
            format!("{}ing", &verb[..verb.len() - 1])
        }
        _ => format!("{verb}ing"),
    }
}

fn push_if_unique(extra: &mut Vec<GrammarIssue>, existing: &[GrammarIssue], issue: GrammarIssue) {
    let overlaps = |list: &[GrammarIssue]| {
        list.iter()
            .any(|i| issue.char_start < i.char_end && issue.char_end > i.char_start)
    };
    if !overlaps(existing) && !overlaps(extra) {
        extra.push(issue);
    }
}

fn match_case(replacement: &str, original: &str) -> String {
    if original
        .chars()
        .all(|c| !c.is_alphabetic() || c.is_uppercase())
    {
        return replacement.to_uppercase();
    }
    if original
        .chars()
        .next()
        .map(|c| c.is_uppercase())
        .unwrap_or(false)
    {
        let mut chars = replacement.chars();
        if let Some(first) = chars.next() {
            return format!("{}{}", first.to_uppercase(), chars.as_str());
        }
    }
    replacement.to_string()
}

fn tokenize(text: &str) -> Vec<WordToken> {
    let chars: Vec<char> = text.chars().collect();
    let mut tokens = Vec::new();
    let mut i = 0;
    let mut sentence_idx = 0usize;
    let mut sentence_start = true;
    let mut saw_only_spaces_since_prev = false;
    let mut comma_before = false;

    while i < chars.len() {
        let ch = chars[i];
        if ch.is_alphabetic() {
            let start = i;
            i += 1;
            while i < chars.len()
                && (chars[i].is_alphabetic()
                    || (chars[i] == '\''
                        && i + 1 < chars.len()
                        && chars[i + 1].is_alphabetic()))
            {
                i += 1;
            }
            let word: String = chars[start..i].iter().collect();
            let lower = word.to_lowercase();
            tokens.push(WordToken {
                start,
                end: i,
                text: word,
                lower,
                sentence_idx,
                at_sentence_start: sentence_start,
                adjacent_to_prev: saw_only_spaces_since_prev,
                comma_before,
            });
            sentence_start = false;
            saw_only_spaces_since_prev = true;
            comma_before = false;
        } else {
            if matches!(ch, '.' | '!' | '?' | '\n' | '\r') {
                if !sentence_start {
                    sentence_idx += 1;
                }
                sentence_start = true;
                saw_only_spaces_since_prev = false;
                comma_before = false;
            } else if ch == ',' {
                comma_before = true;
                saw_only_spaces_since_prev = false;
            } else if !ch.is_whitespace() {
                saw_only_spaces_since_prev = false;
            }
            i += 1;
        }
    }

    tokens
}
