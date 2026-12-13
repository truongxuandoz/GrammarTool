use crate::popup::{current_popup_span, hide_popup, is_point_inside_popup, rgb, show_popup};
use crate::quick_rewrite::{consume_pending_rewrite_result, toggle_quick_rewrite_bar};
use crate::state::{
    AppControls, SharedSnapshot, WorkerCommand, WM_APP_REWRITE_DONE, WM_APP_TRAY, WM_APP_UPDATE,
};
use crate::tray::{handle_tray_message, init_tray, remove_tray, update_tray};
use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::Sender;
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};
use windows::core::w;
use windows::Win32::Foundation::{COLORREF, HINSTANCE, HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::{
    BeginPaint, CreateSolidBrush, DeleteObject, EndPaint, FillRect, InvalidateRect, PAINTSTRUCT,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    RegisterHotKey, UnregisterHotKey, MOD_CONTROL, MOD_NOREPEAT, MOD_SHIFT,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, CreateWindowExW, DefWindowProcW, GetCursorPos, GetSystemMetrics,
    RegisterClassW, SetLayeredWindowAttributes, SetTimer, SetWindowPos, SetWindowsHookExW,
    ShowWindow, UnhookWindowsHookEx, CS_HREDRAW, CS_VREDRAW, HHOOK, HICON, HWND_TOPMOST,
    LWA_COLORKEY, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN,
    SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SW_SHOWNOACTIVATE, WH_MOUSE_LL, WM_DESTROY,
    WM_ERASEBKGND, WM_HOTKEY, WM_MOUSEHWHEEL, WM_MOUSEWHEEL, WM_PAINT, WM_TIMER, WNDCLASSW,
    WS_EX_LAYERED, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_EX_TRANSPARENT, WS_POPUP,
};

/// Color key treated as 100% transparent & click-through by Windows layered window compositing.
const TRANSPARENT_KEY: COLORREF = rgb(255, 0, 255);
const HOVER_TIMER_ID: usize = 1;
const HOTKEY_REWRITE_ID: i32 = 9001;
/// Duration (ms) after the last mouse wheel event before underlines reappear cleanly.
const SCROLL_SETTLE_MS: u64 = 240;

static LAST_SCROLL_MS: AtomicU64 = AtomicU64::new(0);
static SCROLL_HIDE_ACTIVE: AtomicBool = AtomicBool::new(false);
static OVERLAY_HWND_GLOBAL: AtomicU64 = AtomicU64::new(0);

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

struct OverlayState {
    shared: Option<SharedSnapshot>,
    controls: Option<Arc<AppControls>>,
    cmd_tx: Option<Sender<WorkerCommand>>,
    tray_icon: HICON,
    mouse_hook: HHOOK,
    virt_x: i32,
    virt_y: i32,
    miss_ticks: u32,
}

impl Default for OverlayState {
    fn default() -> Self {
        Self {
            shared: None,
            controls: None,
            cmd_tx: None,
            tray_icon: HICON::default(),
            mouse_hook: HHOOK::default(),
            virt_x: 0,
            virt_y: 0,
            miss_ticks: 0,
        }
    }
}

thread_local! {
    static OVERLAY: RefCell<OverlayState> = RefCell::new(OverlayState::default());
}

/// Creates the full-virtual-screen transparent click-through overlay window.
/// When `with_tray` is true, also registers the Win32 System Tray icon.
pub fn create_overlay_window(
    shared: SharedSnapshot,
    controls: Arc<AppControls>,
    cmd_tx: Sender<WorkerCommand>,
    with_tray: bool,
) -> Result<HWND, String> {
    unsafe {
        let hmodule = GetModuleHandleW(None).map_err(|e| format!("GetModuleHandleW: {e}"))?;
        let hinstance = HINSTANCE::from(hmodule);
        let class_name = w!("GrammarToolUnderlineOverlay");

        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW,
            lpfnWndProc: Some(overlay_wnd_proc),
            hInstance: hinstance,
            lpszClassName: class_name,
            ..Default::default()
        };
        RegisterClassW(&wc);

        let vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
        let vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
        let vw = GetSystemMetrics(SM_CXVIRTUALSCREEN);
        let vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);

        let hwnd = CreateWindowExW(
            WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            class_name,
            w!("GrammarTool Overlay"),
            WS_POPUP,
            vx,
            vy,
            vw,
            vh,
            None,
            None,
            hinstance,
            None,
        )
        .map_err(|e| format!("CreateWindowExW (overlay): {e}"))?;

        SetLayeredWindowAttributes(hwnd, TRANSPARENT_KEY, 0, LWA_COLORKEY)
            .map_err(|e| format!("SetLayeredWindowAttributes: {e}"))?;

        let tray_icon = if with_tray {
            init_tray(hwnd, controls.is_enabled())
        } else {
            HICON::default()
        };

        OVERLAY_HWND_GLOBAL.store(hwnd.0 as usize as u64, Ordering::Relaxed);
        let mouse_hook = SetWindowsHookExW(WH_MOUSE_LL, Some(low_level_mouse_proc), None, 0)
            .unwrap_or_default();

        OVERLAY.with(|o| {
            let mut state = o.borrow_mut();
            state.shared = Some(shared);
            state.controls = Some(controls);
            state.cmd_tx = Some(cmd_tx);
            state.tray_icon = tray_icon;
            state.mouse_hook = mouse_hook;
            state.virt_x = vx;
            state.virt_y = vy;
        });

        let _ = ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        let _ = SetTimer(hwnd, HOVER_TIMER_ID, 100, None);
        // Register global Ctrl+Shift+R hotkey for system-wide AI Quick Rewrite.
        let _ = RegisterHotKey(
            hwnd,
            HOTKEY_REWRITE_ID,
            MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT,
            b'R' as u32,
        );

        Ok(hwnd)
    }
}

/// Cleans up the tray icon before process exit.
pub fn cleanup_tray(hwnd: HWND) {
    OVERLAY.with(|o| {
        let mut state = o.borrow_mut();
        remove_tray(hwnd, state.tray_icon);
        state.tray_icon = HICON::default();
    });
}

unsafe extern "system" fn overlay_wnd_proc(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match msg {
        WM_ERASEBKGND => LRESULT(1),
        WM_APP_UPDATE => {
            // Keep overlay sized to full physical virtual screen and above fullscreen/maximized apps.
            let vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
            let vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
            let vw = GetSystemMetrics(SM_CXVIRTUALSCREEN);
            let vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);
            OVERLAY.with(|o| {
                let mut state = o.borrow_mut();
                state.virt_x = vx;
                state.virt_y = vy;
            });
            let _ = SetWindowPos(hwnd, HWND_TOPMOST, vx, vy, vw, vh, SWP_NOACTIVATE);
            let _ = InvalidateRect(hwnd, None, false);
            LRESULT(0)
        }
        WM_APP_TRAY => {
            let mouse_msg = (lparam.0 & 0xFFFF) as u32;
            let toggled = OVERLAY.with(|o| {
                let state = o.borrow();
                let controls = state.controls.as_ref()?;
                let cmd_tx = state.cmd_tx.as_ref()?;
                handle_tray_message(hwnd, mouse_msg, controls, cmd_tx)
            });
            if let Some(now_enabled) = toggled {
                OVERLAY.with(|o| {
                    let mut state = o.borrow_mut();
                    state.tray_icon = update_tray(hwnd, state.tray_icon, now_enabled);
                });
                if !now_enabled {
                    hide_popup();
                }
                let _ = InvalidateRect(hwnd, None, false);
            }
            LRESULT(0)
        }
        WM_TIMER => {
            if wparam.0 == HOVER_TIMER_ID {
                // Check if user finished scrolling so we can cleanly restore updated underlines.
                if SCROLL_HIDE_ACTIVE.load(Ordering::Relaxed) {
                    let elapsed = now_ms().saturating_sub(LAST_SCROLL_MS.load(Ordering::Relaxed));
                    if elapsed >= SCROLL_SETTLE_MS {
                        SCROLL_HIDE_ACTIVE.store(false, Ordering::Relaxed);
                        let _ = InvalidateRect(hwnd, None, false);
                    }
                    return LRESULT(0);
                }

                // Keep overlay above fullscreen/maximized browsers (Chrome/Edge) without stealing focus.
                let is_active = OVERLAY.with(|o| {
                    o.borrow()
                        .shared
                        .as_ref()
                        .and_then(|s| s.lock().ok().map(|g| g.active))
                        .unwrap_or(false)
                });
                if is_active {
                    let _ = SetWindowPos(
                        hwnd,
                        HWND_TOPMOST,
                        0,
                        0,
                        0,
                        0,
                        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
                    );
                }
                handle_hover_tick();
            }
            LRESULT(0)
        }
        WM_PAINT => {
            paint_overlay(hwnd);
            LRESULT(0)
        }
        WM_APP_REWRITE_DONE => {
            consume_pending_rewrite_result();
            LRESULT(0)
        }
        WM_HOTKEY => {
            if wparam.0 as i32 == HOTKEY_REWRITE_ID {
                toggle_quick_rewrite_bar();
            }
            LRESULT(0)
        }
        WM_DESTROY => {
            let _ = UnregisterHotKey(hwnd, HOTKEY_REWRITE_ID);
            OVERLAY.with(|o| {
                let mut state = o.borrow_mut();
                if !state.mouse_hook.is_invalid() {
                    let _ = UnhookWindowsHookEx(state.mouse_hook);
                    state.mouse_hook = HHOOK::default();
                }
            });
            cleanup_tray(hwnd);
            LRESULT(0)
        }
        _ => DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}

unsafe fn handle_hover_tick() {
    let mut pt = POINT::default();
    if GetCursorPos(&mut pt).is_err() {
        return;
    }

    if is_point_inside_popup(pt) {
        OVERLAY.with(|o| o.borrow_mut().miss_ticks = 0);
        return;
    }

    let hovered_match = OVERLAY.with(|o| {
        let state = o.borrow();
        if let Some(c) = &state.controls {
            if !c.is_enabled() {
                return None;
            }
        }
        let shared = state.shared.as_ref()?;
        let snapshot = shared.lock().ok()?;
        if !snapshot.active {
            return None;
        }
        for rendered in &snapshot.issues {
            for r in &rendered.rects {
                let left = r.x as i32 - 3;
                let right = (r.x + r.width) as i32 + 3;
                let top = r.y as i32 - 2;
                let bottom = (r.y + r.height) as i32 + 8;
                if pt.x >= left && pt.x <= right && pt.y >= top && pt.y <= bottom {
                    return Some((rendered.clone(), r.x as i32, r.y as i32, r.height as i32));
                }
            }
        }
        None
    });

    if let Some((rendered, ax, ay, ah)) = hovered_match {
        OVERLAY.with(|o| o.borrow_mut().miss_ticks = 0);
        let span = (rendered.issue.char_start, rendered.issue.char_end);
        if current_popup_span() != Some(span) {
            show_popup(&rendered, ax, ay, ah);
        }
    } else {
        let should_hide = OVERLAY.with(|o| {
            let mut state = o.borrow_mut();
            state.miss_ticks = state.miss_ticks.saturating_add(1);
            state.miss_ticks >= 4
        });
        if should_hide {
            hide_popup();
        }
    }
}

unsafe fn paint_overlay(hwnd: HWND) {
    let mut ps = PAINTSTRUCT::default();
    let hdc = BeginPaint(hwnd, &mut ps);

    let mut client = RECT::default();
    let _ = windows::Win32::UI::WindowsAndMessaging::GetClientRect(hwnd, &mut client);

    // Clear entire overlay to transparent color key.
    let key_brush = CreateSolidBrush(TRANSPARENT_KEY);
    FillRect(hdc, &client, key_brush);
    let _ = DeleteObject(key_brush);

    let (snapshot, enabled, vx, vy) = OVERLAY.with(|o| {
        let state = o.borrow();
        let enabled = state
            .controls
            .as_ref()
            .map(|c| c.is_enabled())
            .unwrap_or(true);
        let snap = state
            .shared
            .as_ref()
            .and_then(|s| s.lock().ok().map(|g| g.clone()))
            .unwrap_or_default();
        (snap, enabled, state.virt_x, state.virt_y)
    });

    if enabled && snapshot.active && !SCROLL_HIDE_ACTIVE.load(Ordering::Relaxed) {
        let red_brush = CreateSolidBrush(rgb(239, 68, 68));
        let blue_brush = CreateSolidBrush(rgb(59, 130, 246));
        let purple_brush = CreateSolidBrush(rgb(139, 92, 246));

        for rendered in &snapshot.issues {
            let brush = if rendered.issue.kind.starts_with("AI:") {
                purple_brush
            } else if matches!(rendered.issue.kind.as_str(), "Style" | "Formatting") {
                blue_brush
            } else {
                red_brush
            };

            for r in &rendered.rects {
                if r.width <= 1.0 || r.height <= 1.0 {
                    continue;
                }

                // Allow a small vertical tolerance (+6px) for single-line auto-sized textareas
                // (like Google Translate) where text baseline sits right at the bottom edge of control_rect.
                if let Some(ctrl) = snapshot.control_rect {
                    if ctrl.width > 0.0 && ctrl.height > 0.0 {
                        let out_v = r.y + r.height < ctrl.y || r.y > ctrl.y + ctrl.height + 6.0;
                        let out_h = r.x + r.width < ctrl.x || r.x > ctrl.x + ctrl.width;
                        if out_v || out_h {
                            continue;
                        }
                    }
                }

                let left = (r.x as i32) - vx;
                let right = ((r.x + r.width) as i32) - vx;
                let bottom = ((r.y + r.height) as i32) - vy;

                // Clean, crisp 2px underline (never heavy or intrusive).
                let underline_rect = RECT {
                    left,
                    top: bottom - 2,
                    right: right.max(left + 6),
                    bottom,
                };
                FillRect(hdc, &underline_rect, brush);
            }
        }

        let _ = DeleteObject(red_brush);
        let _ = DeleteObject(blue_brush);
        let _ = DeleteObject(purple_brush);
    }

    let _ = EndPaint(hwnd, &ps);
}

/// Passive low-level mouse hook: immediately hides underlines & popup on wheel scroll
/// so overlays never drag/lag behind scrolling content, then cleanly restores once scrolling stops.
unsafe extern "system" fn low_level_mouse_proc(
    code: i32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    if code >= 0 {
        let msg = wparam.0 as u32;
        if msg == WM_MOUSEWHEEL || msg == WM_MOUSEHWHEEL {
            LAST_SCROLL_MS.store(now_ms(), Ordering::Relaxed);
            if !SCROLL_HIDE_ACTIVE.swap(true, Ordering::Relaxed) {
                hide_popup();
                let raw = OVERLAY_HWND_GLOBAL.load(Ordering::Relaxed);
                if raw != 0 {
                    let hwnd = HWND(raw as usize as *mut _);
                    let _ = InvalidateRect(hwnd, None, false);
                }
            }
        }
    }
    CallNextHookEx(None, code, wparam, lparam)
}
