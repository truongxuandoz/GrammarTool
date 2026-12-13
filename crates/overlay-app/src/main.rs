// Hide the black console window in `--release` builds so the app lives cleanly in the System Tray.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod overlay;
mod popup;
mod quick_rewrite;
mod state;
mod tray;
mod worker;

use state::{AppControls, OverlaySnapshot, SharedSnapshot};
use std::sync::{mpsc, Arc, Mutex};
use windows::Win32::UI::HiDpi::{
    SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};
use windows::Win32::UI::WindowsAndMessaging::{
    DispatchMessageW, GetMessageW, TranslateMessage, MSG,
};

fn main() {
    // Enable Per-Monitor DPI Awareness v2 so Win32 coordinates match UIA physical screen pixels 1:1.
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }

    let shared: SharedSnapshot = Arc::new(Mutex::new(OverlaySnapshot::default()));
    let controls = AppControls::new();
    let (cmd_tx, cmd_rx) = mpsc::channel();

    if let Err(e) = popup::create_popup_window(cmd_tx.clone()) {
        eprintln!("Failed to create popup window: {e}");
        return;
    }

    if let Err(e) = quick_rewrite::create_quick_rewrite_window(cmd_tx.clone()) {
        eprintln!("Failed to create quick rewrite bar: {e}");
        return;
    }

    let overlay_hwnd = match overlay::create_overlay_window(
        Arc::clone(&shared),
        Arc::clone(&controls),
        cmd_tx,
        true,
    ) {
        Ok(h) => h,
        Err(e) => {
            eprintln!("Failed to create overlay window: {e}");
            return;
        }
    };

    worker::spawn_worker(overlay_hwnd.0 as isize, shared, controls, cmd_rx);

    unsafe {
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }

    overlay::cleanup_tray(overlay_hwnd);
}
