import SwiftUI

private let brandGreen = Color(red: 0.086, green: 0.639, blue: 0.290)

private func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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

// MARK: - Tab 1: Homepage & Writing Studio

struct HomeStudioView: View {
    @State private var draft: String = "Hello team, this are an test draft. Yesterday we discussed about the timeline, and I look forward to see everyone."
    @State private var issues: [GrammarSuggestion] = []
    @State private var explanations: [String: String] = [:]
    @State private var isChecking = false
    @State private var isRewriting = false
    @State private var statusMsg = ""
    @State private var fixesTotal = SettingsStore.shared.fixesCount

    private var wordCount: Int {
        draft.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    private var score: Int {
        wordCount == 0 ? 100 : max(40, 100 - issues.count * 8)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Compact KPI header strip
                    HStack(spacing: 10) {
                        StatCard(title: "Điểm viết", value: "\(score)/100")
                        StatCard(title: "Lỗi phát hiện", value: "\(issues.count)")
                        StatCard(title: "Đã sửa", value: "\(fixesTotal)")
                    }

                    // Editor Card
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
                            .frame(minHeight: 130)
                            .padding(8)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color(.separator), lineWidth: 0.6)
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

                    // AI Rewrite Bar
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
                                RewriteToneButton(title: "Việt -> Anh") { runRewrite("vietlish") }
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

                    // Issue Cards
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
            .onTapGesture { dismissKeyboard() }
            .navigationTitle("GrammarTool")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") { dismissKeyboard() }
                }
            }
        }
    }

    private func runCheck() {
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 10) {
                        TextField("Nhập từ tiếng Anh (VD: important, good)...", text: $word)
                            .textInputAutocapitalization(.never)
                            .padding(10)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                        TextField("Ngữ cảnh câu (tùy chọn)...", text: $context)
                            .padding(10)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 8))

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

                        Text("Mẹo: Dùng Band 5–6 cho giao tiếp hàng ngày, Band 6.5–7.5 cho email/công việc, Band 8.0+ cho IELTS/học thuật.")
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
            .onTapGesture { dismissKeyboard() }
            .navigationTitle("Từ đồng nghĩa")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") { dismissKeyboard() }
                }
            }
        }
    }

    private func analyze() {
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

    private var sortedShortcuts: [(key: String, value: String)] {
        shortcuts.sorted { $0.key < $1.key }.map { (key: $0.key, value: $0.value) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(SettingsStore.shared.isAppGroupAvailable ? brandGreen : Color.orange)
                                .frame(width: 8, height: 8)
                                .padding(.top, 5)
                            Text(SettingsStore.shared.isAppGroupAvailable
                                 ? "Đã bật đồng bộ tự động qua App Group."
                                 : "Đang dùng bản cài sideload (KSign). Bấm nút bên dưới rồi bấm Sync trên bàn phím để nạp toàn bộ cài đặt, từ viết tắt và API Key.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Button {
                            let payload = SettingsStore.shared.exportSyncPayload()
                            UIPasteboard.general.string = payload
                            syncMsg = "Đã chép gói đồng bộ. Mở bàn phím → bấm biểu tượng thanh trượt → bấm Sync."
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

                Section("Từ viết tắt (Gõ tắt)") {
                    HStack(spacing: 8) {
                        TextField("Viết tắt (vd: ko)", text: $newShortcutKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .frame(maxWidth: 110)
                        Text("→").foregroundStyle(.secondary)
                        TextField("Nội dung đầy đủ", text: $newShortcutVal)
                        Button("Thêm") {
                            SettingsStore.shared.addShortcut(key: newShortcutKey, value: newShortcutVal)
                            shortcuts = SettingsStore.shared.textShortcuts
                            newShortcutKey = ""
                            newShortcutVal = ""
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
                            .textInputAutocapitalization(.never)
                        Button("Thêm") {
                            SettingsStore.shared.addIgnored(newWord)
                            ignoredWords = SettingsStore.shared.ignoredWords
                            newWord = ""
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
                        .lineLimit(2...5)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture { dismissKeyboard() }
            .navigationTitle("Cài đặt bàn phím")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") { dismissKeyboard() }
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

    var body: some View {
        NavigationStack {
            Form {
                Section("AI Gateway") {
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

                    Button {
                        dismissKeyboard()
                        SettingsStore.shared.baseUrl = baseUrl
                        SettingsStore.shared.model = model
                        SettingsStore.shared.apiKey = apiKey
                        SettingsStore.shared.targetLang = targetLang
                        SettingsStore.shared.pushToKeychain()
                        statusText = "Đã lưu cấu hình."
                    } label: {
                        Text("Lưu cấu hình")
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

                Section("Hướng dẫn bật bàn phím trên iOS / iPadOS") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Cài đặt -> Cài đặt chung -> Bàn phím -> Bàn phím -> Thêm bàn phím mới -> GrammarTool.")
                        Text("2. Bấm vào GrammarTool -> Bật Cho phép truy cập đầy đủ (Allow Full Access) để dùng AI Rewrite & Từ đồng nghĩa.")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Button("Mở Cài đặt iOS") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture { dismissKeyboard() }
            .navigationTitle("Cài đặt")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") { dismissKeyboard() }
                }
            }
        }
    }

    private func testApi() {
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
