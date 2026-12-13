use crate::state::{RenderedIssue, WorkerCommand};
use std::cell::RefCell;
use std::sync::mpsc::Sender;
use windows::core::w;
use windows::Win32::Foundation::{COLORREF, HINSTANCE, HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::{
    BeginPaint, CreateFontW, CreatePen, CreateRoundRectRgn, CreateSolidBrush, DeleteObject,
    DrawTextW, Ellipse, EndPaint, FillRect, GetDC, InvalidateRect, ReleaseDC, RoundRect,
    SelectObject, SetBkMode, SetTextColor, SetWindowRgn, CLEARTYPE_QUALITY, CLIP_DEFAULT_PRECIS,
    DEFAULT_CHARSET, DEFAULT_PITCH, DT_CALCRECT, DT_CENTER, DT_END_ELLIPSIS, DT_LEFT, DT_NOPREFIX,
    DT_SINGLELINE, DT_VCENTER, DT_WORDBREAK, FF_SWISS, FW_MEDIUM, FW_NORMAL, FW_SEMIBOLD,
    OUT_DEFAULT_PRECIS, PAINTSTRUCT, PS_SOLID, TRANSPARENT,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, GetSystemMetrics, GetWindowRect, LoadCursorW, RegisterClassW,
    SetCursor, SetWindowPos, ShowWindow, CS_DROPSHADOW, CS_HREDRAW, CS_VREDRAW, HWND_TOPMOST,
    IDC_ARROW, IDC_HAND, MA_NOACTIVATE, SM_CXSCREEN, SM_CYSCREEN, SWP_NOACTIVATE, SWP_SHOWWINDOW,
    SW_HIDE, WM_ERASEBKGND, WM_LBUTTONDOWN, WM_MOUSEACTIVATE, WM_MOUSEMOVE, WM_PAINT,
    WM_SETCURSOR, WNDCLASSW, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP,
};

pub const fn rgb(r: u8, g: u8, b: u8) -> COLORREF {
    COLORREF((r as u32) | ((g as u32) << 8) | ((b as u32) << 16))
}

#[derive(Clone)]
struct SuggestionButton {
    rect: RECT,
    text: String,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum HoverTarget {
    Suggestion(usize),
    Ignore,
}

struct PopupState {
    hwnd: HWND,
    visible: bool,
    current_issue: Option<RenderedIssue>,
    buttons: Vec<SuggestionButton>,
    ignore_rect: RECT,
    msg_bottom: i32,
    hovered: Option<HoverTarget>,
    cmd_tx: Option<Sender<WorkerCommand>>,
}

impl Default for PopupState {
    fn default() -> Self {
        Self {
            hwnd: HWND::default(),
            visible: false,
            current_issue: None,
            buttons: Vec::new(),
            ignore_rect: RECT::default(),
            msg_bottom: 80,
            hovered: None,
            cmd_tx: None,
        }
    }
}

thread_local! {
    static POPUP: RefCell<PopupState> = RefCell::new(PopupState::default());
}

const POPUP_WIDTH: i32 = 312;
const PADDING: i32 = 12;
const BTN_HEIGHT: i32 = 28;
const BTN_GAP: i32 = 6;
const IGNORE_W: i32 = 52;
const IGNORE_H: i32 = 20;

/// Creates the hidden, non-activating suggestion popup window with a native drop shadow.
pub fn create_popup_window(cmd_tx: Sender<WorkerCommand>) -> Result<HWND, String> {
    unsafe {
        let hmodule = GetModuleHandleW(None).map_err(|e| format!("GetModuleHandleW: {e}"))?;
        let hinstance = HINSTANCE::from(hmodule);
        let class_name = w!("GrammarToolPopupCard");

        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW | CS_DROPSHADOW,
            lpfnWndProc: Some(popup_wnd_proc),
            hInstance: hinstance,
            hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(),
            lpszClassName: class_name,
            ..Default::default()
        };
        RegisterClassW(&wc);

        let hwnd = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            class_name,
            w!("GrammarTool Suggestion"),
            WS_POPUP,
            0,
            0,
            POPUP_WIDTH,
            130,
            None,
            None,
            hinstance,
            None,
        )
        .map_err(|e| format!("CreateWindowExW (popup): {e}"))?;

        POPUP.with(|p| {
            let mut state = p.borrow_mut();
            state.hwnd = hwnd;
            state.cmd_tx = Some(cmd_tx);
        });

        Ok(hwnd)
    }
}

/// Measures wrapped text height accurately using GDI `DT_CALCRECT`.
unsafe fn measure_message_height(hwnd: HWND, text: &str, max_width: i32) -> i32 {
    let hdc = GetDC(hwnd);
    if hdc.is_invalid() {
        return 42;
    }
    let font = create_ui_font(16, FW_NORMAL.0 as i32);
    let old_font = SelectObject(hdc, font);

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

    SelectObject(hdc, old_font);
    let _ = DeleteObject(font);
    ReleaseDC(hwnd, hdc);

    (rc.bottom - rc.top).clamp(20, 96)
}

/// Shows the popup card anchored near the given word rectangle.
pub fn show_popup(issue: &RenderedIssue, anchor_x: i32, anchor_y: i32, anchor_h: i32) {
    let hwnd = POPUP.with(|p| p.borrow().hwnd);
    let clean_msg = issue.issue.message.replace('`', "'");
    let msg_height = unsafe {
        measure_message_height(hwnd, &clean_msg, POPUP_WIDTH - PADDING * 2)
    };
    let msg_top = PADDING + 22;
    let msg_bottom = msg_top + msg_height;

    let suggestions: Vec<String> = issue.issue.suggestions.iter().take(3).cloned().collect();
    let btn_row_height = if suggestions.is_empty() {
        0
    } else {
        BTN_HEIGHT + 10
    };
    let popup_height = msg_bottom + btn_row_height + PADDING;

    // Layout suggestion buttons horizontally along the bottom.
    let mut buttons = Vec::new();
    if !suggestions.is_empty() {
        let btn_y = popup_height - PADDING - BTN_HEIGHT;
        let max_btn_w = POPUP_WIDTH - PADDING * 2;
        let mut cursor_x = PADDING;
        for s in suggestions {
            let est_width = ((s.chars().count() as i32) * 8 + 26).clamp(56, max_btn_w);
            if cursor_x + est_width > POPUP_WIDTH - PADDING {
                break;
            }
            buttons.push(SuggestionButton {
                rect: RECT {
                    left: cursor_x,
                    top: btn_y,
                    right: cursor_x + est_width,
                    bottom: btn_y + BTN_HEIGHT,
                },
                text: s,
            });
            cursor_x += est_width + BTN_GAP;
        }
    }

    let ignore_rect = RECT {
        left: POPUP_WIDTH - PADDING - IGNORE_W,
        top: PADDING - 2,
        right: POPUP_WIDTH - PADDING,
        bottom: PADDING - 2 + IGNORE_H,
    };

    POPUP.with(|p| {
        let mut state = p.borrow_mut();
        state.current_issue = Some(issue.clone());
        state.buttons = buttons;
        state.ignore_rect = ignore_rect;
        state.msg_bottom = msg_bottom;
        state.hovered = None;
        state.visible = true;
    });

    unsafe {
        let screen_w = GetSystemMetrics(SM_CXSCREEN);
        let screen_h = GetSystemMetrics(SM_CYSCREEN);

        let mut x = anchor_x;
        let mut y = anchor_y + anchor_h + 6;

        if x + POPUP_WIDTH > screen_w - 8 {
            x = (screen_w - POPUP_WIDTH - 8).max(8);
        }
        if y + popup_height > screen_h - 8 {
            y = (anchor_y - popup_height - 6).max(8);
        }

        // Apply true rounded window region so no square white corners bleed outside the card.
        let rgn = CreateRoundRectRgn(0, 0, POPUP_WIDTH + 1, popup_height + 1, 14, 14);
        let _ = SetWindowRgn(hwnd, rgn, true);

        let _ = SetWindowPos(
            hwnd,
            HWND_TOPMOST,
            x,
            y,
            POPUP_WIDTH,
            popup_height,
            SWP_NOACTIVATE | SWP_SHOWWINDOW,
        );
        let _ = InvalidateRect(hwnd, None, true);
    }
}

/// Hides the popup card if currently visible.
pub fn hide_popup() {
    let hwnd = POPUP.with(|p| {
        let mut state = p.borrow_mut();
        if !state.visible {
            return None;
        }
        state.visible = false;
        state.current_issue = None;
        state.hovered = None;
        Some(state.hwnd)
    });

    if let Some(hwnd) = hwnd {
        unsafe {
            let _ = ShowWindow(hwnd, SW_HIDE);
        }
    }
}

/// Returns true if the popup is currently visible and `pt` (screen coords) is inside it.
pub fn is_point_inside_popup(pt: POINT) -> bool {
    let hwnd = POPUP.with(|p| {
        let state = p.borrow();
        if state.visible {
            Some(state.hwnd)
        } else {
            None
        }
    });

    let Some(hwnd) = hwnd else {
        return false;
    };

    unsafe {
        let mut rect = RECT::default();
        if GetWindowRect(hwnd, &mut rect).is_ok() {
            return pt.x >= rect.left - 4
                && pt.x <= rect.right + 4
                && pt.y >= rect.top - 4
                && pt.y <= rect.bottom + 4;
        }
    }
    false
}

/// Returns the character span of the issue currently displayed in the popup, if any.
pub fn current_popup_span() -> Option<(usize, usize)> {
    POPUP.with(|p| {
        let state = p.borrow();
        if state.visible {
            state
                .current_issue
                .as_ref()
                .map(|i| (i.issue.char_start, i.issue.char_end))
        } else {
            None
        }
    })
}

fn hit_test(state: &PopupState, x: i32, y: i32) -> Option<HoverTarget> {
    if x >= state.ignore_rect.left
        && x <= state.ignore_rect.right
        && y >= state.ignore_rect.top
        && y <= state.ignore_rect.bottom
    {
        return Some(HoverTarget::Ignore);
    }
    state
        .buttons
        .iter()
        .position(|b| x >= b.rect.left && x <= b.rect.right && y >= b.rect.top && y <= b.rect.bottom)
        .map(HoverTarget::Suggestion)
}

unsafe fn create_ui_font(height: i32, weight: i32) -> windows::Win32::Graphics::Gdi::HFONT {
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

unsafe extern "system" fn popup_wnd_proc(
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
            let changed = POPUP.with(|p| {
                let mut state = p.borrow_mut();
                let new_hover = hit_test(&state, x, y);
                if new_hover != state.hovered {
                    state.hovered = new_hover;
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
            let over_interactive = POPUP.with(|p| p.borrow().hovered.is_some());
            let cursor_id = if over_interactive { IDC_HAND } else { IDC_ARROW };
            if let Ok(cursor) = LoadCursorW(None, cursor_id) {
                SetCursor(cursor);
            }
            LRESULT(1)
        }
        WM_LBUTTONDOWN => {
            let x = (lparam.0 & 0xFFFF) as i16 as i32;
            let y = ((lparam.0 >> 16) & 0xFFFF) as i16 as i32;
            let handled = POPUP.with(|p| {
                let state = p.borrow();
                let issue = state.current_issue.as_ref()?;
                let tx = state.cmd_tx.as_ref()?;
                match hit_test(&state, x, y)? {
                    HoverTarget::Suggestion(idx) => {
                        let btn = state.buttons.get(idx)?;
                        let _ = tx.send(WorkerCommand::Replace {
                            char_start: issue.issue.char_start,
                            char_end: issue.issue.char_end,
                            replacement: btn.text.clone(),
                        });
                        Some(())
                    }
                    HoverTarget::Ignore => {
                        let _ = tx.send(WorkerCommand::IgnoreWord(
                            issue.issue.original_text.clone(),
                        ));
                        Some(())
                    }
                }
            });
            if handled.is_some() {
                hide_popup();
            }
            LRESULT(0)
        }
        WM_PAINT => {
            let mut ps = PAINTSTRUCT::default();
            let hdc = BeginPaint(hwnd, &mut ps);

            let mut client = RECT::default();
            let _ = windows::Win32::UI::WindowsAndMessaging::GetClientRect(hwnd, &mut client);

            // Clean white card with crisp 1px Notion/Supabase hairline border.
            let bg_brush = CreateSolidBrush(rgb(255, 255, 255));
            let border_pen = CreatePen(PS_SOLID, 1, rgb(228, 228, 231));
            let old_brush = SelectObject(hdc, bg_brush);
            let old_pen = SelectObject(hdc, border_pen);
            FillRect(hdc, &client, bg_brush);
            let _ = RoundRect(
                hdc,
                client.left,
                client.top,
                client.right,
                client.bottom,
                8,
                8,
            );
            SelectObject(hdc, old_brush);
            SelectObject(hdc, old_pen);
            let _ = DeleteObject(bg_brush);
            let _ = DeleteObject(border_pen);

            let _ = SetBkMode(hdc, TRANSPARENT);

            POPUP.with(|p| {
                let state = p.borrow();
                if let Some(rendered) = &state.current_issue {
                    let header_font = create_ui_font(12, FW_SEMIBOLD.0 as i32);
                    let body_font = create_ui_font(13, FW_NORMAL.0 as i32);
                    let btn_font = create_ui_font(13, FW_SEMIBOLD.0 as i32);
                    let small_font = create_ui_font(11, FW_MEDIUM.0 as i32);

                    // Subtle 6px colored dot + muted dark category header
                    let dot_color = if rendered.issue.kind.starts_with("AI:") {
                        rgb(124, 58, 237)
                    } else if matches!(rendered.issue.kind.as_str(), "Style" | "Formatting") {
                        rgb(37, 99, 235)
                    } else {
                        rgb(220, 38, 38)
                    };
                    let dot_brush = CreateSolidBrush(dot_color);
                    let dot_pen = CreatePen(PS_SOLID, 1, dot_color);
                    let odb = SelectObject(hdc, dot_brush);
                    let odp = SelectObject(hdc, dot_pen);
                    let _ = Ellipse(hdc, PADDING, PADDING + 6, PADDING + 7, PADDING + 13);
                    SelectObject(hdc, odb);
                    SelectObject(hdc, odp);
                    let _ = DeleteObject(dot_brush);
                    let _ = DeleteObject(dot_pen);

                    let old_font = SelectObject(hdc, header_font);
                    SetTextColor(hdc, rgb(82, 82, 91));
                    let header_text = format!(
                        "{}  ·  \"{}\"",
                        rendered.issue.kind,
                        rendered.issue.original_text
                    );
                    let mut header_wide: Vec<u16> = header_text.encode_utf16().collect();
                    let mut header_rect = RECT {
                        left: PADDING + 13,
                        top: PADDING,
                        right: state.ignore_rect.left - 8,
                        bottom: PADDING + 22,
                    };
                    DrawTextW(
                        hdc,
                        &mut header_wide,
                        &mut header_rect,
                        DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_END_ELLIPSIS,
                    );

                    // Top-right "Ignore" button
                    let ignore_hover = state.hovered == Some(HoverTarget::Ignore);
                    let ignore_bg = if ignore_hover {
                        rgb(236, 236, 238)
                    } else {
                        rgb(244, 244, 245)
                    };
                    let ig_brush = CreateSolidBrush(ignore_bg);
                    let ig_pen = CreatePen(PS_SOLID, 1, rgb(228, 228, 231));
                    let ob = SelectObject(hdc, ig_brush);
                    let op = SelectObject(hdc, ig_pen);
                    let _ = RoundRect(
                        hdc,
                        state.ignore_rect.left,
                        state.ignore_rect.top,
                        state.ignore_rect.right,
                        state.ignore_rect.bottom,
                        6,
                        6,
                    );
                    SelectObject(hdc, ob);
                    SelectObject(hdc, op);
                    let _ = DeleteObject(ig_brush);
                    let _ = DeleteObject(ig_pen);

                    SelectObject(hdc, small_font);
                    SetTextColor(hdc, rgb(113, 113, 122));
                    let mut ig_wide: Vec<u16> = "Ignore".encode_utf16().collect();
                    let mut ig_text_rect = state.ignore_rect;
                    DrawTextW(
                        hdc,
                        &mut ig_wide,
                        &mut ig_text_rect,
                        DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX,
                    );

                    // Clean dark explanation message (strip raw markdown backticks)
                    SelectObject(hdc, body_font);
                    SetTextColor(hdc, rgb(24, 24, 27));
                    let clean_msg = rendered.issue.message.replace('`', "'");
                    let mut msg_wide: Vec<u16> = clean_msg.encode_utf16().collect();
                    let mut msg_rect = RECT {
                        left: PADDING,
                        top: PADDING + 22,
                        right: POPUP_WIDTH - PADDING,
                        bottom: state.msg_bottom + 4,
                    };
                    DrawTextW(
                        hdc,
                        &mut msg_wide,
                        &mut msg_rect,
                        DT_LEFT | DT_WORDBREAK | DT_NOPREFIX,
                    );

                    // Suggestion pill buttons (Supabase green)
                    SelectObject(hdc, btn_font);
                    for (idx, btn) in state.buttons.iter().enumerate() {
                        let is_hover = state.hovered == Some(HoverTarget::Suggestion(idx));
                        let fill_color = if is_hover {
                            rgb(21, 128, 61)
                        } else {
                            rgb(22, 163, 74)
                        };
                        let btn_brush = CreateSolidBrush(fill_color);
                        let btn_pen = CreatePen(PS_SOLID, 1, fill_color);
                        let ob = SelectObject(hdc, btn_brush);
                        let op = SelectObject(hdc, btn_pen);
                        let _ = RoundRect(
                            hdc,
                            btn.rect.left,
                            btn.rect.top,
                            btn.rect.right,
                            btn.rect.bottom,
                            6,
                            6,
                        );
                        SelectObject(hdc, ob);
                        SelectObject(hdc, op);
                        let _ = DeleteObject(btn_brush);
                        let _ = DeleteObject(btn_pen);

                        SetTextColor(hdc, rgb(255, 255, 255));
                        let mut label_wide: Vec<u16> = btn.text.encode_utf16().collect();
                        let mut label_rect = RECT {
                            left: btn.rect.left + 8,
                            top: btn.rect.top,
                            right: btn.rect.right - 8,
                            bottom: btn.rect.bottom,
                        };
                        DrawTextW(
                            hdc,
                            &mut label_wide,
                            &mut label_rect,
                            DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX | DT_END_ELLIPSIS,
                        );
                    }

                    SelectObject(hdc, old_font);
                    let _ = DeleteObject(header_font);
                    let _ = DeleteObject(body_font);
                    let _ = DeleteObject(btn_font);
                    let _ = DeleteObject(small_font);
                }
            });

            let _ = EndPaint(hwnd, &ps);
            LRESULT(0)
        }
        _ => DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}
