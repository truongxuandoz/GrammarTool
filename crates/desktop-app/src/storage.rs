use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::sync::Mutex;
use windows::core::{w, PCWSTR};
use windows::Win32::System::Registry::{
    RegCloseKey, RegDeleteValueW, RegOpenKeyExW, RegQueryValueExW, RegSetValueExW, HKEY,
    HKEY_CURRENT_USER, KEY_READ, KEY_WRITE, REG_SZ,
};

const RUN_REG_PATH: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const RUN_VALUE_NAME: PCWSTR = w!("GrammarTool");

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MistakeEntry {
    pub category: String,
    pub original: String,
    pub replacement: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct MistakeData {
    pub total_fixed: usize,
    pub category_counts: HashMap<String, usize>,
    pub recent: Vec<MistakeEntry>,
}

/// Persistent mistake notebook saved in `%APPDATA%\GrammarTool\mistakes.json`.
pub struct MistakeStore {
    data: Mutex<MistakeData>,
    path: Option<PathBuf>,
}

impl MistakeStore {
    pub fn load() -> Self {
        let path = std::env::var("APPDATA")
            .ok()
            .map(|dir| PathBuf::from(dir).join("GrammarTool").join("mistakes.json"));

        let data = path
            .as_ref()
            .and_then(|p| fs::read_to_string(p).ok())
            .and_then(|raw| serde_json::from_str::<MistakeData>(&raw).ok())
            .unwrap_or_default();

        Self {
            data: Mutex::new(data),
            path,
        }
    }

    pub fn record(&self, category: String, original: String, replacement: String) {
        let snapshot = match self.data.lock() {
            Ok(mut g) => {
                g.total_fixed += 1;
                *g.category_counts.entry(category.clone()).or_insert(0) += 1;
                g.recent.insert(
                    0,
                    MistakeEntry {
                        category,
                        original,
                        replacement,
                    },
                );
                g.recent.truncate(50);
                g.clone()
            }
            Err(_) => return,
        };

        if let Some(path) = &self.path {
            if let Some(parent) = path.parent() {
                let _ = fs::create_dir_all(parent);
            }
            if let Ok(json) = serde_json::to_string_pretty(&snapshot) {
                let _ = fs::write(path, json);
            }
        }
    }

    pub fn snapshot(&self) -> MistakeData {
        self.data.lock().map(|g| g.clone()).unwrap_or_default()
    }
}

pub fn is_autostart_enabled() -> bool {
    unsafe {
        let mut hkey = HKEY::default();
        if RegOpenKeyExW(HKEY_CURRENT_USER, RUN_REG_PATH, 0, KEY_READ, &mut hkey).is_err() {
            return false;
        }
        let exists = RegQueryValueExW(hkey, RUN_VALUE_NAME, None, None, None, None).is_ok();
        let _ = RegCloseKey(hkey);
        exists
    }
}

pub fn set_autostart(enable: bool) {
    unsafe {
        let mut hkey = HKEY::default();
        if RegOpenKeyExW(HKEY_CURRENT_USER, RUN_REG_PATH, 0, KEY_WRITE, &mut hkey).is_err() {
            return;
        }
        if enable {
            if let Ok(exe_path) = std::env::current_exe() {
                let value = format!("\"{}\"", exe_path.display());
                let wide: Vec<u16> = value.encode_utf16().chain(std::iter::once(0)).collect();
                let bytes =
                    std::slice::from_raw_parts(wide.as_ptr() as *const u8, wide.len() * 2);
                let _ = RegSetValueExW(hkey, RUN_VALUE_NAME, 0, REG_SZ, Some(bytes));
            }
        } else {
            let _ = RegDeleteValueW(hkey, RUN_VALUE_NAME);
        }
        let _ = RegCloseKey(hkey);
    }
}
