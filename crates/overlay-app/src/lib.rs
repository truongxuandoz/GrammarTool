pub mod overlay;
pub mod popup;
pub mod quick_rewrite;
pub mod state;
pub mod tray;
pub mod worker;

pub use state::{AppControls, OverlaySnapshot, SharedSnapshot, WorkerCommand};

use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use windows::Win32::UI::HiDpi::{
    SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};
use windows::Win32::UI::WindowsAndMessaging::{
    DispatchMessageW, GetMessageW, TranslateMessage, MSG,
};

/// Spawns the live system-wide Windows UIA transparent overlay + hover popup on a dedicated thread
/// (without registering a duplicate System Tray icon, intended to be embedded inside `desktop-app`).
pub fn spawn_embedded_overlay(controls: Arc<AppControls>) -> mpsc::Sender<WorkerCommand> {
    // Ensure Per-Monitor DPI Awareness v2 is active BEFORE creating the overlay window
    // so GetSystemMetrics(SM_CXVIRTUALSCREEN/SM_CYVIRTUALSCREEN) returns full physical pixels!
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }

    let (cmd_tx, cmd_rx) = mpsc::channel();
    let tx_clone = cmd_tx.clone();

    thread::spawn(move || {
        let shared: SharedSnapshot = Arc::new(Mutex::new(OverlaySnapshot::default()));

        if let Err(e) = popup::create_popup_window(tx_clone.clone()) {
            eprintln!("[overlay] Failed to create popup window: {e}");
            return;
        }

        if let Err(e) = quick_rewrite::create_quick_rewrite_window(tx_clone.clone()) {
            eprintln!("[overlay] Failed to create quick rewrite bar: {e}");
            return;
        }

        let overlay_hwnd = match overlay::create_overlay_window(
            Arc::clone(&shared),
            Arc::clone(&controls),
            tx_clone,
            false,
        ) {
            Ok(h) => h,
            Err(e) => {
                eprintln!("[overlay] Failed to create overlay window: {e}");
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
    });

    cmd_tx
}
