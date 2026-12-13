use crate::popup::rgb;
use crate::state::{QuickRewriteResult, WorkerCommand};
use std::cell::RefCell;
use std::sync::mpsc::Sender;
use std::sync::Mutex;
use windows::core::w;
use windows::Win32::Foundation::{HINSTANCE, HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::{
    BeginPaint, CreateFontW, CreatePen, CreateRoundRectRgn, CreateSolidBrush, DeleteObject,
    DrawTextW, EndPaint, FillRect, GetDC, InvalidateRect, ReleaseDC, RoundRect, SelectObject,
    SetBkMode, SetTextColor, SetWindowRgn, CLEARTYPE_QUALITY, CLIP_DEFAULT_PRECIS, DEFAULT_CHARSET,
    DEFAULT_PITCH, DT_CALCRECT, DT_CENTER, DT_LEFT, DT_NOPREFIX, DT_SINGLELINE, DT_VCENTER,
    DT_WORDBREAK, FF_SWISS, FW_MEDIUM, FW_NORMAL, FW_SEMIBOLD, OUT_DEFAULT_PRECIS, PAINTSTRUCT,
    PS_SOLID, TRANSPARENT,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, GetCursorPos, GetSystemMetrics, LoadCursorW, RegisterClassW,
    SetCursor, SetWindowPos, ShowWindow, CS_DROPSHADOW, CS_HREDRAW, CS_VREDRAW, HWND_TOPMOST,
    IDC_ARROW, IDC_HAND, MA_NOACTIVATE, SM_CXSCREEN, SM_CYSCREEN, SWP_NOACTIVATE, SWP_SHOWWINDOW,
    SW_HIDE, WM_ERASEBKGND, WM_LBUTTONUP, WM_MOUSEACTIVATE, WM_MOUSEMOVE, WM_PAINT, WM_SETCURSOR,
    WNDCLASSW, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP,
};

#[derive(Clone)]
enum BtnAction {
    Tone(&'static str),
    ApplyReplace,
    CopyOnly,
    Close,
}

#[derive(Clone)]
struct UiButton {
    rect: RECT,
    label: &'static str,
    action: BtnAction,
    primary: bool,
}

enum BarMode {
    Picker,
    Busy,
    Preview {
        target_hwnd: isize,
        rewritten: String,
        prev_clip: Option<String>,
        text_bottom: i32,
    },
    Error {
        message: String,
    },
}

struct QuickRewriteState {
    hwnd: HWND,
    visible: bool,
    target_hwnd: isize,
    anchor: POINT,
    mode: BarMode,
    buttons: Vec<UiButton>,
    hovered: Option<usize>,
    cmd_tx: Option<Sender<WorkerCommand>>,
}

impl Default for QuickRewriteState {
    fn default() -> Self {
        Self {
            hwnd: HWND::default(),
            visible: false,
            target_hwnd: 0,
            anchor: POINT::default(),
            mode: BarMode::Picker,
            buttons: Vec::new(),
            hovered: None,
            cmd_tx: None,
        }
    }
}

/// Shared mailbox for passing AI rewrite results from the worker thread to the UI thread.
static PENDING_RESULT: Mutex<Option<QuickRewriteResult>> = Mutex::new(None);

pub fn publish_rewrite_result(res: QuickRewriteResult) {
    if let Ok(mut guard) = PENDING_RESULT.lock() {
        *guard = Some(res);
    }
}

thread_local! {
    static QUICK_BAR: RefCell<QuickRewriteState> = RefCell::new(QuickRewriteState::default());
}

const BAR_W: i32 = 342;
const BAR_H: i32 = 42;
const CARD_W: i32 = 388;
const CARD_PAD: i32 = 14;

/// Creates the hidden, non-activating `Ctrl+Shift+R` Quick Rewrite floating window.
pub fn create_quick_rewrite_window(cmd_tx: Sender<WorkerCommand>) -> Result<HWND, String> {
    unsafe {
        let hmodule = GetModuleHandleW(None).map_err(|e| format!("GetModuleHandleW: {e}"))?;
        let hinstance = HINSTANCE::from(hmodule);
        let class_name = w!("GrammarToolQuickRewrite");

        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW | CS_DROPSHADOW,
            lpfnWndProc: Some(quick_bar_wnd_proc),
            hInstance: hinstance,
            hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(),
            lpszClassName: class_name,
            ..Default::default()
        };
        RegisterClassW(&wc);

        let hwnd = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            class_name,
            w!("GrammarTool Quick Rewrite"),
            WS_POPUP,
            0,
            0,
            BAR_W,
            BAR_H,
            None,
            None,
            hinstance,
            None,
        )
        .map_err(|e| format!("CreateWindowExW (quick rewrite): {e}"))?;

        QUICK_BAR.with(|q| {
            let mut s = q.borrow_mut();
            s.hwnd = hwnd;
            s.cmd_tx = Some(cmd_tx);
        });

        Ok(hwnd)
    }
}

fn picker_buttons() -> Vec<UiButton> {
    let specs: [(&str, BtnAction, i32); 5] = [
        ("Natural", BtnAction::Tone("natural"), 68),
        ("Professional", BtnAction::Tone("professional"), 88),
        ("Concise", BtnAction::Tone("concise"), 66),
        ("VI -> EN", BtnAction::Tone("vietlish"), 68),
        ("×", BtnAction::Close, 26),
    ];
    let mut btns = Vec::new();
    let mut x = 7;
    for (label, action, w) in specs {
        btns.push(UiButton {
            rect: RECT {
                left: x,
                top: 7,
                right: x + w,
                bottom: BAR_H - 7,
            },
            label,
            action,
            primary: false,
        });
        x += w + 3;
    }
    btns
}

/// Toggles the Quick Rewrite picker bar at the current mouse cursor, capturing the foreground HWND.
pub fn toggle_quick_rewrite_bar() {
    let was_visible = QUICK_BAR.with(|q| q.borrow().visible);
    if was_visible {
        hide_quick_rewrite_bar();
        return;
    }

    let target_hwnd = win_uia::current_foreground_hwnd();
    let mut pt = POINT::default();
    unsafe {
        let _ = GetCursorPos(&mut pt);
    }

    let hwnd = QUICK_BAR.with(|q| {
        let mut s = q.borrow_mut();
        s.visible = true;
        s.target_hwnd = target_hwnd;
        s.anchor = pt;
        s.mode = BarMode::Picker;
        s.buttons = picker_buttons();
        s.hovered = None;
        s.hwnd
    });

    position_and_show(hwnd, pt, BAR_W, BAR_H);
}

/// Called on the UI thread when `WM_APP_REWRITE_DONE` arrives from the worker.
pub fn consume_pending_rewrite_result() {
    let result = PENDING_RESULT.lock().ok().and_then(|mut g| g.take());
    let Some(result) = result else {
        hide_quick_rewrite_bar();
        return;
    };

    let (hwnd, anchor) = QUICK_BAR.with(|q| {
        let s = q.borrow();
        (s.hwnd, s.anchor)
    });

    match result {
        QuickRewriteResult::Ready {
            target_hwnd,
            rewritten,
            prev_clip,
        } => {
            let text_h = unsafe { measure_body_height(hwnd, &rewritten, CARD_W - CARD_PAD * 2) };
            let text_top = CARD_PAD + 22;
            let text_bottom = text_top + text_h;
            let btn_y = text_bottom + 12;
            let btn_h = 28;
            let card_h = btn_y + btn_h + CARD_PAD;

            let buttons = vec![
                UiButton {
                    rect: RECT {
                        left: CARD_PAD,
                        top: btn_y,
                        right: CARD_PAD + 84,
                        bottom: btn_y + btn_h,
                    },
                    label: "Replace",
                    action: BtnAction::ApplyReplace,
                    primary: true,
                },
                UiButton {
                    rect: RECT {
                        left: CARD_PAD + 92,
                        top: btn_y,
                        right: CARD_PAD + 156,
                        bottom: btn_y + btn_h,
                    },
                    label: "Copy",
                    action: BtnAction::CopyOnly,
                    primary: false,
                },
                UiButton {
                    rect: RECT {
                        left: CARD_W - CARD_PAD - 24,
                        top: CARD_PAD - 2,
                        right: CARD_W - CARD_PAD,
                        bottom: CARD_PAD + 20,
                    },
                    label: "×",
                    action: BtnAction::Close,
                    primary: false,
                },
            ];

            QUICK_BAR.with(|q| {
                let mut s = q.borrow_mut();
                s.visible = true;
                s.mode = BarMode::Preview {
                    target_hwnd,
                    rewritten,
                    prev_clip,
                    text_bottom,
                };
                s.buttons = buttons;
                s.hovered = None;
            });

            position_and_show(hwnd, anchor, CARD_W, card_h);
        }
        QuickRewriteResult::Error(message) => {
            let card_h = 76;
            let buttons = vec![UiButton {
                rect: RECT {
                    left: CARD_W - CARD_PAD - 24,
                    top: CARD_PAD - 2,
                    right: CARD_W - CARD_PAD,
                    bottom: CARD_PAD + 20,
                },
                label: "×",
                action: BtnAction::Close,
                primary: false,
            }];

            QUICK_BAR.with(|q| {
                let mut s = q.borrow_mut();
                s.visible = true;
                s.mode = BarMode::Error { message };
                s.buttons = buttons;
                s.hovered = None;
            });

            position_and_show(hwnd, anchor, CARD_W, card_h);
        }
    }
}

pub fn hide_quick_rewrite_bar() {
    let hwnd = QUICK_BAR.with(|q| {
        let mut s = q.borrow_mut();
        if !s.visible {
            return None;
        }
        s.visible = false;
        s.mode = BarMode::Picker;
        s.hovered = None;
        Some(s.hwnd)
    });
    if let Some(hwnd) = hwnd {
        unsafe {
            let _ = ShowWindow(hwnd, SW_HIDE);
        }
    }
}

fn position_and_show(hwnd: HWND, anchor: POINT, w: i32, h: i32) {
    unsafe {
        let sw = GetSystemMetrics(SM_CXSCREEN);
        let sh = GetSystemMetrics(SM_CYSCREEN);

        let x = (anchor.x - w / 2).clamp(8, (sw - w - 8).max(8));
        let y = (anchor.y - h - 12).clamp(8, (sh - h - 8).max(8));

        let rgn = CreateRoundRectRgn(0, 0, w + 1, h + 1, 14, 14);
        let _ = SetWindowRgn(hwnd, rgn, true);

        let _ = SetWindowPos(
            hwnd,
            HWND_TOPMOST,
            x,
            y,
            w,
            h,
            SWP_NOACTIVATE | SWP_SHOWWINDOW,
        );
        let _ = InvalidateRect(hwnd, None, true);
    }
}

unsafe fn create_font(height: i32, weight: i32) -> windows::Win32::Graphics::Gdi::HFONT {
    CreateFontW(
        -height,
        0,
        0,
        0,
        weight,
        0,
        0,
        0,
        DEFAULT_CHARSET.0 as u32,
        OUT_DEFAULT_PRECIS.0 as u32,
        CLIP_DEFAULT_PRECIS.0 as u32,
        CLEARTYPE_QUALITY.0 as u32,
        (DEFAULT_PITCH.0 | FF_SWISS.0) as u32,
        w!("Segoe UI Variable Text"),
    )
}

unsafe fn measure_body_height(hwnd: HWND, text: &str, max_width: i32) -> i32 {
    let hdc = GetDC(hwnd);
    if hdc.is_invalid() {
        return 48;
    }
    let font = create_font(13, FW_NORMAL.0 as i32);
    let old = SelectObject(hdc, font);
    let mut wide: Vec<u16> = text.encode_utf16().collect();
    let mut rc = RECT {
        left: 0,
        top: 0,
        right: max_width,
        bottom: 0,
    };
    DrawTextW(
        hdc,
        &mut wide,
        &mut rc,
        DT_LEFT | DT_WORDBREAK | DT_NOPREFIX | DT_CALCRECT,
    );
    SelectObject(hdc, old);
    let _ = DeleteObject(font);
    ReleaseDC(hwnd, hdc);
    (rc.bottom - rc.top).clamp(24, 160)
}

unsafe extern "system" fn quick_bar_wnd_proc(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match msg {
        WM_MOUSEACTIVATE => LRESULT(MA_NOACTIVATE as isize),
        WM_ERASEBKGND => LRESULT(1),
        WM_MOUSEMOVE => {
            let x = (lparam.0 & 0xFFFF) as i16 as i32;
            let y = ((lparam.0 >> 16) & 0xFFFF) as i16 as i32;
            let changed = QUICK_BAR.with(|q| {
                let mut s = q.borrow_mut();
                let new_h = s.buttons.iter().position(|b| {
                    x >= b.rect.left && x <= b.rect.right && y >= b.rect.top && y <= b.rect.bottom
                });
                if new_h != s.hovered {
                    s.hovered = new_h;
                    true
                } else {
                    false
                }
            });
            if changed {
                let _ = InvalidateRect(hwnd, None, false);
            }
            LRESULT(0)
        }
        WM_SETCURSOR => {
            let over = QUICK_BAR.with(|q| q.borrow().hovered.is_some());
            if let Ok(cursor) = LoadCursorW(None, if over { IDC_HAND } else { IDC_ARROW }) {
                SetCursor(cursor);
            }
            LRESULT(1)
        }
        WM_LBUTTONUP => {
            let x = (lparam.0 & 0xFFFF) as i16 as i32;
            let y = ((lparam.0 >> 16) & 0xFFFF) as i16 as i32;

            enum NextStep {
                None,
                Repaint,
                Hide,
            }

            let step = QUICK_BAR.with(|q| {
                let mut s = q.borrow_mut();
                let Some(btn) = s
                    .buttons
                    .iter()
                    .find(|b| {
                        x >= b.rect.left
                            && x <= b.rect.right
                            && y >= b.rect.top
                            && y <= b.rect.bottom
                    })
                    .cloned()
                else {
                    return NextStep::None;
                };

                match btn.action {
                    BtnAction::Tone(tone) => {
                        let target_hwnd = s.target_hwnd;
                        s.mode = BarMode::Busy;
                        s.buttons.clear();
                        s.hovered = None;
                        if let Some(tx) = &s.cmd_tx {
                            let _ = tx.send(WorkerCommand::QuickRewrite {
                                tone: tone.to_string(),
                                target_hwnd,
                            });
                        }
                        NextStep::Repaint
                    }
                    BtnAction::ApplyReplace => {
                        if let BarMode::Preview {
                            target_hwnd,
                            rewritten,
                            prev_clip,
                            ..
                        } = &s.mode
                        {
                            if let Some(tx) = &s.cmd_tx {
                                let _ = tx.send(WorkerCommand::ApplyQuickRewrite {
                                    target_hwnd: *target_hwnd,
                                    text: rewritten.clone(),
                                    prev_clip: prev_clip.clone(),
                                });
                            }
                        }
                        NextStep::Hide
                    }
                    BtnAction::CopyOnly => {
                        if let BarMode::Preview { rewritten, .. } = &s.mode {
                            let _ = win_uia::copy_to_clipboard(rewritten);
                        }
                        NextStep::Hide
                    }
                    BtnAction::Close => NextStep::Hide,
                }
            });

            match step {
                NextStep::Repaint => {
                    let _ = InvalidateRect(hwnd, None, false);
                }
                NextStep::Hide => hide_quick_rewrite_bar(),
                NextStep::None => {}
            }
            LRESULT(0)
        }
        WM_PAINT => {
            let mut ps = PAINTSTRUCT::default();
            let hdc = BeginPaint(hwnd, &mut ps);

            let mut client = RECT::default();
            let _ = windows::Win32::UI::WindowsAndMessaging::GetClientRect(hwnd, &mut client);

            // Sleek dark Notion / Linear surface
            let bg = CreateSolidBrush(rgb(24, 24, 27));
            let border = CreatePen(PS_SOLID, 1, rgb(63, 63, 70));
            let ob = SelectObject(hdc, bg);
            let op = SelectObject(hdc, border);
            FillRect(hdc, &client, bg);
            let _ = RoundRect(
                hdc,
                client.left,
                client.top,
                client.right,
                client.bottom,
                14,
                14,
            );
            SelectObject(hdc, ob);
            SelectObject(hdc, op);
            let _ = DeleteObject(bg);
            let _ = DeleteObject(border);

            let font_med = create_font(12, FW_MEDIUM.0 as i32);
            let font_body = create_font(13, FW_NORMAL.0 as i32);
            let font_semi = create_font(12, FW_SEMIBOLD.0 as i32);
            let old_font = SelectObject(hdc, font_med);
            let _ = SetBkMode(hdc, TRANSPARENT);

            QUICK_BAR.with(|q| {
                let s = q.borrow();
                match &s.mode {
                    BarMode::Busy => {
                        SetTextColor(hdc, rgb(62, 207, 142));
                        let mut wide: Vec<u16> = "Rewriting with AI...".encode_utf16().collect();
                        let mut rc = client;
                        DrawTextW(
                            hdc,
                            &mut wide,
                            &mut rc,
                            DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX,
                        );
                    }
                    BarMode::Preview {
                        rewritten,
                        text_bottom,
                        ..
                    } => {
                        SelectObject(hdc, font_semi);
                        SetTextColor(hdc, rgb(161, 161, 170));
                        let mut hdr: Vec<u16> = "AI Rewrite".encode_utf16().collect();
                        let mut hrc = RECT {
                            left: CARD_PAD,
                            top: CARD_PAD,
                            right: CARD_W - CARD_PAD - 30,
                            bottom: CARD_PAD + 18,
                        };
                        DrawTextW(hdc, &mut hdr, &mut hrc, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX);

                        SelectObject(hdc, font_body);
                        SetTextColor(hdc, rgb(244, 244, 245));
                        let mut body: Vec<u16> = rewritten.encode_utf16().collect();
                        let mut brc = RECT {
                            left: CARD_PAD,
                            top: CARD_PAD + 22,
                            right: CARD_W - CARD_PAD,
                            bottom: *text_bottom + 4,
                        };
                        DrawTextW(hdc, &mut body, &mut brc, DT_LEFT | DT_WORDBREAK | DT_NOPREFIX);
                    }
                    BarMode::Error { message } => {
                        SelectObject(hdc, font_semi);
                        SetTextColor(hdc, rgb(248, 113, 113));
                        let mut hdr: Vec<u16> = "AI Rewrite".encode_utf16().collect();
                        let mut hrc = RECT {
                            left: CARD_PAD,
                            top: CARD_PAD,
                            right: CARD_W - CARD_PAD - 30,
                            bottom: CARD_PAD + 18,
                        };
                        DrawTextW(hdc, &mut hdr, &mut hrc, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX);

                        SelectObject(hdc, font_body);
                        SetTextColor(hdc, rgb(228, 228, 231));
                        let mut body: Vec<u16> = message.encode_utf16().collect();
                        let mut brc = RECT {
                            left: CARD_PAD,
                            top: CARD_PAD + 22,
                            right: CARD_W - CARD_PAD,
                            bottom: client.bottom - CARD_PAD,
                        };
                        DrawTextW(hdc, &mut body, &mut brc, DT_LEFT | DT_WORDBREAK | DT_NOPREFIX);
                    }
                    BarMode::Picker => {}
                }

                // Draw buttons for Picker, Preview, or Error modes
                for (idx, btn) in s.buttons.iter().enumerate() {
                    let is_hover = s.hovered == Some(idx);
                    let fill_opt = if btn.primary {
                        Some(if is_hover {
                            rgb(21, 128, 61)
                        } else {
                            rgb(22, 163, 74)
                        })
                    } else if matches!(btn.action, BtnAction::CopyOnly) {
                        Some(if is_hover {
                            rgb(63, 63, 70)
                        } else {
                            rgb(39, 39, 42)
                        })
                    } else if is_hover {
                        Some(if matches!(btn.action, BtnAction::Close) {
                            rgb(63, 63, 70)
                        } else {
                            rgb(22, 163, 74)
                        })
                    } else {
                        None
                    };

                    if let Some(fill) = fill_opt {
                        let hb = CreateSolidBrush(fill);
                        let hp = CreatePen(PS_SOLID, 1, fill);
                        let ob2 = SelectObject(hdc, hb);
                        let op2 = SelectObject(hdc, hp);
                        let _ = RoundRect(
                            hdc,
                            btn.rect.left,
                            btn.rect.top,
                            btn.rect.right,
                            btn.rect.bottom,
                            6,
                            6,
                        );
                        SelectObject(hdc, ob2);
                        SelectObject(hdc, op2);
                        let _ = DeleteObject(hb);
                        let _ = DeleteObject(hp);
                    }

                    SelectObject(hdc, if btn.primary { font_semi } else { font_med });
                    SetTextColor(
                        hdc,
                        if btn.primary || is_hover {
                            rgb(255, 255, 255)
                        } else if matches!(btn.action, BtnAction::Close) {
                            rgb(161, 161, 170)
                        } else {
                            rgb(228, 228, 231)
                        },
                    );
                    let mut wide: Vec<u16> = btn.label.encode_utf16().collect();
                    let mut rc = btn.rect;
                    DrawTextW(
                        hdc,
                        &mut wide,
                        &mut rc,
                        DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX,
                    );
                }
            });

            SelectObject(hdc, old_font);
            let _ = DeleteObject(font_med);
            let _ = DeleteObject(font_body);
            let _ = DeleteObject(font_semi);
            let _ = EndPaint(hwnd, &ps);
            LRESULT(0)
        }
        _ => DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}
