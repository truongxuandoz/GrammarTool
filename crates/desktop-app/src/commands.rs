use crate::storage::{is_autostart_enabled, set_autostart, MistakeData, MistakeStore};
use grammar_engine::{
    AiGrammarChecker, GrammarEngine, GrammarIssue, PracticeEvaluation, RewriteVariant,
    SynonymBandReport, SynonymItem,
};
use overlay_app::{AppControls, WorkerCommand};
use serde::Serialize;
use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex};
use tauri::State;

pub struct BackendState {
    pub engine: Mutex<GrammarEngine>,
    pub ai: Option<Arc<AiGrammarChecker>>,
    pub controls: Arc<AppControls>,
    pub overlay_tx: Mutex<Sender<WorkerCommand>>,
    pub mistakes: MistakeStore,
}

#[derive(Debug, Serialize)]
pub struct AppSettingsDto {
    pub overlay_enabled: bool,
    pub ai_enabled: bool,
    pub ai_configured: bool,
    pub ai_model: String,
    pub autostart: bool,
    pub target_lang: String,
    pub excluded_langs: Vec<String>,
    pub ignored_words: Vec<String>,
}

/// Tier-1 offline grammar check (<2ms via harper-core + custom rules), respecting language & dictionary.
#[tauri::command]
pub fn check_grammar(text: String, state: State<'_, BackendState>) -> Vec<GrammarIssue> {
    let Ok(mut engine) = state.engine.lock() else {
        return Vec::new();
    };
    let target = state.controls.target_lang();
    let excluded = state.controls.excluded_langs();
    engine
        .check_with_options(&text, &target, &excluded)
        .into_iter()
        .filter(|i| !state.controls.is_ignored(&i.original_text))
        .collect()
}

/// Tier-2 deep semantic AI check (runs off the UI thread).
#[tauri::command]
pub async fn check_grammar_ai(
    text: String,
    state: State<'_, BackendState>,
) -> Result<Vec<GrammarIssue>, String> {
    if !state.controls.is_ai_enabled() {
        return Ok(Vec::new());
    }
    let Some(ai) = state.ai.clone() else {
        return Ok(Vec::new());
    };
    let controls = Arc::clone(&state.controls);

    tauri::async_runtime::spawn_blocking(move || {
        let target = controls.target_lang();
        let excluded = controls.excluded_langs();
        ai.check_with_options(&text, &target, &excluded).map(|list| {
            list.into_iter()
                .filter(|i| !controls.is_ignored(&i.original_text))
                .collect()
        })
    })
    .await
    .map_err(|e| format!("Task join error: {e}"))?
}

/// Explains a grammar fix in Vietnamese using the configured AI model.
#[tauri::command]
pub async fn explain_vietnamese(
    original: String,
    suggestion: String,
    context: String,
    state: State<'_, BackendState>,
) -> Result<String, String> {
    let Some(ai) = state.ai.clone() else {
        return Err("Chưa cấu hình HERMES_API_KEY trong file .env.".to_string());
    };
    tauri::async_runtime::spawn_blocking(move || {
        ai.explain_vietnamese(&original, &suggestion, &context)
    })
    .await
    .map_err(|e| format!("Task join error: {e}"))?
}

/// Rewrites text in the chosen tone (`professional`, `ielts`, `concise`, `vietlish`).
#[tauri::command]
pub async fn rewrite_text(
    text: String,
    tone: String,
    state: State<'_, BackendState>,
) -> Result<String, String> {
    let Some(ai) = state.ai.clone() else {
        return Err("Chưa cấu hình HERMES_API_KEY trong file .env.".to_string());
    };
    tauri::async_runtime::spawn_blocking(move || ai.rewrite(&text, &tone))
        .await
        .map_err(|e| format!("Task join error: {e}"))?
}

/// Generates 3 distinct AI rewrite options for the selected sentence or paragraph.
#[tauri::command]
pub async fn rewrite_variants(
    text: String,
    tone: String,
    state: State<'_, BackendState>,
) -> Result<Vec<RewriteVariant>, String> {
    let Some(ai) = state.ai.clone() else {
        return Err("Chưa cấu hình HERMES_API_KEY trong file .env.".to_string());
    };
    tauri::async_runtime::spawn_blocking(move || ai.rewrite_variants(&text, &tone))
        .await
        .map_err(|e| format!("Task join error: {e}"))?
}

/// Finds contextual synonyms for a highlighted word within its sentence context.
#[tauri::command]
pub async fn find_synonyms(
    word: String,
    context: String,
    state: State<'_, BackendState>,
) -> Result<Vec<SynonymItem>, String> {
    let Some(ai) = state.ai.clone() else {
        return Err("Chưa cấu hình HERMES_API_KEY trong file .env.".to_string());
    };
    tauri::async_runtime::spawn_blocking(move || ai.find_synonyms(&word, &context))
        .await
        .map_err(|e| format!("Task join error: {e}"))?
}

/// Compares synonyms for a word across IELTS Band 5-6, 6.5-7.5, and 8.0+ with usage guidance.
#[tauri::command]
pub async fn compare_synonyms_by_band(
    word: String,
    context: String,
    state: State<'_, BackendState>,
) -> Result<SynonymBandReport, String> {
    let Some(ai) = state.ai.clone() else {
        return Err("Chưa cấu hình HERMES_API_KEY trong file .env.".to_string());
    };
    tauri::async_runtime::spawn_blocking(move || ai.compare_synonyms_by_band(&word, &context))
        .await
        .map_err(|e| format!("Task join error: {e}"))?
}

/// Grades a Daily Writing Practice draft and returns scores + native version + Vietnamese feedback.
#[tauri::command]
pub async fn evaluate_practice(
    prompt: String,
    draft: String,
    state: State<'_, BackendState>,
) -> Result<PracticeEvaluation, String> {
    let Some(ai) = state.ai.clone() else {
        return Err("Chưa cấu hình HERMES_API_KEY trong file .env.".to_string());
    };
    tauri::async_runtime::spawn_blocking(move || ai.evaluate_practice(&prompt, &draft))
        .await
        .map_err(|e| format!("Task join error: {e}"))?
}

#[tauri::command]
pub fn record_mistake(
    category: String,
    original: String,
    replacement: String,
    state: State<'_, BackendState>,
) -> MistakeData {
    state.mistakes.record(category, original, replacement);
    state.mistakes.snapshot()
}

#[tauri::command]
pub fn get_mistake_stats(state: State<'_, BackendState>) -> MistakeData {
    state.mistakes.snapshot()
}

#[tauri::command]
pub fn get_settings(state: State<'_, BackendState>) -> AppSettingsDto {
    AppSettingsDto {
        overlay_enabled: state.controls.is_enabled(),
        ai_enabled: state.controls.is_ai_enabled(),
        ai_configured: state.ai.is_some(),
        ai_model: state
            .ai
            .as_ref()
            .map(|a| a.model_name().to_string())
            .unwrap_or_else(|| "Not configured".to_string()),
        autostart: is_autostart_enabled(),
        target_lang: state.controls.target_lang(),
        excluded_langs: state.controls.excluded_langs(),
        ignored_words: state.controls.list_ignored(),
    }
}

#[tauri::command]
pub fn set_target_lang(lang: String, state: State<'_, BackendState>) -> AppSettingsDto {
    state.controls.set_target_lang(lang);
    if let Ok(tx) = state.overlay_tx.lock() {
        let _ = tx.send(WorkerCommand::ForceRefresh);
    }
    get_settings(state)
}

#[tauri::command]
pub fn set_excluded_langs(langs: Vec<String>, state: State<'_, BackendState>) -> AppSettingsDto {
    state.controls.set_excluded_langs(langs);
    if let Ok(tx) = state.overlay_tx.lock() {
        let _ = tx.send(WorkerCommand::ForceRefresh);
    }
    get_settings(state)
}

#[tauri::command]
pub fn set_overlay_enabled(enabled: bool, state: State<'_, BackendState>) {
    state.controls.set_enabled(enabled);
    if let Ok(tx) = state.overlay_tx.lock() {
        let _ = tx.send(WorkerCommand::ForceRefresh);
    }
}

#[tauri::command]
pub fn set_ai_enabled(enabled: bool, state: State<'_, BackendState>) {
    state.controls.set_ai_enabled(enabled);
    if let Ok(tx) = state.overlay_tx.lock() {
        let _ = tx.send(WorkerCommand::ForceRefresh);
    }
}

#[tauri::command]
pub fn set_autostart_enabled(enabled: bool) {
    set_autostart(enabled);
}

#[tauri::command]
pub fn add_ignored_word(word: String, state: State<'_, BackendState>) -> Vec<String> {
    state.controls.add_ignored(&word);
    if let Ok(tx) = state.overlay_tx.lock() {
        let _ = tx.send(WorkerCommand::ForceRefresh);
    }
    state.controls.list_ignored()
}

#[tauri::command]
pub fn remove_ignored_word(word: String, state: State<'_, BackendState>) -> Vec<String> {
    state.controls.remove_ignored(&word);
    if let Ok(tx) = state.overlay_tx.lock() {
        let _ = tx.send(WorkerCommand::ForceRefresh);
    }
    state.controls.list_ignored()
}
