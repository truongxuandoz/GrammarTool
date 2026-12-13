use crate::quick_rewrite::publish_rewrite_result;
use crate::state::{
    AppControls, OverlaySnapshot, QuickRewriteResult, RenderedIssue, SharedSnapshot, WorkerCommand,
    WM_APP_REWRITE_DONE, WM_APP_UPDATE,
};
use grammar_engine::{AiGrammarChecker, GrammarEngine, GrammarIssue};
use std::sync::mpsc::{self, Receiver};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};
use win_uia::UiaReader;
use windows::Win32::Foundation::{HWND, LPARAM, WPARAM};
use windows::Win32::UI::WindowsAndMessaging::PostMessageW;

/// Debounce delay after the user stops typing before sending text to Tier-2 AI.
const AI_DEBOUNCE: Duration = Duration::from_millis(900);

/// Spawns the background thread that polls Windows UIA, runs Tier-1 (`harper-core` + custom rules),
/// dispatches debounced Tier-2 AI checks, filters ignored words, and executes click-to-replace.
pub fn spawn_worker(
    overlay_hwnd_raw: isize,
    shared: SharedSnapshot,
    controls: Arc<AppControls>,
    cmd_rx: Receiver<WorkerCommand>,
) {
    let ai_controls = Arc::clone(&controls);
    let (ai_req_tx, ai_res_rx) = match AiGrammarChecker::from_env() {
        Some(ai_checker) => {
            let (req_tx, req_rx) = mpsc::channel::<(u64, String)>();
            let (res_tx, res_rx) = mpsc::channel::<(u64, Vec<GrammarIssue>)>();

            thread::spawn(move || {
                while let Ok((mut gen, mut text)) = req_rx.recv() {
                    while let Ok((newer_gen, newer_text)) = req_rx.try_recv() {
                        gen = newer_gen;
                        text = newer_text;
                    }
                    let target = ai_controls.target_lang();
                    let excluded = ai_controls.excluded_langs();
                    if let Ok(issues) = ai_checker.check_with_options(&text, &target, &excluded) {
                        let _ = res_tx.send((gen, issues));
                    }
                }
            });

            (Some(req_tx), Some(res_rx))
        }
        None => (None, None),
    };

    thread::spawn(move || {
        let mut engine = GrammarEngine::new();
        let reader = match UiaReader::new() {
            Ok(r) => r,
            Err(e) => {
                eprintln!("[worker] Failed to initialize UIA: {e}");
                return;
            }
        };

        let mut last_text = String::new();
        let mut generation: u64 = 0;
        let mut last_change_at = Instant::now();
        let mut ai_dispatched = true;

        let mut tier1_issues: Vec<GrammarIssue> = Vec::new();
        let mut tier2_issues: Vec<GrammarIssue> = Vec::new();
        let mut last_snapshot = OverlaySnapshot::default();
        let mut empty_ticks: u32 = 0;

        loop {
            // 1. Handle UI commands (click-to-replace, ignore word, force refresh).
            let mut did_replace = false;
            while let Ok(cmd) = cmd_rx.try_recv() {
                match cmd {
                    WorkerCommand::Replace {
                        char_start,
                        char_end,
                        replacement,
                    } => {
                        if reader
                            .replace_span(char_start, char_end, &replacement)
                            .is_ok()
                        {
                            did_replace = true;
                            last_text.clear();
                        }
                    }
                    WorkerCommand::IgnoreWord(word) => {
                        controls.add_ignored(&word);
                    }
                    WorkerCommand::QuickRewrite { tone, target_hwnd } => {
                        let uia_selected = reader.get_selected_text();
                        let hwnd_raw = overlay_hwnd_raw;
                        thread::spawn(move || {
                            let captured = match uia_selected {
                                Some(text) => Some((text, None)),
                                None => win_uia::grab_selected_text(target_hwnd),
                            };

                            let outcome = match (AiGrammarChecker::from_env(), captured) {
                                (None, _) => QuickRewriteResult::Error(
                                    "Chua cau hinh HERMES_API_KEY trong file .env.".to_string(),
                                ),
                                (_, None) => QuickRewriteResult::Error(
                                    "Khong doc duoc doan van dang boi den. Hay thu boi den lai."
                                        .to_string(),
                                ),
                                (Some(ai), Some((selected, prev_clip))) => {
                                    match ai.rewrite(&selected, &tone) {
                                        Ok(rewritten) if !rewritten.trim().is_empty() => {
                                            QuickRewriteResult::Ready {
                                                target_hwnd,
                                                rewritten: rewritten.trim().to_string(),
                                                prev_clip,
                                            }
                                        }
                                        Ok(_) => QuickRewriteResult::Error(
                                            "AI khong tra ve noi dung viet lai.".to_string(),
                                        ),
                                        Err(err) => QuickRewriteResult::Error(err),
                                    }
                                }
                            };

                            publish_rewrite_result(outcome);
                            unsafe {
                                let hwnd = HWND(hwnd_raw as *mut _);
                                let _ = PostMessageW(
                                    hwnd,
                                    WM_APP_REWRITE_DONE,
                                    WPARAM(0),
                                    LPARAM(0),
                                );
                            }
                        });
                    }
                    WorkerCommand::ApplyQuickRewrite {
                        target_hwnd,
                        text,
                        prev_clip,
                    } => {
                        thread::spawn(move || {
                            win_uia::paste_replacement_text(target_hwnd, &text, prev_clip);
                        });
                    }
                    WorkerCommand::ForceRefresh => {
                        last_text.clear();
                        if !controls.is_ai_enabled() {
                            tier2_issues.clear();
                        } else {
                            ai_dispatched = false;
                        }
                    }
                }
            }
            if did_replace {
                thread::sleep(Duration::from_millis(80));
            }

            // 2. If paused via System Tray, clear overlay and sleep lightly.
            if !controls.is_enabled() {
                if last_snapshot.active {
                    last_snapshot = OverlaySnapshot::default();
                    if let Ok(mut guard) = shared.lock() {
                        *guard = OverlaySnapshot::default();
                    }
                    unsafe {
                        let hwnd = HWND(overlay_hwnd_raw as *mut _);
                        let _ = PostMessageW(hwnd, WM_APP_UPDATE, WPARAM(0), LPARAM(0));
                    }
                }
                thread::sleep(Duration::from_millis(250));
                continue;
            }

            // 3. Receive completed Tier-2 AI results matching the current generation.
            if let Some(rx) = &ai_res_rx {
                while let Ok((res_gen, issues)) = rx.try_recv() {
                    if res_gen == generation && controls.is_ai_enabled() {
                        tier2_issues = issues;
                    }
                }
            }

            // 4. Read currently focused editable control.
            let new_snapshot = match reader.read_focused_text() {
                Ok(Some(ctx)) => {
                    empty_ticks = 0;

                    if ctx.text != last_text {
                        last_text = ctx.text.clone();
                        generation = generation.wrapping_add(1);
                        last_change_at = Instant::now();
                        ai_dispatched = false;
                        let target = controls.target_lang();
                        let excluded = controls.excluded_langs();
                        tier1_issues = engine.check_with_options(&ctx.text, &target, &excluded);
                        tier2_issues.clear();
                    }

                    if !ai_dispatched
                        && controls.is_ai_enabled()
                        && last_change_at.elapsed() >= AI_DEBOUNCE
                        && !last_text.trim().is_empty()
                    {
                        ai_dispatched = true;
                        if let Some(tx) = &ai_req_tx {
                            let _ = tx.send((generation, last_text.clone()));
                        }
                    }

                    let mut merged: Vec<GrammarIssue> = tier1_issues
                        .iter()
                        .filter(|i| !controls.is_ignored(&i.original_text))
                        .cloned()
                        .collect();

                    if controls.is_ai_enabled() {
                        for ai_issue in &tier2_issues {
                            if controls.is_ignored(&ai_issue.original_text) {
                                continue;
                            }
                            let overlaps = merged.iter().any(|t1| {
                                ai_issue.char_start < t1.char_end
                                    && ai_issue.char_end > t1.char_start
                            });
                            if !overlaps {
                                merged.push(ai_issue.clone());
                            }
                        }
                    }
                    merged.sort_by_key(|i| i.char_start);

                    let mut fallback_idx = 0usize;
                    let rendered: Vec<RenderedIssue> = merged
                        .iter()
                        .take(50)
                        .filter_map(|issue| {
                            let rects = ctx.get_span_rects(issue.char_start, issue.char_end);
                            if !rects.is_empty() {
                                Some(RenderedIssue {
                                    issue: issue.clone(),
                                    rects,
                                })
                            } else if !ctx.supports_exact_rects()
                                && ctx.control_rect.width > 40.0
                                && ctx.control_rect.height > 18.0
                            {
                                // Fallback for web <textarea> / <input> (like Google Translate)
                                // where Chrome does not expose per-word bounding rects via UIA.
                                let dash_w = 22.0;
                                let gap = 6.0;
                                let x = ctx.control_rect.x + 14.0 + (fallback_idx as f64) * (dash_w + gap);
                                if x + dash_w > ctx.control_rect.x + ctx.control_rect.width - 14.0 {
                                    return None;
                                }
                                fallback_idx += 1;
                                Some(RenderedIssue {
                                    issue: issue.clone(),
                                    rects: vec![win_uia::ScreenRect {
                                        x,
                                        y: ctx.control_rect.y + ctx.control_rect.height - 16.0,
                                        width: dash_w,
                                        height: 12.0,
                                    }],
                                })
                            } else {
                                None
                            }
                        })
                        .collect();

                    OverlaySnapshot {
                        active: true,
                        control_rect: Some(ctx.control_rect),
                        issues: rendered,
                    }
                }
                Ok(None) | Err(_) => {
                    empty_ticks = empty_ticks.saturating_add(1);
                    if empty_ticks >= 2 {
                        last_text.clear();
                        tier1_issues.clear();
                        tier2_issues.clear();
                        ai_dispatched = true;
                        OverlaySnapshot::default()
                    } else {
                        last_snapshot.clone()
                    }
                }
            };

            // 5. Publish snapshot and notify overlay window only if changed.
            if new_snapshot != last_snapshot {
                last_snapshot = new_snapshot.clone();
                if let Ok(mut guard) = shared.lock() {
                    *guard = new_snapshot;
                }
                unsafe {
                    let hwnd = HWND(overlay_hwnd_raw as *mut _);
                    let _ = PostMessageW(hwnd, WM_APP_UPDATE, WPARAM(0), LPARAM(0));
                }
            }

            thread::sleep(Duration::from_millis(180));
        }
    });
}
