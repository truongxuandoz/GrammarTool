import UIKit

enum InputLanguage: String {
    case english = "EN"
    case vietnamese = "VI"

    var spaceTitle: String {
        switch self {
        case .english: return "English"
        case .vietnamese: return "Tiếng Việt"
        }
    }
}

final class KeyboardViewController: UIInputViewController {
    private let rootStack = UIStackView()
    private let toolbarContainer = UIView()
    private let toolbarStack = UIStackView()
    private let keysStack = UIStackView()

    private let offlineChecker = OfflineGrammarChecker()
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private var isShifted = true
    private var isCapsLocked = false
    private var isNumbersMode = false
    private var inputLang: InputLanguage = .english

    private var debounceWorkItem: DispatchWorkItem?
    private var backspaceTimer: Timer?
    private var lastSpaceTapTime: TimeInterval = 0
    private var lastShiftTapTime: TimeInterval = 0

    private var currentSuggestions: [GrammarSuggestion] = []
    private var lastAiCheckedText = ""

    // Native iOS 26 adaptive colors (Dark & Light)
    private let kbBackground = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
            : UIColor(red: 0.83, green: 0.85, blue: 0.88, alpha: 1.0)
    }
    private let letterKeyBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.28, green: 0.28, blue: 0.29, alpha: 1.0)
            : UIColor.white
    }
    private let letterKeyPressedBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.40, green: 0.40, blue: 0.42, alpha: 1.0)
            : UIColor(red: 0.90, green: 0.91, blue: 0.93, alpha: 1.0)
    }
    private let specialKeyBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.20, blue: 0.21, alpha: 1.0)
            : UIColor(red: 0.68, green: 0.70, blue: 0.75, alpha: 1.0)
    }
    private let activeShiftBg = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor.white : UIColor.white
    }
    private let accentGreen = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)

    override func viewDidLoad() {
        super.viewDidLoad()
        haptic.prepare()
        setupLayout()
        renderToolbarIdle(status: hasFullAccess ? nil : "Offline")
        rebuildKeyRows()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopBackspaceRepeat()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateAutoShift()
        runInstantOfflineCheck()
        scheduleAiCheck()
    }

    private func setupLayout() {
        view.backgroundColor = kbBackground

        rootStack.axis = .vertical
        rootStack.spacing = 8
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6)
        ])

        // Plain UIView container (no UIScrollView -> avoids iOS 26 Liquid Glass top scroll blur!)
        toolbarContainer.backgroundColor = .clear
        toolbarContainer.translatesAutoresizingMaskIntoConstraints = false
        toolbarContainer.heightAnchor.constraint(equalToConstant: 36).isActive = true

        toolbarStack.axis = .horizontal
        toolbarStack.spacing = 6
        toolbarStack.alignment = .center
        toolbarStack.distribution = .fill
        toolbarStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarContainer.addSubview(toolbarStack)

        NSLayoutConstraint.activate([
            toolbarStack.topAnchor.constraint(equalTo: toolbarContainer.topAnchor),
            toolbarStack.bottomAnchor.constraint(equalTo: toolbarContainer.bottomAnchor),
            toolbarStack.leadingAnchor.constraint(equalTo: toolbarContainer.leadingAnchor, constant: 4),
            toolbarStack.trailingAnchor.constraint(lessThanOrEqualTo: toolbarContainer.trailingAnchor, constant: -4),
        ])

        keysStack.axis = .vertical
        keysStack.spacing = 10
        keysStack.distribution = .fillEqually

        rootStack.addArrangedSubview(toolbarContainer)
        rootStack.addArrangedSubview(keysStack)
    }

    // MARK: - Grammar Toolbar (Clean, Zero Blur)

    private func clearToolbar() {
        toolbarStack.arrangedSubviews.forEach {
            toolbarStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
    }

    private func renderToolbarIdle(status: String?) {
        clearToolbar()

        let checkBtn = makeToolbarPill(title: "Check", style: .subtle) { [weak self] in
            self?.runManualCheck()
        }
        let rewriteBtn = makeToolbarPill(title: "Rewrite", style: .subtle) { [weak self] in
            self?.runRewrite(tone: "natural")
        }
        let viToEnBtn = makeToolbarPill(title: "VI -> EN", style: .subtle) { [weak self] in
            self?.runRewrite(tone: "vietlish")
        }

        toolbarStack.addArrangedSubview(checkBtn)
        toolbarStack.addArrangedSubview(rewriteBtn)
        toolbarStack.addArrangedSubview(viToEnBtn)

        if let status, !status.isEmpty {
            let lbl = UILabel()
            lbl.text = status
            lbl.font = UIFont.systemFont(ofSize: 12, weight: .medium)
            lbl.textColor = .secondaryLabel
            lbl.lineBreakMode = .byTruncatingTail
            toolbarStack.addArrangedSubview(lbl)
        }
    }

    private func renderToolbarSuggestions(_ suggestions: [GrammarSuggestion]) {
        clearToolbar()

        if suggestions.isEmpty {
            renderToolbarIdle(status: nil)
            return
        }

        for suggestion in suggestions.prefix(2) {
            let title = "\(suggestion.original) -> \(suggestion.suggestion)"
            let pill = makeToolbarPill(title: title, style: .primary) { [weak self] in
                self?.applySuggestion(suggestion)
            }
            toolbarStack.addArrangedSubview(pill)
        }

        let dismissBtn = makeToolbarPill(title: "×", style: .subtle) { [weak self] in
            self?.currentSuggestions = []
            self?.renderToolbarIdle(status: nil)
        }
        toolbarStack.addArrangedSubview(dismissBtn)
    }

    private enum PillStyle { case primary, subtle }

    private func makeToolbarPill(title: String, style: PillStyle, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
        config.cornerStyle = .medium
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 12.5, weight: style == .primary ? .semibold : .medium)
            return out
        }

        switch style {
        case .primary:
            config.baseBackgroundColor = accentGreen
            config.baseForegroundColor = .white
        case .subtle:
            config.baseBackgroundColor = specialKeyBg
            config.baseForegroundColor = .label
        }

        let btn = UIButton(configuration: config)
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    // MARK: - Hybrid Grammar Checking (Tier-1 Offline + Tier-2 AI)

    private func currentSentenceBeforeCursor() -> String {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        if let lastBreak = before.lastIndex(of: "\n") {
            return String(before[before.index(after: lastBreak)...])
        }
        return before
    }

    private func currentWordBeforeCursor() -> String {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        var chars: [Character] = []
        for ch in before.reversed() {
            if ch.isLetter {
                chars.append(ch)
            } else {
                break
            }
        }
        return String(chars.reversed())
    }

    private func runInstantOfflineCheck() {
        guard inputLang == .english else { return }
        let text = currentSentenceBeforeCursor()
        let issues = offlineChecker.check(text: text)
        currentSuggestions = issues
        if !issues.isEmpty {
            renderToolbarSuggestions(issues)
        } else {
            renderToolbarIdle(status: hasFullAccess ? nil : "Offline")
        }
    }

    private func scheduleAiCheck() {
        debounceWorkItem?.cancel()
        guard hasFullAccess,
              inputLang == .english,
              SettingsStore.shared.autoCheckEnabled,
              !SettingsStore.shared.apiKey.isEmpty else {
            return
        }

        let text = currentSentenceBeforeCursor().trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.split(separator: " ").count >= 3, text != lastAiCheckedText else { return }

        let item = DispatchWorkItem { [weak self] in
            self?.runAiCheck(silentIfClean: true)
        }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: item)
    }

    private func runManualCheck() {
        let text = currentSentenceBeforeCursor().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            renderToolbarIdle(status: "Type a sentence")
            return
        }

        // Always run instant offline check first
        let offline = offlineChecker.check(text: text)
        if !offline.isEmpty {
            currentSuggestions = offline
            renderToolbarSuggestions(offline)
        }

        if hasFullAccess && !SettingsStore.shared.apiKey.isEmpty {
            runAiCheck(silentIfClean: false)
        } else if offline.isEmpty {
            renderToolbarIdle(status: hasFullAccess ? "Looks good" : "Enable Full Access for AI")
        }
    }

    private func runAiCheck(silentIfClean: Bool) {
        let text = currentSentenceBeforeCursor().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastAiCheckedText = text
        if !silentIfClean {
            renderToolbarIdle(status: "Checking AI...")
        }

        Task { [weak self] in
            do {
                let aiIssues = try await AiGrammarClient.shared.checkGrammar(text: text)
                await MainActor.run {
                    guard let self else { return }
                    let merged = self.mergeSuggestions(offline: self.offlineChecker.check(text: text), ai: aiIssues)
                    self.currentSuggestions = merged
                    if merged.isEmpty {
                        self.renderToolbarIdle(status: silentIfClean ? nil : "Looks good")
                    } else {
                        self.renderToolbarSuggestions(merged)
                    }
                }
            } catch {
                await MainActor.run {
                    if !silentIfClean {
                        self?.renderToolbarIdle(status: "Offline mode")
                    }
                }
            }
        }
    }

    private func mergeSuggestions(offline: [GrammarSuggestion], ai: [GrammarSuggestion]) -> [GrammarSuggestion] {
        var out = offline
        for item in ai {
            if !out.contains(where: { $0.original.lowercased() == item.original.lowercased() }) {
                out.append(item)
            }
        }
        return out
    }

    private func runRewrite(tone: String) {
        guard hasFullAccess else {
            renderToolbarIdle(status: "Bật Full Access trong Cài đặt")
            return
        }
        let sentence = currentSentenceBeforeCursor()
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            renderToolbarIdle(status: "Nhập câu trước")
            return
        }
        renderToolbarIdle(status: "Rewriting...")

        Task { [weak self] in
            do {
                let rewritten = try await AiGrammarClient.shared.rewrite(text: trimmed, tone: tone)
                await MainActor.run {
                    guard let self, !rewritten.isEmpty else { return }
                    self.replaceTextBeforeCursor(original: sentence, replacement: rewritten)
                    self.currentSuggestions = []
                    self.renderToolbarIdle(status: "Done")
                }
            } catch {
                await MainActor.run {
                    self?.renderToolbarIdle(status: "AI error — check key")
                }
            }
        }
    }

    private func applySuggestion(_ item: GrammarSuggestion) {
        let before = currentSentenceBeforeCursor()
        guard let range = before.range(of: item.original, options: .backwards) else {
            return
        }
        let updated = before.replacingCharacters(in: range, with: item.suggestion)
        replaceTextBeforeCursor(original: before, replacement: updated)
        currentSuggestions.removeAll { $0 == item }
        renderToolbarSuggestions(currentSuggestions)
        haptic.impactOccurred()
    }

    private func replaceTextBeforeCursor(original: String, replacement: String) {
        for _ in 0..<original.count {
            textDocumentProxy.deleteBackward()
        }
        textDocumentProxy.insertText(replacement)
    }

    // MARK: - Native iOS 26 Adaptive Keyboard Layout

    private func rebuildKeyRows() {
        keysStack.arrangedSubviews.forEach {
            keysStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let isPad = traitCollection.userInterfaceIdiom == .pad
        let keyHeight: CGFloat = isPad ? 52 : 43
        let hGap: CGFloat = isPad ? 7 : 6

        if isNumbersMode {
            addUniformRow(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], height: keyHeight, spacing: hGap)
            addUniformRow(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""], height: keyHeight, spacing: hGap)
            addThirdRow(letters: [".", ",", "?", "!", "'", "-", "+"], isNumbers: true, height: keyHeight, spacing: hGap)
        } else {
            let upper = isShifted || isCapsLocked
            let r1 = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"].map { upper ? $0.uppercased() : $0 }
            let r2 = ["a", "s", "d", "f", "g", "h", "j", "k", "l"].map { upper ? $0.uppercased() : $0 }
            let r3 = ["z", "x", "c", "v", "b", "n", "m"].map { upper ? $0.uppercased() : $0 }

            addUniformRow(r1, height: keyHeight, spacing: hGap)
            addIndentedRow(r2, indent: isPad ? 28 : 18, height: keyHeight, spacing: hGap)
            addThirdRow(letters: r3, isNumbers: false, height: keyHeight, spacing: hGap)
        }

        addBottomRow(height: keyHeight, spacing: hGap, isPad: isPad)
    }

    private func addUniformRow(_ keys: [String], height: CGFloat, spacing: CGFloat) {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = spacing
        row.distribution = .fillEqually
        row.heightAnchor.constraint(equalToConstant: height).isActive = true

        for k in keys {
            row.addArrangedSubview(makeLetterKey(k))
        }
        keysStack.addArrangedSubview(row)
    }

    private func addIndentedRow(_ keys: [String], indent: CGFloat, height: CGFloat, spacing: CGFloat) {
        let wrapper = UIView()
        wrapper.heightAnchor.constraint(equalToConstant: height).isActive = true

        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = spacing
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: wrapper.topAnchor),
            row.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: indent),
            row.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -indent),
        ])

        for k in keys {
            row.addArrangedSubview(makeLetterKey(k))
        }
        keysStack.addArrangedSubview(wrapper)
    }

    private func addThirdRow(letters: [String], isNumbers: Bool, height: CGFloat, spacing: CGFloat) {
        let outer = UIStackView()
        outer.axis = .horizontal
        outer.spacing = spacing + 4
        outer.heightAnchor.constraint(equalToConstant: height).isActive = true

        let leftSpecial: UIButton
        if isNumbers {
            leftSpecial = makeSpecialTextKey("#+=") { [weak self] in
                self?.textDocumentProxy.insertText("#")
            }
        } else {
            let symbolName = isCapsLocked ? "capslock.fill" : (isShifted ? "shift.fill" : "shift")
            leftSpecial = makeSpecialSymbolKey(symbolName, highlighted: isShifted || isCapsLocked) { [weak self] in
                self?.handleShiftTap()
            }
        }
        leftSpecial.widthAnchor.constraint(equalToConstant: 44).isActive = true

        let midRow = UIStackView()
        midRow.axis = .horizontal
        midRow.spacing = spacing
        midRow.distribution = .fillEqually
        for k in letters {
            midRow.addArrangedSubview(makeLetterKey(k))
        }

        let deleteBtn = makeSpecialSymbolKey("delete.left", highlighted: false) { [weak self] in
            self?.handleBackspace()
        }
        deleteBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleBackspaceLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        deleteBtn.addGestureRecognizer(longPress)

        outer.addArrangedSubview(leftSpecial)
        outer.addArrangedSubview(midRow)
        outer.addArrangedSubview(deleteBtn)
        keysStack.addArrangedSubview(outer)
    }

    private func addBottomRow(height: CGFloat, spacing: CGFloat, isPad: Bool) {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = spacing
        row.heightAnchor.constraint(equalToConstant: height).isActive = true

        let modeBtn = makeSpecialTextKey(isNumbersMode ? "ABC" : "123") { [weak self] in
            self?.isNumbersMode.toggle()
            self?.rebuildKeyRows()
        }
        modeBtn.widthAnchor.constraint(equalToConstant: isPad ? 72 : 48).isActive = true
        row.addArrangedSubview(modeBtn)

        let langBtn = makeSpecialTextKey(inputLang.rawValue) { [weak self] in
            guard let self else { return }
            self.inputLang = (self.inputLang == .english) ? .vietnamese : .english
            self.haptic.impactOccurred()
            self.rebuildKeyRows()
        }
        langBtn.widthAnchor.constraint(equalToConstant: isPad ? 62 : 44).isActive = true
        row.addArrangedSubview(langBtn)

        if needsInputModeSwitchKey {
            let globeBtn = makeSpecialSymbolKey("globe", highlighted: false) { [weak self] in
                self?.advanceToNextInputMode()
            }
            globeBtn.widthAnchor.constraint(equalToConstant: 42).isActive = true
            row.addArrangedSubview(globeBtn)
        }

        let spaceBtn = makeSpaceKey(title: inputLang.spaceTitle)
        row.addArrangedSubview(spaceBtn)

        let returnBtn = makeSpecialSymbolKey("return", highlighted: false) { [weak self] in
            self?.handleReturn()
        }
        returnBtn.widthAnchor.constraint(equalToConstant: isPad ? 104 : 84).isActive = true
        row.addArrangedSubview(returnBtn)

        keysStack.addArrangedSubview(row)
    }

    // MARK: - Key Builders

    private func makeLetterKey(_ title: String) -> UIButton {
        let btn = UIButton(type: .custom)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 22, weight: .regular)
        btn.setTitleColor(.label, for: .normal)
        btn.backgroundColor = letterKeyBg
        btn.layer.cornerRadius = 8.5
        btn.layer.shadowColor = UIColor.black.cgColor
        btn.layer.shadowOpacity = 0.22
        btn.layer.shadowOffset = CGSize(width: 0, height: 1)
        btn.layer.shadowRadius = 0.4

        btn.addAction(UIAction { [weak self, weak btn] _ in
            btn?.backgroundColor = self?.letterKeyPressedBg
        }, for: .touchDown)
        btn.addAction(UIAction { [weak self, weak btn] _ in
            btn?.backgroundColor = self?.letterKeyBg
        }, for: [.touchUpOutside, .touchCancel, .touchDragExit])
        btn.addAction(UIAction { [weak self, weak btn] _ in
            btn?.backgroundColor = self?.letterKeyBg
            self?.handleCharacterInput(title)
        }, for: .touchUpInside)

        return btn
    }

    private func makeSpaceKey(title: String) -> UIButton {
        let btn = UIButton(type: .custom)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .regular)
        btn.setTitleColor(.secondaryLabel, for: .normal)
        btn.backgroundColor = letterKeyBg
        btn.layer.cornerRadius = 8.5
        btn.layer.shadowColor = UIColor.black.cgColor
        btn.layer.shadowOpacity = 0.22
        btn.layer.shadowOffset = CGSize(width: 0, height: 1)
        btn.layer.shadowRadius = 0.4

        btn.addAction(UIAction { [weak self, weak btn] _ in
            btn?.backgroundColor = self?.letterKeyPressedBg
        }, for: .touchDown)
        btn.addAction(UIAction { [weak self, weak btn] _ in
            btn?.backgroundColor = self?.letterKeyBg
        }, for: [.touchUpOutside, .touchCancel, .touchDragExit])
        btn.addAction(UIAction { [weak self, weak btn] _ in
            btn?.backgroundColor = self?.letterKeyBg
            self?.handleSpace()
        }, for: .touchUpInside)
        return btn
    }

    private func makeSpecialTextKey(_ title: String, action: @escaping () -> Void) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        btn.setTitleColor(.label, for: .normal)
        btn.backgroundColor = specialKeyBg
        btn.layer.cornerRadius = 8.5
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    private func makeSpecialSymbolKey(_ symbol: String, highlighted: Bool, action: @escaping () -> Void) -> UIButton {
        let btn = UIButton(type: .system)
        let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        btn.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        btn.tintColor = highlighted ? .black : .label
        btn.backgroundColor = highlighted ? activeShiftBg : specialKeyBg
        btn.layer.cornerRadius = 8.5
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    // MARK: - Input Handling (English + Vietnamese Telex)

    private func handleCharacterInput(_ key: String) {
        haptic.impactOccurred()

        if inputLang == .vietnamese && !isNumbersMode {
            let word = currentWordBeforeCursor()
            if let result = VietnameseTelex.process(word: word, key: key) {
                for _ in 0..<result.deleteCount {
                    textDocumentProxy.deleteBackward()
                }
                textDocumentProxy.insertText(result.replacement)
                if isShifted && !isCapsLocked {
                    isShifted = false
                    rebuildKeyRows()
                }
                return
            }
        }

        textDocumentProxy.insertText(key)
        if isShifted && !isCapsLocked && !isNumbersMode {
            isShifted = false
            rebuildKeyRows()
        }
        if key == "." || key == "!" || key == "?" {
            runInstantOfflineCheck()
            scheduleAiCheck()
        }
    }

    private func handleSpace() {
        haptic.impactOccurred()
        let now = Date().timeIntervalSince1970
        let before = textDocumentProxy.documentContextBeforeInput ?? ""

        // Double-tap Space -> smart period `. `
        if now - lastSpaceTapTime < 0.32,
           before.hasSuffix(" "),
           let prevChar = before.dropLast().last,
           prevChar.isLetter || prevChar.isNumber {
            textDocumentProxy.deleteBackward()
            textDocumentProxy.insertText(". ")
            lastSpaceTapTime = 0
            updateAutoShift()
        } else {
            textDocumentProxy.insertText(" ")
            lastSpaceTapTime = now
        }

        runInstantOfflineCheck()
        scheduleAiCheck()
    }

    private func handleReturn() {
        haptic.impactOccurred()
        textDocumentProxy.insertText("\n")
        if !isCapsLocked {
            isShifted = true
            rebuildKeyRows()
        }
    }

    private func handleShiftTap() {
        haptic.impactOccurred()
        let now = Date().timeIntervalSince1970
        if isCapsLocked {
            isCapsLocked = false
            isShifted = false
        } else if isShifted && (now - lastShiftTapTime < 0.35) {
            isCapsLocked = true
        } else {
            isShifted.toggle()
        }
        lastShiftTapTime = now
        rebuildKeyRows()
    }

    private func handleBackspace() {
        haptic.impactOccurred()
        textDocumentProxy.deleteBackward()
        updateAutoShift()
    }

    @objc private func handleBackspaceLongPress(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            stopBackspaceRepeat()
            backspaceTimer = Timer.scheduledTimer(withTimeInterval: 0.085, repeats: true) { [weak self] _ in
                self?.textDocumentProxy.deleteBackward()
            }
        case .ended, .cancelled, .failed:
            stopBackspaceRepeat()
            updateAutoShift()
            runInstantOfflineCheck()
        default:
            break
        }
    }

    private func stopBackspaceRepeat() {
        backspaceTimer?.invalidate()
        backspaceTimer = nil
    }

    private func updateAutoShift() {
        guard !isCapsLocked, !isNumbersMode else { return }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        let shouldShift = trimmed.isEmpty
            || trimmed.hasSuffix(".")
            || trimmed.hasSuffix("!")
            || trimmed.hasSuffix("?")
            || before.hasSuffix("\n")
        if shouldShift != isShifted {
            isShifted = shouldShift
            rebuildKeyRows()
        }
    }
}
