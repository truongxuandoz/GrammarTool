import SwiftUI
import UIKit

private let brandGreen = Color(red: 0.086, green: 0.639, blue: 0.290)

private func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

private func openSystemSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url, options: [:], completionHandler: nil)
}

private func isGrammarKeyboardEnabledInSystem() -> Bool {
    guard let bundleId = Bundle.main.bundleIdentifier else { return false }
    let kbPrefix = bundleId + "."
    let modes = UITextInputMode.activeInputModes
    for mode in modes {
        let desc = mode.description
        if desc.contains(kbPrefix) || desc.contains("GrammarKeyboard") {
            return true
        }
    }
    return false
}

private func copySyncPayloadToClipboard() -> String {
    let payload = SettingsStore.shared.exportSyncPayload()
    UIPasteboard.general.string = payload
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    return "Đã chép gói đồng bộ — mở bàn phím → bấm biểu tượng thanh trượt → bấm Sync."
}

struct ContentView: View {
    var body: some View {
        TabView {
            HomeStudioView()
                .tabItem {
                    Label("Trang chủ", systemImage: "square.and.pencil")
                }

            SynonymsBandView()
                .tabItem {
                    Label("Từ đồng nghĩa", systemImage: "text.book.closed")
                }

            KeyboardSettingsView()
                .tabItem {
                    Label("Bàn phím", systemImage: "keyboard")
                }

            AiSettingsView()
                .tabItem {
                    Label("Cài đặt", systemImage: "slider.horizontal.3")
                }
        }
        .tint(brandGreen)
    }
}

// MARK: - Tab 1: Homepage Dashboard & Writing Studio

struct HomeStudioView: View {
    @State private var draft: String = "Hello team, this are an test draft. Yesterday we discussed about the timeline, and I look forward to see everyone."
    @State private var issues: [GrammarSuggestion] = []
    @State private var explanations: [String: String] = [:]
    @State private var isChecking = false
    @State private var isRewriting = false
    @State private var statusMsg = ""
    @State private var syncBanner = ""
    @State private var fixesTotal = SettingsStore.shared.fixesCount
    @State private var kbEnabled = isGrammarKeyboardEnabledInSystem()
    @State private var showSetupGuide = !isGrammarKeyboardEnabledInSystem()
    @FocusState private var isEditorFocused: Bool

    private var wordCount: Int {
        draft.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    private var score: Int {
        wordCount == 0 ? 100 : max(40, 100 - issues.count * 8)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Keyboard Status & Quick Sync Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(kbEnabled ? brandGreen : Color.orange)
                                .frame(width: 9, height: 9)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(kbEnabled ? "Bàn phím GrammarTool đã sẵn sàng" : "Chưa kích hoạt bàn phím GrammarTool")
                                    .font(.subheadline.weight(.semibold))
                                Text("AI: \(SettingsStore.shared.model) · \(SettingsStore.shared.textShortcuts.count) từ viết tắt")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showSetupGuide.toggle()
                                }
                            } label: {
                                Text(showSetupGuide ? "Ẩn hướng dẫn" : "Hướng dẫn")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(brandGreen)
                            }
                        }

                        if showSetupGuide {
                            Divider()
                            VStack(alignment: .leading, spacing: 10) {
                                SetupStepRow(
                                    num: "1",
                                    title: "Thêm bàn phím GrammarTool",
                                    detail: "Vào Cài đặt iOS → Bàn phím → Thêm bàn phím mới → chọn GrammarTool."
                                )
                                SetupStepRow(
                                    num: "2",
                                    title: "Bật Cho phép truy cập đầy đủ",
                                    detail: "Chạm GrammarTool trong danh sách bàn phím và bật Allow Full Access để dùng AI & đồng bộ."
                                )
                                SetupStepRow(
                                    num: "3",
                                    title: "Đồng bộ cài đặt (KSign / Sideload)",
                                    detail: "Bấm nút Đồng bộ bên dưới → mở bàn phím → bấm biểu tượng thanh trượt → bấm Sync."
                                )
                            }
                        }

                        HStack(spacing: 8) {
                            Button {
                                openSystemSettings()
                            } label: {
                                Label("Mở Cài đặt iOS", systemImage: "gearshape")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                syncBanner = copySyncPayloadToClipboard()
                            } label: {
                                Label("Đồng bộ bàn phím", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(brandGreen)
                        }

                        if !syncBanner.isEmpty {
                            Text(syncBanner)
                                .font(.caption)
                                .foregroundStyle(brandGreen)
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color(.separator).opacity(0.4), lineWidth: 0.6)
                    )

                    // 2. Compact Metrics Row
                    HStack(spacing: 10) {
                        StatCard(title: "Điểm viết", value: "\(score)/100")
                        StatCard(title: "Lỗi phát hiện", value: "\(issues.count)")
                        StatCard(title: "Đã sửa", value: "\(fixesTotal)")
                    }

                    // 3. Writing Studio Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Soạn thảo & Kiểm tra")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(wordCount) từ")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        TextEditor(text: $draft)
                            .focused($isEditorFocused)
                            .frame(minHeight: 126)
                            .padding(8)
                            .scrollContentBackground(.hidden)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(isEditorFocused ? brandGreen.opacity(0.7) : Color(.separator), lineWidth: 0.8)
                            )

                        HStack(spacing: 8) {
                            Button {
                                runCheck()
                            } label: {
                                Label(isChecking ? "Đang kiểm tra..." : "Kiểm tra ngữ pháp", systemImage: "checkmark.circle")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(brandGreen)
                            .disabled(isChecking || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button {
                                draft = ""
                                issues = []
                                statusMsg = ""
                            } label: {
                                Image(systemName: "trash")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // 4. AI Rewrite Bar
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Viết lại câu bằng AI")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if isRewriting {
                                ProgressView().scaleEffect(0.8)
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                RewriteToneButton(title: "Tự nhiên") { runRewrite("natural") }
                                RewriteToneButton(title: "Chuyên nghiệp") { runRewrite("professional") }
                                RewriteToneButton(title: "Ngắn gọn") { runRewrite("concise") }
                                RewriteToneButton(title: "Lịch sự") { runRewrite("friendly") }
                                RewriteToneButton(title: "Học thuật C1") { runRewrite("ielts") }
                                RewriteToneButton(title: "Việt → Anh") { runRewrite("vietlish") }
                            }
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    if !statusMsg.isEmpty {
                        Text(statusMsg)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }

                    // 5. Issue Cards
                    if !issues.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Gợi ý sửa lỗi (\(issues.count))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)

                            ForEach(issues) { item in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text(item.kind.uppercased())
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Button("Bỏ qua") {
                                            SettingsStore.shared.addIgnored(item.original)
                                            issues.removeAll { $0.id == item.id }
                                        }
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }

                                    HStack(spacing: 6) {
                                        Text(item.original)
                                            .strikethrough()
                                            .foregroundStyle(.secondary)
                                        Text("→")
                                            .foregroundStyle(.secondary)
                                        Text(item.suggestion)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(brandGreen)
                                    }
                                    .font(.subheadline)

                                    Text(item.message)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)

                                    if let vi = explanations[item.id] {
                                        Text(vi)
                                            .font(.caption)
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(Color(.tertiarySystemBackground))
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                    }

                                    HStack(spacing: 10) {
                                        Button("Sửa ngay") {
                                            applyFix(item)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                        .tint(brandGreen)

                                        Button("Giải thích (VI)") {
                                            explain(item)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                                .padding(12)
                                .background(Color(.secondarySystemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("GrammarTool")
            .toolbar {
                if isEditorFocused {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Ẩn phím") {
                            isEditorFocused = false
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .onAppear {
                kbEnabled = isGrammarKeyboardEnabledInSystem()
                fixesTotal = SettingsStore.shared.fixesCount
            }
        }
    }

    private func runCheck() {
        isEditorFocused = false
        dismissKeyboard()
        isChecking = true
        statusMsg = ""
        let text = draft
        Task {
            do {
                let found = try await AiGrammarClient.shared.checkGrammar(text: text)
                await MainActor.run {
                    issues = found.filter { !SettingsStore.shared.isIgnored($0.original) }
                    statusMsg = issues.isEmpty ? "Không phát hiện lỗi ngữ pháp." : ""
                    isChecking = false
                }
            } catch {
                await MainActor.run {
                    statusMsg = error.localizedDescription
                    isChecking = false
                }
            }
        }
    }

    private func runRewrite(_ tone: String) {
        isEditorFocused = false
        dismissKeyboard()
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isRewriting = true
        statusMsg = ""
        Task {
            do {
                let result = try await AiGrammarClient.shared.rewrite(text: text, tone: tone)
                await MainActor.run {
                    if !result.isEmpty {
                        draft = result
                        issues = []
                        SettingsStore.shared.fixesCount += 1
                        fixesTotal = SettingsStore.shared.fixesCount
                        statusMsg = "Đã viết lại câu."
                    }
                    isRewriting = false
                }
            } catch {
                await MainActor.run {
                    statusMsg = error.localizedDescription
                    isRewriting = false
                }
            }
        }
    }

    private func applyFix(_ item: GrammarSuggestion) {
        if let range = draft.range(of: item.original) {
            draft.replaceSubrange(range, with: item.suggestion)
            issues.removeAll { $0.id == item.id }
            SettingsStore.shared.fixesCount += 1
            fixesTotal = SettingsStore.shared.fixesCount
        }
    }

    private func explain(_ item: GrammarSuggestion) {
        explanations[item.id] = "Đang tải giải thích..."
        let ctx = String(draft.prefix(300))
        Task {
            do {
                let text = try await AiGrammarClient.shared.explainVietnamese(
                    original: item.original,
                    suggestion: item.suggestion,
                    context: ctx
                )
                await MainActor.run {
                    explanations[item.id] = text
                }
            } catch {
                await MainActor.run {
                    explanations[item.id] = error.localizedDescription
                }
            }
        }
    }
}

private struct SetupStepRow: View {
    let num: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(num)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(brandGreen)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct RewriteToneButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(title, action: action)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(.tertiarySystemBackground))
            .foregroundStyle(.primary)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color(.separator), lineWidth: 0.6))
    }
}

// MARK: - Tab 2: Synonyms by IELTS Band

struct SynonymsBandView: View {
    @State private var word = ""
    @State private var context = ""
    @State private var isLoading = false
    @State private var result: BandSynonymResult?
    @State private var errorMsg = ""
    @State private var copiedWord = ""
    @FocusState private var isInputFocused: Bool

    private let quickSamples = ["important", "improve", "good", "problem", "make"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Nhập từ tiếng Anh (vd: important, improve)...", text: $word)
                            .focused($isInputFocused)
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                            .onSubmit { analyze() }
                            .padding(11)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        TextField("Ngữ cảnh câu (tùy chọn)...", text: $context)
                            .focused($isInputFocused)
                            .padding(11)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quickSamples, id: \.self) { sample in
                                    Button(sample) {
                                        word = sample
                                        analyze()
                                    }
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color(.tertiarySystemBackground))
                                    .foregroundStyle(.secondary)
                                    .clipShape(Capsule())
                                }
                            }
                        }

                        Button {
                            analyze()
                        } label: {
                            Text(isLoading ? "Đang phân tích..." : "Phân tích theo Band")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(brandGreen)
                        .disabled(isLoading || word.trimmingCharacters(in: .whitespaces).isEmpty)

                        Text("Band 5–6 cho giao tiếp hàng ngày · Band 6.5–7.5 cho công việc · Band 8.0+ cho IELTS & học thuật.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    if !errorMsg.isEmpty {
                        Text(errorMsg).font(.footnote).foregroundStyle(.red)
                    }

                    if let report = result {
                        Text(report.summary_vi)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        BandSection(title: "Band 5.0 – 6.0 · B1 (Thông dụng)", items: report.band_5_6, copiedWord: $copiedWord)
                        BandSection(title: "Band 6.5 – 7.5 · B2 (Công việc)", items: report.band_65_75, copiedWord: $copiedWord)
                        BandSection(title: "Band 8.0+ · C1–C2 (Học thuật)", items: report.band_8_plus, copiedWord: $copiedWord)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Từ đồng nghĩa")
            .toolbar {
                if isInputFocused {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Ẩn phím") {
                            isInputFocused = false
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
        }
    }

    private func analyze() {
        isInputFocused = false
        dismissKeyboard()
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        isLoading = true
        errorMsg = ""
        Task {
            do {
                let res = try await AiGrammarClient.shared.compareSynonymsByBand(word: w, context: context)
                await MainActor.run {
                    result = res
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    errorMsg = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }
}

private struct BandSection: View {
    let title: String
    let items: [BandSynonymEntry]
    @Binding var copiedWord: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(item.word).font(.headline)
                        Text("\(item.pos) · \(item.cefr)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(copiedWord == item.word ? "Copied" : "Copy") {
                            UIPasteboard.general.string = item.word
                            copiedWord = item.word
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Text(item.meaning_vi).font(.subheadline)
                    Text("Cách dùng: \(item.usage_note_vi)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\"\(item.example)\"")
                        .font(.caption)
                        .italic()
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

// MARK: - Tab 3: Keyboard Settings

struct KeyboardSettingsView: View {
    @State private var haptic = SettingsStore.shared.hapticEnabled
    @State private var autoCap = SettingsStore.shared.autoCapEnabled
    @State private var doubleSpace = SettingsStore.shared.doubleSpacePeriod
    @State private var autoCheck = SettingsStore.shared.autoCheckEnabled
    @State private var shortcutsEnabled = SettingsStore.shared.shortcutsEnabled
    @State private var defaultLang = SettingsStore.shared.defaultInputLang
    @State private var kbSize = SettingsStore.shared.keyboardSize
    @State private var shortcuts = SettingsStore.shared.textShortcuts
    @State private var newShortcutKey = ""
    @State private var newShortcutVal = ""
    @State private var ignoredWords = SettingsStore.shared.ignoredWords
    @State private var newWord = ""
    @State private var testText = ""
    @State private var syncMsg = ""
    @FocusState private var isFieldFocused: Bool

    private var sortedShortcuts: [(key: String, value: String)] {
        shortcuts.sorted { $0.key < $1.key }.map { (key: $0.key, value: $0.value) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Đồng bộ sang bàn phím") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 10) {
                            let autoSyncOn = SettingsStore.shared.isAppGroupAvailable || SettingsStore.shared.isSharedKeychainAvailable
                            Circle()
                                .fill(autoSyncOn ? brandGreen : Color.orange)
                                .frame(width: 8, height: 8)
                                .padding(.top, 5)
                            Text(SettingsStore.shared.isAppGroupAvailable
                                 ? "Đồng bộ tự động đang bật (App Group)."
                                 : (SettingsStore.shared.isSharedKeychainAvailable
                                    ? "Đồng bộ tự động đang bật qua Keychain (tương thích KSign)."
                                    : "Chứng chỉ KSign chặn đồng bộ tự động — hãy bấm nút bên dưới rồi bấm Sync trong bàn phím."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Button {
                            syncMsg = copySyncPayloadToClipboard()
                        } label: {
                            Label("Đồng bộ sang bàn phím", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(brandGreen)

                        if !syncMsg.isEmpty {
                            Text(syncMsg)
                                .font(.caption)
                                .foregroundStyle(brandGreen)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Trải nghiệm gõ") {
                    Toggle("Rung phản hồi (Haptic)", isOn: $haptic)
                        .onChange(of: haptic) { SettingsStore.shared.hapticEnabled = $0; SettingsStore.shared.pushToKeychain() }
                    Toggle("Tự viết hoa đầu câu", isOn: $autoCap)
                        .onChange(of: autoCap) { SettingsStore.shared.autoCapEnabled = $0; SettingsStore.shared.pushToKeychain() }
                    Toggle("Nhấn đúp Space để thêm dấu chấm", isOn: $doubleSpace)
                        .onChange(of: doubleSpace) { SettingsStore.shared.doubleSpacePeriod = $0; SettingsStore.shared.pushToKeychain() }
                    Toggle("Tự động kiểm tra sau khi ngừng gõ", isOn: $autoCheck)
                        .onChange(of: autoCheck) { SettingsStore.shared.autoCheckEnabled = $0; SettingsStore.shared.pushToKeychain() }
                    Toggle("Tự động mở rộng từ viết tắt", isOn: $shortcutsEnabled)
                        .onChange(of: shortcutsEnabled) { SettingsStore.shared.shortcutsEnabled = $0; SettingsStore.shared.pushToKeychain() }
                }

                Section("Ngôn ngữ & Kích thước") {
                    Picker("Ngôn ngữ mặc định", selection: $defaultLang) {
                        Text("English (QWERTY)").tag("EN")
                        Text("Tiếng Việt (Telex)").tag("VI")
                    }
                    .onChange(of: defaultLang) { SettingsStore.shared.defaultInputLang = $0; SettingsStore.shared.pushToKeychain() }

                    Picker("Chiều cao phím", selection: $kbSize) {
                        Text("Gọn").tag("compact")
                        Text("Tiêu chuẩn").tag("standard")
                        Text("Lớn").tag("large")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: kbSize) { SettingsStore.shared.keyboardSize = $0; SettingsStore.shared.pushToKeychain() }
                }

                Section("Từ viết tắt (\(sortedShortcuts.count))") {
                    HStack(spacing: 8) {
                        TextField("Tắt (vd: ko)", text: $newShortcutKey)
                            .focused($isFieldFocused)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .frame(maxWidth: 100)
                        Text("→").foregroundStyle(.secondary)
                        TextField("Nội dung đầy đủ", text: $newShortcutVal)
                            .focused($isFieldFocused)
                        Button("Thêm") {
                            SettingsStore.shared.addShortcut(key: newShortcutKey, value: newShortcutVal)
                            shortcuts = SettingsStore.shared.textShortcuts
                            newShortcutKey = ""
                            newShortcutVal = ""
                            isFieldFocused = false
                            dismissKeyboard()
                        }
                        .disabled(
                            newShortcutKey.trimmingCharacters(in: .whitespaces).isEmpty
                            || newShortcutVal.trimmingCharacters(in: .whitespaces).isEmpty
                        )
                    }

                    ForEach(sortedShortcuts, id: \.key) { item in
                        HStack {
                            Text(item.key)
                                .font(.subheadline.monospaced().weight(.semibold))
                                .foregroundStyle(brandGreen)
                            Text("→")
                                .foregroundStyle(.secondary)
                            Text(item.value)
                                .font(.subheadline)
                        }
                    }
                    .onDelete { idxSet in
                        let current = sortedShortcuts
                        for i in idxSet {
                            SettingsStore.shared.removeShortcut(key: current[i].key)
                        }
                        shortcuts = SettingsStore.shared.textShortcuts
                    }
                }

                Section("Từ điển cá nhân (Bỏ qua lỗi)") {
                    HStack {
                        TextField("Thêm tên riêng / thuật ngữ...", text: $newWord)
                            .focused($isFieldFocused)
                            .textInputAutocapitalization(.never)
                        Button("Thêm") {
                            SettingsStore.shared.addIgnored(newWord)
                            ignoredWords = SettingsStore.shared.ignoredWords
                            newWord = ""
                            isFieldFocused = false
                            dismissKeyboard()
                        }
                        .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    ForEach(ignoredWords, id: \.self) { w in
                        Text(w)
                    }
                    .onDelete { idxSet in
                        for i in idxSet {
                            SettingsStore.shared.removeIgnored(ignoredWords[i])
                        }
                        ignoredWords = SettingsStore.shared.ignoredWords
                    }
                }

                Section("Gõ thử bàn phím") {
                    TextField("Chạm vào đây để thử bàn phím GrammarTool...", text: $testText, axis: .vertical)
                        .focused($isFieldFocused)
                        .lineLimit(2...5)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Cài đặt bàn phím")
            .toolbar {
                if isFieldFocused {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Ẩn phím") {
                            isFieldFocused = false
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
        }
    }
}

// MARK: - Tab 4: AI Gateway & Setup Guide

struct AiSettingsView: View {
    @State private var baseUrl = SettingsStore.shared.baseUrl
    @State private var model = SettingsStore.shared.model
    @State private var apiKey = SettingsStore.shared.apiKey
    @State private var targetLang = SettingsStore.shared.targetLang
    @State private var statusText = ""
    @State private var isTesting = false
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("AI Gateway") {
                    TextField("Base URL", text: $baseUrl)
                        .focused($isFieldFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Model", text: $model)
                        .focused($isFieldFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API Key", text: $apiKey)
                        .focused($isFieldFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Picker("Ngôn ngữ kiểm tra", selection: $targetLang) {
                        Text("English (US)").tag("en-US")
                        Text("English (UK)").tag("en-GB")
                    }

                    Button {
                        isFieldFocused = false
                        dismissKeyboard()
                        SettingsStore.shared.baseUrl = baseUrl
                        SettingsStore.shared.model = model
                        SettingsStore.shared.apiKey = apiKey
                        SettingsStore.shared.targetLang = targetLang
                        statusText = copySyncPayloadToClipboard()
                    } label: {
                        Text("Lưu & Chép gói đồng bộ")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(brandGreen)

                    Button {
                        testApi()
                    } label: {
                        Text(isTesting ? "Đang kiểm tra kết nối..." : "Kiểm tra kết nối AI")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(isTesting)

                    if !statusText.isEmpty {
                        Text(statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Cài đặt bàn phím trên iOS") {
                    Text("1. Bấm Mở Cài đặt iOS bên dưới → Bàn phím → Thêm bàn phím mới → GrammarTool.")
                        .font(.footnote)
                    Text("2. Bật Cho phép truy cập đầy đủ (Allow Full Access) để dùng AI kiểm tra, viết lại câu và đồng bộ.")
                        .font(.footnote)
                    Text("3. Nếu cài bằng KSign: bấm Lưu & Chép gói đồng bộ ở trên, sau đó mở bàn phím → bấm biểu tượng thanh trượt → bấm Sync.")
                        .font(.footnote)

                    Button {
                        openSystemSettings()
                    } label: {
                        Label("Mở Cài đặt iOS", systemImage: "gearshape")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                }

                Section("Thông tin") {
                    NavigationLink {
                        AcknowledgementsView()
                    } label: {
                        Label("Ghi nhận", systemImage: "doc.text")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Cài đặt")
            .toolbar {
                if isFieldFocused {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Ẩn phím") {
                            isFieldFocused = false
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
        }
    }

    private func testApi() {
        isFieldFocused = false
        dismissKeyboard()
        SettingsStore.shared.baseUrl = baseUrl
        SettingsStore.shared.model = model
        SettingsStore.shared.apiKey = apiKey
        isTesting = true
        statusText = ""
        Task {
            do {
                let ok = try await AiGrammarClient.shared.testConnection()
                await MainActor.run {
                    statusText = ok ? "Kết nối thành công tới \(model)." : "Không nhận được phản hồi."
                    isTesting = false
                }
            } catch {
                await MainActor.run {
                    statusText = "Lỗi: \(error.localizedDescription)"
                    isTesting = false
                }
            }
        }
    }
}

// MARK: - Acknowledgements (Ghi nhận)

private struct CreditEntry: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let url: String
}

struct AcknowledgementsView: View {
    private let sourceCredits: [CreditEntry] = [
        CreditEntry(
            title: "VietTelex",
            subtitle: "ptrinh · MIT (Telex matrix, CompositionSync, TouchTarget)",
            url: "https://github.com/ptrinh/VietTelex"
        ),
        CreditEntry(
            title: "OpenKey",
            subtitle: "Tuyen Mai · GPL-3.0 (tham chiếu bộ gõ Telex tiếng Việt)",
            url: "https://github.com/tuyenvm/OpenKey"
        ),
        CreditEntry(
            title: "Harper (harper-core)",
            subtitle: "Automattic · Apache-2.0 (kiểm tra ngữ pháp tiếng Anh bản Desktop)",
            url: "https://github.com/Automattic/harper"
        ),
    ]

    private let lexiconCredits: [CreditEntry] = [
        CreditEntry(
            title: "FrequencyWords (OpenSubtitles 2018)",
            subtitle: "Hermit Dave · CC BY-SA 4.0",
            url: "https://github.com/hermitdave/FrequencyWords"
        ),
        CreditEntry(
            title: "Emoji names and keywords (CLDR)",
            subtitle: "Unicode, Inc. · Unicode License v3",
            url: "https://github.com/unicode-org/cldr"
        ),
        CreditEntry(
            title: "Emojibase",
            subtitle: "Miles Johnson · MIT",
            url: "https://github.com/milesj/emojibase"
        ),
        CreditEntry(
            title: "Lists of common misspellings",
            subtitle: "Wikipedia · CC BY-SA 4.0",
            url: "https://en.wikipedia.org/wiki/Wikipedia:Lists_of_common_misspellings"
        ),
    ]

    private let evaluationCredits: [CreditEntry] = [
        CreditEntry(
            title: "VietMix-style Code-Switching Suite",
            subtitle: "Bộ kiểm thử gõ trộn Anh–Việt & khôi phục từ tự động",
            url: "https://aclanthology.org"
        ),
        CreditEntry(
            title: "ViLexNorm-style Social & Teencode Suite",
            subtitle: "Nguyen et al., EACL 2024 (tham chiếu kiểm thử ngôn ngữ mạng xã hội)",
            url: "https://aclanthology.org/2024.eacl-long.98/"
        ),
        CreditEntry(
            title: "Lists of common misspellings (Test Fixture)",
            subtitle: "Wikipedia · CC BY-SA 4.0",
            url: "https://en.wikipedia.org/wiki/Wikipedia:Lists_of_common_misspellings/For_machines"
        ),
        CreditEntry(
            title: "Mobile Touch-Target Calibration Suite",
            subtitle: "Mô phỏng chạm biên QWERTY & bảo vệ vùng lõi phím",
            url: "https://github.com/ptrinh/VietTelex"
        ),
    ]

    var body: some View {
        List {
            Section("Mã nguồn") {
                ForEach(sourceCredits) { item in
                    CreditRow(entry: item)
                }
            }

            Section {
                ForEach(lexiconCredits) { item in
                    CreditRow(entry: item)
                }
            } header: {
                Text("Dữ liệu từ ngữ")
            } footer: {
                Text("GrammarTool tự nhận diện Anh/Việt và tìm kiếm emoji nhờ bảng thống kê tần suất từ ngữ cùng chỉ mục từ khóa đếm từ các nguồn mở này. Trong ứng dụng chỉ có số liệu thống kê, không chứa văn bản gốc.")
            }

            Section {
                ForEach(evaluationCredits) { item in
                    CreditRow(entry: item)
                }
            } header: {
                Text("Dữ liệu kiểm thử")
            } footer: {
                Text("Chỉ dùng trong bộ kiểm thử CI để đo và cải thiện độ chính xác, không đóng gói vào ứng dụng.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Ghi nhận")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CreditRow: View {
    let entry: CreditEntry

    var body: some View {
        if let destination = URL(string: entry.url) {
            Link(destination: destination) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                            .font(.body)
                            .foregroundStyle(.primary)
                        Text(entry.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
        }
    }
}
