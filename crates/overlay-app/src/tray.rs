use crate::state::{AppControls, WorkerCommand, WM_APP_TRAY};
use std::sync::mpsc::Sender;
use std::sync::Arc;
use windows::core::{w, PCWSTR};
use windows::Win32::Foundation::{HWND, POINT};
use windows::Win32::Graphics::Gdi::{
    CreateBitmap, CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, SelectObject,
    BITMAPINFO, BITMAPINFOHEADER, BI_RGB, DIB_RGB_COLORS,
};
use windows::Win32::System::Registry::{
    RegCloseKey, RegDeleteValueW, RegOpenKeyExW, RegQueryValueExW, RegSetValueExW, HKEY,
    HKEY_CURRENT_USER, KEY_READ, KEY_WRITE, REG_SZ,
};
use windows::Win32::UI::Shell::{
    Shell_NotifyIconW, NIF_ICON, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE, NIM_MODIFY,
    NOTIFYICONDATAW,
};
use windows::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, CreateIconIndirect, CreatePopupMenu, DestroyIcon, DestroyMenu, GetCursorPos,
    PostQuitMessage, SetForegroundWindow, TrackPopupMenu, HICON, ICONINFO, MF_CHECKED, MF_GRAYED,
    MF_SEPARATOR, MF_STRING, MF_UNCHECKED, TPM_BOTTOMALIGN, TPM_LEFTALIGN, TPM_RETURNCMD,
    WM_LBUTTONUP, WM_RBUTTONUP,
};

const TRAY_UID: u32 = 1001;
const CMD_TOGGLE_ENABLED: u32 = 2001;
const CMD_TOGGLE_AI: u32 = 2002;
const CMD_TOGGLE_AUTOSTART: u32 = 2003;
const CMD_EXIT: u32 = 2004;

const RUN_REG_PATH: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const RUN_VALUE_NAME: PCWSTR = w!("GrammarTool");

/// Adds the GrammarTool icon to the Windows System Tray.
pub fn init_tray(hwnd: HWND, active: bool) -> HICON {
    let hicon = create_circle_icon(active);
    let mut nid = build_nid(hwnd, hicon, active);
    unsafe {
        let _ = Shell_NotifyIconW(NIM_ADD, &mut nid);
    }
    hicon
}

/// Updates the System Tray icon color & tooltip when paused/resumed.
pub fn update_tray(hwnd: HWND, old_icon: HICON, active: bool) -> HICON {
    let new_icon = create_circle_icon(active);
    let mut nid = build_nid(hwnd, new_icon, active);
    unsafe {
        let _ = Shell_NotifyIconW(NIM_MODIFY, &mut nid);
        if !old_icon.is_invalid() {
            let _ = DestroyIcon(old_icon);
        }
    }
    new_icon
}

/// Removes the System Tray icon cleanly on exit.
pub fn remove_tray(hwnd: HWND, hicon: HICON) {
    let mut nid = NOTIFYICONDATAW {
        cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: hwnd,
        uID: TRAY_UID,
        ..Default::default()
    };
    unsafe {
        let _ = Shell_NotifyIconW(NIM_DELETE, &mut nid);
        if !hicon.is_invalid() {
            let _ = DestroyIcon(hicon);
        }
    }
}

/// Handles mouse clicks on the System Tray icon. Returns `Some(new_active_state)` if toggled.
pub fn handle_tray_message(
    hwnd: HWND,
    mouse_msg: u32,
    controls: &Arc<AppControls>,
    cmd_tx: &Sender<WorkerCommand>,
) -> Option<bool> {
    match mouse_msg {
        WM_LBUTTONUP => {
            let now_enabled = controls.toggle_enabled();
            let _ = cmd_tx.send(WorkerCommand::ForceRefresh);
            Some(now_enabled)
        }
        WM_RBUTTONUP => show_tray_menu(hwnd, controls, cmd_tx),
        _ => None,
    }
}

fn show_tray_menu(
    hwnd: HWND,
    controls: &Arc<AppControls>,
    cmd_tx: &Sender<WorkerCommand>,
) -> Option<bool> {
    unsafe {
        let Ok(menu) = CreatePopupMenu() else {
            return None;
        };

        let enabled = controls.is_enabled();
        let ai_enabled = controls.is_ai_enabled();
        let autostart = is_autostart_enabled();

        let status_label = if enabled {
            w!("GrammarTool — Active")
        } else {
            w!("GrammarTool — Paused")
        };

        let _ = AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, status_label);
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null());

        let _ = AppendMenuW(
            menu,
            MF_STRING | if enabled { MF_CHECKED } else { MF_UNCHECKED },
            CMD_TOGGLE_ENABLED as usize,
            w!("Enable Grammar Check"),
        );
        let _ = AppendMenuW(
            menu,
            MF_STRING | if ai_enabled { MF_CHECKED } else { MF_UNCHECKED },
            CMD_TOGGLE_AI as usize,
            w!("Enable Deep AI (Tier-2)"),
        );
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null());
        let _ = AppendMenuW(
            menu,
            MF_STRING | if autostart { MF_CHECKED } else { MF_UNCHECKED },
            CMD_TOGGLE_AUTOSTART as usize,
            w!("Start with Windows"),
        );
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null());
        let _ = AppendMenuW(menu, MF_STRING, CMD_EXIT as usize, w!("Exit GrammarTool"));

        let mut pt = POINT::default();
        let _ = GetCursorPos(&mut pt);
        let _ = SetForegroundWindow(hwnd);

        let selected = TrackPopupMenu(
            menu,
            TPM_LEFTALIGN | TPM_BOTTOMALIGN | TPM_RETURNCMD,
            pt.x,
            pt.y,
            0,
            hwnd,
            None,
        )
        .0 as u32;

        let _ = DestroyMenu(menu);

        match selected {
            CMD_TOGGLE_ENABLED => {
                let now_enabled = controls.toggle_enabled();
                let _ = cmd_tx.send(WorkerCommand::ForceRefresh);
                return Some(now_enabled);
            }
            CMD_TOGGLE_AI => {
                controls.toggle_ai_enabled();
                let _ = cmd_tx.send(WorkerCommand::ForceRefresh);
            }
            CMD_TOGGLE_AUTOSTART => {
                set_autostart(!autostart);
            }
            CMD_EXIT => {
                PostQuitMessage(0);
            }
            _ => {}
        }
    }
    None
}

fn build_nid(hwnd: HWND, hicon: HICON, active: bool) -> NOTIFYICONDATAW {
    let mut nid = NOTIFYICONDATAW {
        cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: hwnd,
        uID: TRAY_UID,
        uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP,
        uCallbackMessage: WM_APP_TRAY,
        hIcon: hicon,
        ..Default::default()
    };

    let tip = if active {
        "GrammarTool — Active (Click to pause, Right-click for menu)"
    } else {
        "GrammarTool — Paused (Click to resume)"
    };
    for (dst, src) in nid.szTip.iter_mut().zip(tip.encode_utf16()) {
        *dst = src;
    }
    nid
}

/// Creates a crisp 32x32 ARGB circular icon in memory (Emerald green when active, Gray when paused).
fn create_circle_icon(active: bool) -> HICON {
    const SIZE: i32 = 32;
    let (r, g, b) = if active {
        (16u8, 185u8, 129u8) // Emerald green
    } else {
        (156u8, 163u8, 175u8) // Muted gray
    };

    unsafe {
        let bmi = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: SIZE,
                biHeight: -SIZE, // Top-down DIB
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };

        let mut bits: *mut std::ffi::c_void = std::ptr::null_mut();
        let hdc = CreateCompatibleDC(None);
        let Ok(hbm_color) = CreateDIBSection(hdc, &bmi, DIB_RGB_COLORS, &mut bits, None, 0) else {
            let _ = DeleteDC(hdc);
            return HICON::default();
        };

        if !bits.is_null() {
            let pixels = std::slice::from_raw_parts_mut(bits as *mut u32, (SIZE * SIZE) as usize);
            let center = (SIZE as f32 - 1.0) / 2.0;
            let radius = 14.0f32;

            for y in 0..SIZE {
                for x in 0..SIZE {
                    let dx = x as f32 - center;
                    let dy = y as f32 - center;
                    let dist = (dx * dx + dy * dy).sqrt();
                    let idx = (y * SIZE + x) as usize;

                    if dist <= radius {
                        // Draw a clean white checkmark inside the circle.
                        let is_check = (x >= 9 && x <= 14 && (y - (16 + (x - 9))).abs() <= 1)
                            || (x >= 14 && x <= 23 && (y - (21 - (x - 14))).abs() <= 1);
                        if is_check {
                            pixels[idx] = 0xFF_FF_FF_FF;
                        } else {
                            pixels[idx] =
                                (0xFFu32 << 24) | ((r as u32) << 16) | ((g as u32) << 8) | (b as u32);
                        }
                    } else {
                        pixels[idx] = 0x00_00_00_00;
                    }
                }
            }
        }

        let old = SelectObject(hdc, hbm_color);
        SelectObject(hdc, old);
        let _ = DeleteDC(hdc);

        let hbm_mask = CreateBitmap(SIZE, SIZE, 1, 1, None);
        let icon_info = ICONINFO {
            fIcon: true.into(),
            xHotspot: 0,
            yHotspot: 0,
            hbmMask: hbm_mask,
            hbmColor: hbm_color,
        };
        let hicon = CreateIconIndirect(&icon_info).unwrap_or_default();

        let _ = DeleteObject(hbm_color);
        let _ = DeleteObject(hbm_mask);
        hicon
    }
}

fn is_autostart_enabled() -> bool {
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

fn set_autostart(enable: bool) {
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
