# GrammarTool (Rust)

Ứng dụng desktop kiểm tra ngữ pháp tiếng Anh viết thuần bằng **Rust**, tích hợp trực tiếp vào **Microsoft Word, Chrome/Edge, Notepad, Slack...** qua Windows UI Automation + Transparent Overlay (kiến trúc Hybrid 2 tầng tương tự Grammarly).

## Tính năng nổi bật
* **Tầng 1 (Offline <2ms):** `harper-core` + bộ luật ngữ pháp mở rộng (hòa hợp chủ ngữ – động từ, thì, câu điều kiện, mạo từ, giới từ, cấu trúc song song, câu hỏi gián tiếp...).
* **Tầng 2 (Deep AI):** Kết nối OpenAI-compatible API (`minimax-m3.1-flash` qua Hermes) chạy bất đồng bộ sau khi ngừng gõ `0.9s` để bắt các lỗi ngữ nghĩa sâu (*Dangling Modifier*, *Run-on Sentence*, *Past Perfect*).
* **Overlay trong suốt chuẩn DPI:** Gạch chân **Đỏ** (ngữ pháp/chính tả), **Xanh dương** (style), **Tím** (AI) + chấm tròn đếm lỗi ở góc ô nhập liệu.
* **Thẻ gợi ý nổi (Popup Card):** Có đổ bóng native Windows, không cướp focus khi click, hỗ trợ **click để tự sửa ngay** (không đụng Clipboard) và nút **Ignore** lưu vào từ điển cá nhân (`%APPDATA%\GrammarTool\ignored.txt`).
* **System Tray:** Chạy nền không hiện cửa sổ đen, menu chuột phải cho phép *Tạm dừng / Bật lại*, *Bật/Tắt Deep AI*, *Tự khởi động cùng Windows* và *Thoát*.
* **Thông minh:** Tự bỏ qua trang web chỉ đọc (sidebar/bài báo) và tự im lặng khi bạn gõ tiếng Việt.

## Cấu trúc Workspace

```text
GrammarTool/
├── .env                        # HERMES_API_KEY / HERMES_BASE_URL / HERMES_MODEL (đã .gitignore)
├── Cargo.toml                  # Cargo Workspace
└── crates/
    ├── grammar-engine/         # Tầng 1 (harper-core + custom_rules) & Tầng 2 (AI checker)
    ├── win-uia/                # Windows UI Automation: đọc text, lấy tọa độ, tự thay thế text
    ├── overlay-app/            # Ứng dụng Desktop hoàn chỉnh (Overlay + Popup + System Tray)
    └── poc-cli/                # Bản CLI dùng để debug tọa độ UIA
```

## Cách chạy

* **Bản hoàn chỉnh (không cửa sổ đen, chạy nền ở System Tray):**
  Mở trực tiếp file `target\release\overlay-app.exe` (hoặc chạy `cargo build --release -p overlay-app` sau khi chỉnh sửa).
* **Chạy chế độ Dev (có log console):**
  ```powershell
  cargo run -p overlay-app
  ```
* **Chạy kiểm thử (Unit Tests):**
  ```powershell
  cargo test --workspace
  ```
