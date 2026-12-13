#![windows_subsystem = "windows"]

mod commands;
mod storage;

use commands::BackendState;
use grammar_engine::{AiGrammarChecker, GrammarEngine};
use overlay_app::{spawn_embedded_overlay, AppControls, WorkerCommand};
use std::sync::{Arc, Mutex};
use storage::MistakeStore;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{Manager, WindowEvent};

fn main() {
    let controls = AppControls::new();
    let overlay_tx = spawn_embedded_overlay(Arc::clone(&controls));

    let backend = BackendState {
        engine: Mutex::new(GrammarEngine::new()),
        ai: AiGrammarChecker::from_env().map(Arc::new),
        controls: Arc::clone(&controls),
        overlay_tx: Mutex::new(overlay_tx),
        mistakes: MistakeStore::load(),
    };

    tauri::Builder::default()
        .manage(backend)
        .setup(|app| {
            // System Tray with Open / Toggle Overlay / Exit
            let open_item = MenuItem::with_id(app, "open", "Open GrammarTool", true, None::<&str>)?;
            let toggle_item =
                MenuItem::with_id(app, "toggle", "Pause / Resume Overlay", true, None::<&str>)?;
            let quit_item = MenuItem::with_id(app, "quit", "Exit", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&open_item, &toggle_item, &quit_item])?;

            let _tray = TrayIconBuilder::new()
                .icon(app.default_window_icon().cloned().unwrap())
                .tooltip("GrammarTool — Click to open")
                .menu(&menu)
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "open" => {
                        if let Some(win) = app.get_webview_window("main") {
                            let _ = win.show();
                            let _ = win.set_focus();
                        }
                    }
                    "toggle" => {
                        let state = app.state::<BackendState>();
                        state.controls.toggle_enabled();
                        if let Ok(tx) = state.overlay_tx.lock() {
                            let _ = tx.send(WorkerCommand::ForceRefresh);
                        };
                    }
                    "quit" => {
                        app.exit(0);
                    }
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        let app = tray.app_handle();
                        if let Some(win) = app.get_webview_window("main") {
                            let _ = win.show();
                            let _ = win.set_focus();
                        }
                    }
                })
                .build(app)?;

            Ok(())
        })
        // Hide to System Tray on close so Word/Chrome overlay keeps running seamlessly.
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                let _ = window.hide();
                api.prevent_close();
            }
        })
        .invoke_handler(tauri::generate_handler![
            commands::check_grammar,
            commands::check_grammar_ai,
            commands::explain_vietnamese,
            commands::rewrite_text,
            commands::rewrite_variants,
            commands::find_synonyms,
            commands::compare_synonyms_by_band,
            commands::evaluate_practice,
            commands::record_mistake,
            commands::get_mistake_stats,
            commands::get_settings,
            commands::set_overlay_enabled,
            commands::set_ai_enabled,
            commands::set_autostart_enabled,
            commands::set_target_lang,
            commands::set_excluded_langs,
            commands::add_ignored_word,
            commands::remove_ignored_word,
        ])
        .run(tauri::generate_context!())
        .expect("error while running GrammarTool desktop app");
}
