use grammar_engine::GrammarIssue;
use std::collections::HashSet;
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use win_uia::ScreenRect;

/// Custom Win32 message posted to the overlay window when grammar state updates.
pub const WM_APP_UPDATE: u32 = 0x8000 + 1; // WM_APP + 1
/// Custom Win32 message for System Tray icon callbacks.
pub const WM_APP_TRAY: u32 = 0x8000 + 2; // WM_APP + 2
/// Custom Win32 message posted when a Quick Rewrite finishes so the floating bar hides cleanly.
pub const WM_APP_REWRITE_DONE: u32 = 0x8000 + 3; // WM_APP + 3

/// An issue paired with its current physical screen bounding rectangles.
#[derive(Debug, Clone, PartialEq)]
pub struct RenderedIssue {
    pub issue: GrammarIssue,
    pub rects: Vec<ScreenRect>,
}

/// Snapshot of what the overlay should currently draw.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct OverlaySnapshot {
    pub active: bool,
    pub control_rect: Option<ScreenRect>,
    pub issues: Vec<RenderedIssue>,
}

/// Request sent from the Popup UI to the UIA worker thread.
#[derive(Debug, Clone)]
pub enum WorkerCommand {
    Replace {
        char_start: usize,
        char_end: usize,
        replacement: String,
    },
    IgnoreWord(String),
    QuickRewrite {
        tone: String,
        target_hwnd: isize,
    },
    ApplyQuickRewrite {
        target_hwnd: isize,
        text: String,
        prev_clip: Option<String>,
    },
    ForceRefresh,
}

/// Outcome of a Quick Rewrite AI request delivered back to the UI thread.
#[derive(Debug, Clone)]
pub enum QuickRewriteResult {
    Ready {
        target_hwnd: isize,
        rewritten: String,
        prev_clip: Option<String>,
    },
    Error(String),
}

/// Thread-safe shared state between the UIA worker thread and the Win32 UI thread.
pub type SharedSnapshot = Arc<Mutex<OverlaySnapshot>>;

/// Runtime toggles, language preferences, and persistent ignore dictionary shared across threads.
pub struct AppControls {
    pub enabled: AtomicBool,
    pub ai_enabled: AtomicBool,
    target_lang: Mutex<String>,
    excluded_langs: Mutex<Vec<String>>,
    ignored_words: Mutex<HashSet<String>>,
    ignore_file: Option<PathBuf>,
    lang_file: Option<PathBuf>,
}

impl AppControls {
    pub fn new() -> Arc<Self> {
        let base_dir = std::env::var("APPDATA")
            .ok()
            .map(|dir| PathBuf::from(dir).join("GrammarTool"));
        let ignore_file = base_dir.as_ref().map(|d| d.join("ignored.txt"));
        let lang_file = base_dir.as_ref().map(|d| d.join("langs.txt"));

        let mut set = HashSet::new();
        if let Some(path) = &ignore_file {
            if let Ok(content) = fs::read_to_string(path) {
                for line in content.lines() {
                    let w = line.trim().to_lowercase();
                    if !w.is_empty() {
                        set.insert(w);
                    }
                }
            }
        }

        let mut target_lang = "en-US".to_string();
        let mut excluded_langs = vec!["vi".to_string(), "ja".to_string(), "ko".to_string(), "zh".to_string()];

        if let Some(path) = &lang_file {
            if let Ok(content) = fs::read_to_string(path) {
                for line in content.lines() {
                    if let Some(val) = line.strip_prefix("target=") {
                        if !val.trim().is_empty() {
                            target_lang = val.trim().to_string();
                        }
                    } else if let Some(val) = line.strip_prefix("excluded=") {
                        excluded_langs = val
                            .split(',')
                            .map(|s| s.trim().to_string())
                            .filter(|s| !s.is_empty())
                            .collect();
                    }
                }
            }
        }

        Arc::new(Self {
            enabled: AtomicBool::new(true),
            ai_enabled: AtomicBool::new(true),
            target_lang: Mutex::new(target_lang),
            excluded_langs: Mutex::new(excluded_langs),
            ignored_words: Mutex::new(set),
            ignore_file,
            lang_file,
        })
    }

    pub fn target_lang(&self) -> String {
        self.target_lang
            .lock()
            .map(|g| g.clone())
            .unwrap_or_else(|_| "en-US".to_string())
    }

    pub fn set_target_lang(&self, lang: String) {
        if let Ok(mut g) = self.target_lang.lock() {
            *g = lang.clone();
        }
        // Automatically remove target language from excluded list so it actually gets checked.
        let base_code = lang.split('-').next().unwrap_or(&lang);
        if let Ok(mut ex) = self.excluded_langs.lock() {
            ex.retain(|l| l != base_code);
        }
        self.save_langs();
    }

    pub fn excluded_langs(&self) -> Vec<String> {
        self.excluded_langs
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default()
    }

    pub fn set_excluded_langs(&self, langs: Vec<String>) {
        if let Ok(mut g) = self.excluded_langs.lock() {
            *g = langs;
        }
        self.save_langs();
    }

    fn save_langs(&self) {
        if let Some(path) = &self.lang_file {
            if let Some(parent) = path.parent() {
                let _ = fs::create_dir_all(parent);
            }
            let content = format!(
                "target={}\nexcluded={}\n",
                self.target_lang(),
                self.excluded_langs().join(",")
            );
            let _ = fs::write(path, content);
        }
    }

    pub fn is_enabled(&self) -> bool {
        self.enabled.load(Ordering::Relaxed)
    }

    pub fn set_enabled(&self, val: bool) {
        self.enabled.store(val, Ordering::Relaxed);
    }

    pub fn toggle_enabled(&self) -> bool {
        let prev = self.enabled.fetch_xor(true, Ordering::Relaxed);
        !prev
    }

    pub fn is_ai_enabled(&self) -> bool {
        self.ai_enabled.load(Ordering::Relaxed)
    }

    pub fn set_ai_enabled(&self, val: bool) {
        self.ai_enabled.store(val, Ordering::Relaxed);
    }

    pub fn toggle_ai_enabled(&self) -> bool {
        let prev = self.ai_enabled.fetch_xor(true, Ordering::Relaxed);
        !prev
    }

    pub fn list_ignored(&self) -> Vec<String> {
        self.ignored_words
            .lock()
            .map(|g| {
                let mut list: Vec<String> = g.iter().cloned().collect();
                list.sort();
                list
            })
            .unwrap_or_default()
    }

    pub fn remove_ignored(&self, word: &str) {
        let key = word.trim().to_lowercase();
        let snapshot: Vec<String> = match self.ignored_words.lock() {
            Ok(mut g) => {
                g.remove(&key);
                let mut list: Vec<String> = g.iter().cloned().collect();
                list.sort();
                list
            }
            Err(_) => return,
        };
        if let Some(path) = &self.ignore_file {
            if let Some(parent) = path.parent() {
                let _ = fs::create_dir_all(parent);
            }
            let _ = fs::write(path, snapshot.join("\n"));
        }
    }

    pub fn is_ignored(&self, original_text: &str) -> bool {
        let key = original_text.trim().to_lowercase();
        self.ignored_words
            .lock()
            .map(|g| g.contains(&key))
            .unwrap_or(false)
    }

    pub fn add_ignored(&self, original_text: &str) {
        let key = original_text.trim().to_lowercase();
        if key.is_empty() {
            return;
        }
        let snapshot: Vec<String> = match self.ignored_words.lock() {
            Ok(mut g) => {
                g.insert(key);
                let mut list: Vec<String> = g.iter().cloned().collect();
                list.sort();
                list
            }
            Err(_) => return,
        };

        if let Some(path) = &self.ignore_file {
            if let Some(parent) = path.parent() {
                let _ = fs::create_dir_all(parent);
            }
            let _ = fs::write(path, snapshot.join("\n"));
        }
    }
}
