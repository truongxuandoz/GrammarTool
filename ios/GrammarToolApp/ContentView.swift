import SwiftUI

struct ContentView: View {
    @State private var baseUrl: String = SettingsStore.shared.baseUrl
    @State private var model: String = SettingsStore.shared.model
    @State private var apiKey: String = SettingsStore.shared.apiKey
    @State private var targetLang: String = SettingsStore.shared.targetLang
    @State private var autoCheck: Bool = SettingsStore.shared.autoCheckEnabled
    @State private var testDraft: String = ""
    @State private var savedBanner: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Cách bật bàn phím GrammarTool") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. Mở Cài đặt (Settings) -> Cài đặt chung (General) -> Bàn phím (Keyboard).")
                        Text("2. Chọn Bàn phím -> Thêm bàn phím mới -> GrammarTool.")
                        Text("3. Chọn GrammarTool -> Bật Cho phép truy cập đầy đủ (Allow Full Access) để bàn phím gọi AI kiểm tra ngữ pháp.")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                    Button("Mở Cài đặt iOS") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }

                Section("Cấu hình AI Gateway") {
                    TextField("Base URL", text: $baseUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Model", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API Key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Picker("Ngôn ngữ kiểm tra", selection: $targetLang) {
                        Text("English (US)").tag("en-US")
                        Text("English (UK)").tag("en-GB")
                    }

                    Toggle("Tự động kiểm tra sau khi ngừng gõ", isOn: $autoCheck)

                    Button {
                        SettingsStore.shared.baseUrl = baseUrl
                        SettingsStore.shared.model = model
                        SettingsStore.shared.apiKey = apiKey
                        SettingsStore.shared.targetLang = targetLang
                        SettingsStore.shared.autoCheckEnabled = autoCheck
                        savedBanner = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            savedBanner = false
                        }
                    } label: {
                        HStack {
                            Text(savedBanner ? "Đã lưu cấu hình" : "Lưu cấu hình")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.086, green: 0.639, blue: 0.290))
                }

                Section("Gõ thử bàn phím") {
                    TextField("Chạm vào đây và đổi sang bàn phím GrammarTool...", text: $testDraft, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("GrammarTool")
        }
    }
}
