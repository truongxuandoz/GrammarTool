use std::ffi::c_void;
use std::mem::size_of;
use std::thread;
use std::time::Duration;
use windows::core::BSTR;
use windows::Win32::Foundation::{HANDLE, HWND, POINT};
use windows::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, SetForegroundWindow};
use windows::Win32::System::Com::{
    CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_INPROC_SERVER,
    COINIT_APARTMENTTHREADED, SAFEARRAY,
};
use windows::Win32::System::DataExchange::{
    CloseClipboard, EmptyClipboard, GetClipboardData, OpenClipboard, SetClipboardData,
};
use windows::Win32::System::Memory::{GlobalAlloc, GlobalLock, GlobalUnlock, GMEM_MOVEABLE};
use windows::Win32::System::Ole::{
    SafeArrayAccessData, SafeArrayDestroy, SafeArrayGetDim, SafeArrayGetLBound, SafeArrayGetUBound,
    SafeArrayUnaccessData,
};
use windows::Win32::UI::Accessibility::{
    CUIAutomation, IUIAutomation, IUIAutomationElement, IUIAutomationTextPattern,
    IUIAutomationTextRange, IUIAutomationValuePattern, TextPatternRangeEndpoint_End,
    TextPatternRangeEndpoint_Start, TextUnit_Character, UIA_ComboBoxControlTypeId,
    UIA_DocumentControlTypeId, UIA_EditControlTypeId, UIA_IsReadOnlyAttributeId,
    UIA_TextPatternId, UIA_ValuePatternId,
};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYEVENTF_KEYUP, KEYEVENTF_UNICODE,
    VIRTUAL_KEY, VK_BACK, VK_C, VK_CONTROL, VK_MENU, VK_SHIFT,
};

/// Screen-space rectangle in physical pixels.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ScreenRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// Snapshot of the currently focused editable control.
pub struct FocusedTextContext {
    pub control_name: String,
    pub class_name: String,
    pub text: String,
    pub control_rect: ScreenRect,
    doc_range: Option<IUIAutomationTextRange>,
    automation: IUIAutomation,
    element: IUIAutomationElement,
}

impl FocusedTextContext {
    /// Returns true if the control supports UIA TextPattern (enabling exact per-word coordinates).
    pub fn supports_exact_rects(&self) -> bool {
        self.doc_range.is_some()
    }

    /// Returns true if the screen point `(x, y)` is visually unobstructed and hits this focused
    /// control (or a child text node inside it), filtering out words hidden behind sticky headers
    /// (like Google Translate's top bar) or overlapping windows.
    fn is_point_visible_on_control(&self, x: i32, y: i32) -> bool {
        unsafe {
            let Ok(hit) = self.automation.ElementFromPoint(POINT { x, y }) else {
                return false;
            };
            if self
                .automation
                .CompareElements(&hit, &self.element)
                .map(|b| b.as_bool())
                .unwrap_or(false)
            {
                return true;
            }
            // In contenteditable editors (Messenger, Word, Notion), ElementFromPoint may hit
            // an inner text/paragraph child element; walk up a few ancestors to verify membership.
            if let Ok(walker) = self.automation.RawViewWalker() {
                let mut cur = hit;
                for _ in 0..4 {
                    let Ok(parent) = walker.GetParentElement(&cur) else {
                        break;
                    };
                    if self
                        .automation
                        .CompareElements(&parent, &self.element)
                        .map(|b| b.as_bool())
                        .unwrap_or(false)
                    {
                        return true;
                    }
                    cur = parent;
                }
            }
            false
        }
    }

    /// Computes exact screen bounding rectangles for a character span `[char_start, char_end)`,
    /// automatically filtering out rectangles occluded by sticky headers or scrolled off-screen.
    pub fn get_span_rects(&self, char_start: usize, char_end: usize) -> Vec<ScreenRect> {
        let Some(doc_range) = &self.doc_range else {
            return Vec::new();
        };

        if char_end <= char_start {
            return Vec::new();
        }

        unsafe {
            let Ok(span_range) = doc_range.Clone() else {
                return Vec::new();
            };

            let _ = span_range.MoveEndpointByRange(
                TextPatternRangeEndpoint_End,
                &span_range,
                TextPatternRangeEndpoint_Start,
            );

            let Ok(_) = span_range.MoveEndpointByUnit(
                TextPatternRangeEndpoint_Start,
                TextUnit_Character,
                char_start as i32,
            ) else {
                return Vec::new();
            };

            let span_len = (char_end - char_start) as i32;
            let Ok(_) = span_range.MoveEndpointByUnit(
                TextPatternRangeEndpoint_End,
                TextUnit_Character,
                span_len,
            ) else {
                return Vec::new();
            };

            let Ok(sa_ptr) = span_range.GetBoundingRectangles() else {
                return Vec::new();
            };

            extract_rects_from_safearray(sa_ptr)
                .into_iter()
                .filter(|r| {
                    if r.width <= 1.0 || r.height <= 1.0 {
                        return false;
                    }
                    let cx = (r.x + r.width * 0.5) as i32;
                    let cy = (r.y + r.height * 0.5) as i32;
                    self.is_point_visible_on_control(cx, cy)
                })
                .collect()
        }
    }
}

/// Reads focused text controls via Windows UI Automation (COM).
pub struct UiaReader {
    automation: IUIAutomation,
}

impl UiaReader {
    /// Initializes COM on the current thread and creates a `CUIAutomation` instance.
    pub fn new() -> Result<Self, String> {
        unsafe {
            // S_OK or S_FALSE (already initialized on this thread) are both acceptable.
            let hr = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
            if hr.is_err() {
                return Err(format!("CoInitializeEx failed: {hr:?}"));
            }

            let automation: IUIAutomation =
                CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER)
                    .map_err(|e| format!("Failed to create CUIAutomation: {e}"))?;

            Ok(Self { automation })
        }
    }

    /// Reads the currently focused UI element if it exposes text via TextPattern or ValuePattern.
    pub fn read_focused_text(&self) -> Result<Option<FocusedTextContext>, String> {
        unsafe {
            let element: IUIAutomationElement = match self.automation.GetFocusedElement() {
                Ok(el) => el,
                Err(_) => return Ok(None),
            };

            // Ignore our own process and Windows Terminal / PowerShell consoles to prevent feedback loops.
            if let Ok(pid) = element.CurrentProcessId() {
                if pid as u32 == std::process::id() {
                    return Ok(None);
                }
            }

            let control_name = element
                .CurrentName()
                .map(|b| b.to_string())
                .unwrap_or_default();
            let class_name = element
                .CurrentClassName()
                .map(|b| b.to_string())
                .unwrap_or_default();

            if matches!(
                class_name.as_str(),
                "ConsoleWindowClass"
                    | "CASCADIA_HOSTING_WINDOW_CLASS"
                    | "PseudoConsoleWindow"
                    | "TermControl"
            ) || control_name.contains("PowerShell")
                || control_name.contains("Command Prompt")
                || control_name.contains("Windows Terminal")
            {
                return Ok(None);
            }

            // Only inspect editable controls (Edit boxes, ComboBox textareas like Google Translate,
            // RichEdit, contenteditable, Word documents). Never inspect read-only webpages or sidebars.
            let control_type = match element.CurrentControlType() {
                Ok(ct) => ct,
                Err(_) => return Ok(None),
            };
            if control_type != UIA_EditControlTypeId
                && control_type != UIA_ComboBoxControlTypeId
                && control_type != UIA_DocumentControlTypeId
            {
                return Ok(None);
            }

            // On Chrome/Edge, the read-only webpage container itself has ControlType == Document
            // and ClassName == "Chrome_RenderWidgetHostHWND", whereas actual editable inputs
            // (<input>, <textarea>, contenteditable) expose ControlType == Edit.
            if control_type == UIA_DocumentControlTypeId
                && class_name == "Chrome_RenderWidgetHostHWND"
            {
                return Ok(None);
            }

            // If ValuePattern reports read-only, skip immediately.
            if let Ok(value_pattern) =
                element.GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId)
            {
                if let Ok(is_ro) = value_pattern.CurrentIsReadOnly() {
                    if is_ro.as_bool() {
                        return Ok(None);
                    }
                }
            }

            let control_rect = element
                .CurrentBoundingRectangle()
                .map(|r| ScreenRect {
                    x: r.left as f64,
                    y: r.top as f64,
                    width: (r.right - r.left) as f64,
                    height: (r.bottom - r.top) as f64,
                })
                .unwrap_or(ScreenRect {
                    x: 0.0,
                    y: 0.0,
                    width: 0.0,
                    height: 0.0,
                });

            // 1. Prefer TextPattern (Word, Chrome/Edge editors, Notepad, RichEdit, Electron apps)
            if let Ok(text_pattern) =
                element.GetCurrentPatternAs::<IUIAutomationTextPattern>(UIA_TextPatternId)
            {
                if let Ok(doc_range) = text_pattern.DocumentRange() {
                    // Reject read-only TextPattern documents (e.g., web articles, PDF viewers).
                    if let Ok(ro_val) = doc_range.GetAttributeValue(UIA_IsReadOnlyAttributeId) {
                        if bool::try_from(&ro_val).unwrap_or(false) {
                            return Ok(None);
                        }
                    }

                    if let Ok(bstr) = doc_range.GetText(-1) {
                        let text = bstr.to_string();
                        return Ok(Some(FocusedTextContext {
                            control_name,
                            class_name,
                            text,
                            control_rect,
                            doc_range: Some(doc_range),
                            automation: self.automation.clone(),
                            element,
                        }));
                    }
                }
            }

            // 2. Fallback to ValuePattern (simple single-line inputs)
            if let Ok(value_pattern) =
                element.GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId)
            {
                if let Ok(bstr) = value_pattern.CurrentValue() {
                    let text = bstr.to_string();
                    return Ok(Some(FocusedTextContext {
                        control_name,
                        class_name,
                        text,
                        control_rect,
                        doc_range: None,
                        automation: self.automation.clone(),
                        element,
                    }));
                }
            }

            Ok(None)
        }
    }

    /// Reads the currently highlighted text directly from the focused control via UIA `GetSelection`.
    pub fn get_selected_text(&self) -> Option<String> {
        unsafe {
            let element = self.automation.GetFocusedElement().ok()?;
            let text_pattern = element
                .GetCurrentPatternAs::<IUIAutomationTextPattern>(UIA_TextPatternId)
                .ok()?;
            let ranges = text_pattern.GetSelection().ok()?;
            let len = ranges.Length().ok()?;
            for i in 0..len {
                if let Ok(range) = ranges.GetElement(i) {
                    if let Ok(bstr) = range.GetText(-1) {
                        let s = bstr.to_string();
                        if !s.trim().is_empty() {
                            return Some(s);
                        }
                    }
                }
            }
            None
        }
    }

    /// Selects the character range `[char_start, char_end)` in the currently focused text control
    /// and replaces it with `replacement` using Unicode `SendInput` (preserving the user's clipboard).
    pub fn replace_span(
        &self,
        char_start: usize,
        char_end: usize,
        replacement: &str,
    ) -> Result<(), String> {
        if char_end <= char_start {
            return Err("Invalid character span".to_string());
        }

        unsafe {
            let element = self
                .automation
                .GetFocusedElement()
                .map_err(|e| format!("No focused element: {e}"))?;

            if let Ok(text_pattern) =
                element.GetCurrentPatternAs::<IUIAutomationTextPattern>(UIA_TextPatternId)
            {
                if let Ok(doc_range) = text_pattern.DocumentRange() {
                    if let Ok(span_range) = doc_range.Clone() {
                        let _ = span_range.MoveEndpointByRange(
                            TextPatternRangeEndpoint_End,
                            &span_range,
                            TextPatternRangeEndpoint_Start,
                        );
                        if span_range
                            .MoveEndpointByUnit(
                                TextPatternRangeEndpoint_Start,
                                TextUnit_Character,
                                char_start as i32,
                            )
                            .is_ok()
                            && span_range
                                .MoveEndpointByUnit(
                                    TextPatternRangeEndpoint_End,
                                    TextUnit_Character,
                                    (char_end - char_start) as i32,
                                )
                                .is_ok()
                            && span_range.Select().is_ok()
                        {
                            thread::sleep(Duration::from_millis(25));
                            if replacement == "<remove>" || replacement.is_empty() {
                                send_backspace();
                            } else {
                                send_unicode_text(replacement);
                            }
                            return Ok(());
                        }
                    }
                }
            }

            // Fallback for `<textarea>` / `<input>` controls (e.g., Google Translate) via ValuePattern.
            if let Ok(value_pattern) =
                element.GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId)
            {
                if let Ok(bstr) = value_pattern.CurrentValue() {
                    let full = bstr.to_string();
                    let chars: Vec<char> = full.chars().collect();
                    if char_end <= chars.len() {
                        let repl = if replacement == "<remove>" {
                            ""
                        } else {
                            replacement
                        };
                        let updated: String = chars[..char_start]
                            .iter()
                            .collect::<String>()
                            + repl
                            + &chars[char_end..].iter().collect::<String>();
                        value_pattern
                            .SetValue(&BSTR::from(updated))
                            .map_err(|e| format!("ValuePattern::SetValue failed: {e}"))?;
                        return Ok(());
                    }
                }
            }

            Err("Focused element does not support TextPattern or ValuePattern replacement".to_string())
        }
    }
}

/// Sends a single Backspace keystroke to delete the active selection.
unsafe fn send_backspace() {
    let inputs = [
        INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: VK_BACK,
                    wScan: 0,
                    dwFlags: Default::default(),
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        },
        INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: VK_BACK,
                    wScan: 0,
                    dwFlags: KEYEVENTF_KEYUP,
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        },
    ];
    let _ = SendInput(&inputs, size_of::<INPUT>() as i32);
}

/// Types arbitrary Unicode text via `SendInput` without touching the system clipboard.
unsafe fn send_unicode_text(text: &str) {
    let mut inputs = Vec::with_capacity(text.len() * 2);
    for code_unit in text.encode_utf16() {
        inputs.push(INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: Default::default(),
                    wScan: code_unit,
                    dwFlags: KEYEVENTF_UNICODE,
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        });
        inputs.push(INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: Default::default(),
                    wScan: code_unit,
                    dwFlags: KEYEVENTF_UNICODE | KEYEVENTF_KEYUP,
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        });
    }
    if !inputs.is_empty() {
        let _ = SendInput(&inputs, size_of::<INPUT>() as i32);
    }
}

impl Drop for UiaReader {
    fn drop(&mut self) {
        unsafe {
            CoUninitialize();
        }
    }
}

/// Unpacks a UIA `SAFEARRAY` of `f64` quads `[left, top, width, height]` and destroys it.
unsafe fn extract_rects_from_safearray(sa_ptr: *mut SAFEARRAY) -> Vec<ScreenRect> {
    if sa_ptr.is_null() {
        return Vec::new();
    }

    let mut rects = Vec::new();

    if SafeArrayGetDim(sa_ptr) == 1 {
        if let (Ok(lbound), Ok(ubound)) = (
            SafeArrayGetLBound(sa_ptr, 1),
            SafeArrayGetUBound(sa_ptr, 1),
        ) {
            if ubound >= lbound {
                let count = (ubound - lbound + 1) as usize;
                let mut data_ptr: *mut c_void = std::ptr::null_mut();

                if SafeArrayAccessData(sa_ptr, &mut data_ptr).is_ok() && !data_ptr.is_null() {
                    let slice = std::slice::from_raw_parts(data_ptr as *const f64, count);
                    for chunk in slice.chunks_exact(4) {
                        rects.push(ScreenRect {
                            x: chunk[0],
                            y: chunk[1],
                            width: chunk[2],
                            height: chunk[3],
                        });
                    }
                    let _ = SafeArrayUnaccessData(sa_ptr);
                }
            }
        }
    }

    let _ = SafeArrayDestroy(sa_ptr);
    rects
}

const CF_UNICODETEXT_FMT: u32 = 13;

/// Returns the raw HWND of the currently focused foreground window.
pub fn current_foreground_hwnd() -> isize {
    unsafe { GetForegroundWindow().0 as isize }
}

/// Copies `text` to the Windows clipboard (used by the Quick Rewrite "Copy" button).
pub fn copy_to_clipboard(text: &str) -> bool {
    unsafe { set_clipboard_text(text) }
}

/// Copies the currently highlighted text in `target_hwnd` using paced Ctrl+C,
/// returning `(selected_text, previous_clipboard_text)` so the caller can restore the clipboard later.
pub fn grab_selected_text(target_hwnd: isize) -> Option<(String, Option<String>)> {
    unsafe {
        if target_hwnd != 0 {
            let _ = SetForegroundWindow(HWND(target_hwnd as *mut _));
            thread::sleep(Duration::from_millis(50));
        }

        let prev = get_clipboard_text();
        clear_clipboard();

        release_modifiers();
        thread::sleep(Duration::from_millis(50));
        send_ctrl_key(VK_C);
        thread::sleep(Duration::from_millis(180));

        let selected = get_clipboard_text().filter(|s| !s.trim().is_empty());
        match selected {
            Some(text) => Some((text, prev)),
            None => {
                if let Some(old) = prev {
                    set_clipboard_text(&old);
                }
                None
            }
        }
    }
}

/// Replaces the currently highlighted text in `target_hwnd` by typing `replacement` directly
/// via `SendInput` (`KEYEVENTF_UNICODE`), avoiding `Ctrl+V` scan-code/clipboard races.
pub fn paste_replacement_text(target_hwnd: isize, replacement: &str, restore_prev: Option<String>) {
    unsafe {
        if target_hwnd != 0 {
            let _ = SetForegroundWindow(HWND(target_hwnd as *mut _));
        }
        // Let the floating preview window finish hiding and target focus settle.
        thread::sleep(Duration::from_millis(70));
        release_modifiers();
        thread::sleep(Duration::from_millis(20));

        // Send in small chunks so React/Lexical editors (Messenger, Discord, Notion) never drop chars.
        let units: Vec<u16> = replacement.encode_utf16().collect();
        for chunk in units.chunks(24) {
            let mut inputs = Vec::with_capacity(chunk.len() * 2);
            for &code_unit in chunk {
                inputs.push(INPUT {
                    r#type: INPUT_KEYBOARD,
                    Anonymous: INPUT_0 {
                        ki: KEYBDINPUT {
                            wVk: Default::default(),
                            wScan: code_unit,
                            dwFlags: KEYEVENTF_UNICODE,
                            time: 0,
                            dwExtraInfo: 0,
                        },
                    },
                });
                inputs.push(INPUT {
                    r#type: INPUT_KEYBOARD,
                    Anonymous: INPUT_0 {
                        ki: KEYBDINPUT {
                            wVk: Default::default(),
                            wScan: code_unit,
                            dwFlags: KEYEVENTF_UNICODE | KEYEVENTF_KEYUP,
                            time: 0,
                            dwExtraInfo: 0,
                        },
                    },
                });
            }
            let _ = SendInput(&inputs, size_of::<INPUT>() as i32);
            thread::sleep(Duration::from_millis(8));
        }

        if let Some(old) = restore_prev {
            set_clipboard_text(&old);
        }
    }
}

unsafe fn release_modifiers() {
    let inputs = [
        key_input(VK_SHIFT, true),
        key_input(VK_CONTROL, true),
        key_input(VK_MENU, true),
    ];
    let _ = SendInput(&inputs, size_of::<INPUT>() as i32);
}

unsafe fn send_ctrl_key(vk: VIRTUAL_KEY) {
    let ctrl_down = [key_input(VK_CONTROL, false)];
    let vk_down = [key_input(vk, false)];
    let vk_up = [key_input(vk, true)];
    let ctrl_up = [key_input(VK_CONTROL, true)];

    let _ = SendInput(&ctrl_down, size_of::<INPUT>() as i32);
    thread::sleep(Duration::from_millis(18));
    let _ = SendInput(&vk_down, size_of::<INPUT>() as i32);
    thread::sleep(Duration::from_millis(18));
    let _ = SendInput(&vk_up, size_of::<INPUT>() as i32);
    thread::sleep(Duration::from_millis(18));
    let _ = SendInput(&ctrl_up, size_of::<INPUT>() as i32);
}

fn key_input(vk: VIRTUAL_KEY, up: bool) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: vk,
                wScan: 0,
                dwFlags: if up {
                    KEYEVENTF_KEYUP
                } else {
                    Default::default()
                },
                time: 0,
                dwExtraInfo: 0,
            },
        },
    }
}

unsafe fn clear_clipboard() {
    if OpenClipboard(None).is_ok() {
        let _ = EmptyClipboard();
        let _ = CloseClipboard();
    }
}

unsafe fn get_clipboard_text() -> Option<String> {
    if OpenClipboard(None).is_err() {
        return None;
    }
    let result = (|| {
        let handle = GetClipboardData(CF_UNICODETEXT_FMT).ok()?;
        let ptr = GlobalLock(windows::Win32::Foundation::HGLOBAL(handle.0)) as *const u16;
        if ptr.is_null() {
            return None;
        }
        let mut len = 0usize;
        while *ptr.add(len) != 0 {
            len += 1;
        }
        let slice = std::slice::from_raw_parts(ptr, len);
        let text = String::from_utf16_lossy(slice);
        let _ = GlobalUnlock(windows::Win32::Foundation::HGLOBAL(handle.0));
        Some(text)
    })();
    let _ = CloseClipboard();
    result
}

unsafe fn set_clipboard_text(text: &str) -> bool {
    if OpenClipboard(None).is_err() {
        return false;
    }
    let _ = EmptyClipboard();
    let wide: Vec<u16> = text.encode_utf16().chain(std::iter::once(0)).collect();
    let bytes = wide.len() * size_of::<u16>();

    let ok = match GlobalAlloc(GMEM_MOVEABLE, bytes) {
        Ok(hmem) => {
            let ptr = GlobalLock(hmem) as *mut u16;
            if !ptr.is_null() {
                std::ptr::copy_nonoverlapping(wide.as_ptr(), ptr, wide.len());
                let _ = GlobalUnlock(hmem);
                SetClipboardData(CF_UNICODETEXT_FMT, HANDLE(hmem.0)).is_ok()
            } else {
                false
            }
        }
        Err(_) => false,
    };

    let _ = CloseClipboard();
    ok
}
