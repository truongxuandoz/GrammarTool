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
    private let touchSurface = KeyboardTouchSurfaceView()
    private let keysStack = UIStackView()
    private var builtKeyTargets: [KeyboardTouchSurfaceView.KeyTarget] = []

    private enum KeyboardPage {
        case letters
        case numbers
        case symbols
        case emoji
        case quickSettings
        case suggestions
    }

    private let offlineChecker = OfflineGrammarChecker()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private let selectionHaptic = UISelectionFeedbackGenerator()
    private let keyPopup = KeyPopupView()

    private lazy var quickSettingsPanel: QuickSettingsView = {
        let panel = QuickSettingsView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.onClose = { [weak self] in
            self?.triggerHaptic()
            self?.currentPage = .letters
            self?.rebuildKeyRows()
        }
        panel.onSettingChanged = { [weak self] in
            guard let self else { return }
            if SettingsStore.shared.hapticEnabled {
                self.haptic.prepare()
                self.haptic.impactOccurred()
            }
            if !SettingsStore.shared.autoCapEnabled {
                self.isShifted = false
                self.isCapsLocked = false
            }
        }
        panel.onSizeChanged = { [weak self] newSize in
            self?.appliedKeyboardSize = newSize
            self?.applyKeyboardHeight(animated: true)
        }
        panel.onTapSync = { [weak self] in
            self?.runClipboardSync() ?? ""
        }
        return panel
    }()

    private lazy var emojiPicker: EmojiPickerView = {
        let picker = EmojiPickerView()
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.onSelectEmoji = { [weak self] emoji in
            guard let self else { return }
            self.triggerHaptic()
            self.resetComposingState()
            self.lastKeyInputTime = Date().timeIntervalSince1970
            self.mirrorInsert(emoji)
        }
        picker.onTapSearch = { [weak self] in
            self?.enterEmojiSearchMode()
        }
        picker.onTapABC = { [weak self] in
            self?.triggerHaptic()
            self?.currentPage = .letters
            self?.rebuildKeyRows()
        }
        picker.onTapBackspace = { [weak self] in
            self?.handleBackspace()
        }
        picker.onLongPressBackspace = { [weak self] gesture in
            self?.handleBackspaceLongPress(gesture)
        }
        return picker
    }()

    private lazy var suggestionsPanel: SuggestionsPanelView = {
        let panel = SuggestionsPanelView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.onApply = { [weak self] item in
            self?.applySuggestion(item)
        }
        panel.onApplyAll = { [weak self] in
            self?.applyAllSuggestions()
        }
        panel.onIgnore = { [weak self] item in
            guard let self else { return }
            self.triggerHaptic()
            SettingsStore.shared.addIgnored(item.original)
            self.currentSuggestions.removeAll { $0 == item }
            self.updateStatusBadge()
            if self.currentSuggestions.isEmpty {
                self.currentPage = .letters
                self.rebuildKeyRows()
            } else {
                self.suggestionsPanel.render(suggestions: self.currentSuggestions)
            }
        }
        panel.onRecheck = { [weak self] in
            self?.triggerHaptic()
            self?.runManualCheck()
        }
        panel.onClose = { [weak self] in
            self?.triggerHaptic()
            self?.currentPage = .letters
            self?.rebuildKeyRows()
        }
        return panel
    }()

    // Cached key references for zero-allocation Shift & Language updates (120Hz smooth)
    private var letterButtons: [(button: UIButton, base: String)] = []
    private var shiftButton: UIButton?
    private var spaceButton: UIButton?
    private var toolbarLangButton: UIButton?
    private var statusBadgeButton: UIButton?

    private var isShifted = true
    private var isCapsLocked = false
    private var currentPage: KeyboardPage = .letters
    private var inputLang: InputLanguage = .english
    private var isProgrammaticEdit = false
    private var isTrackpadActive = false
    private var trackpadLastX: CGFloat = 0
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var toolbarHeightConstraint: NSLayoutConstraint?
    private var appliedKeyboardSize = ""
    private var lastWasLandscape = false
    private var appliedDefaultLang = ""
    private var composingWord = ""
    private var rawComposingKeys = ""
    private var bypassTelexForWord = false
    private var lastCommittedWord = ""
    private var lastCommittedRaw = ""
    private var lastCommittedBypass = false
    private var canReEditOnBackspace = false
    private var popupOpenedOnCommittedLetter = false
    private var needsProxySeed = true
    private var lastKeyInputTime: TimeInterval = 0
    private var fieldPolicy: FieldPolicy = .standard
    private var hostMirror = HostMirror()

    private func resetComposingState(clearReEdit: Bool = true) {
        composingWord = ""
        rawComposingKeys = ""
        bypassTelexForWord = false
        if clearReEdit {
            lastCommittedWord = ""
            lastCommittedRaw = ""
            lastCommittedBypass = false
            canReEditOnBackspace = false
        }
    }

    /// Effective text before cursor: uses `HostMirror.belief` when the host (Safari/Messenger/Notes)
    /// is lagging behind our own recent edits, otherwise reads `textDocumentProxy` directly.
    private func effectiveContextBeforeInput() -> String? {
        let now = ProcessInfo.processInfo.systemUptime
        if let mirrored = hostMirror.overrideContext(now: now) {
            return mirrored
        }
        return textDocumentProxy.documentContextBeforeInput
    }

    private func mirrorInsert(_ text: String) {
        let now = ProcessInfo.processInfo.systemUptime
        hostMirror.willEdit { self.textDocumentProxy.documentContextBeforeInput }
        isProgrammaticEdit = true
        textDocumentProxy.insertText(text)
        isProgrammaticEdit = false
        hostMirror.inserted(text, now: now)
    }

    private func mirrorDeleteBackward() {
        let now = ProcessInfo.processInfo.systemUptime
        hostMirror.willEdit { self.textDocumentProxy.documentContextBeforeInput }
        isProgrammaticEdit = true
        textDocumentProxy.deleteBackward()
        isProgrammaticEdit = false
        hostMirror.deletedBackward(now: now)
    }

    /// Safe multi-char diff using `CompositionSync.canDelete` + `HostMirror`:
    /// - During rapid typing, `effectiveContextBeforeInput()` uses `HostMirror.belief` (never falsely aborts).
    /// - If the user moved the cursor to another word, `canDelete` returns `false` and blocks over-deletion.
    @discardableResult
    private func applyVerifiedDiff(expected: String, deleteCount: Int, replacement: String) -> Bool {
        guard CompositionSync.canDelete(deleteCount, expected: expected, context: { self.effectiveContextBeforeInput() }) else {
            // Host text does not end with `expected` -> never delete across the wrong word!
            resetComposingState()
            hostMirror.invalidate()
            needsProxySeed = true
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        hostMirror.willEdit { self.textDocumentProxy.documentContextBeforeInput }
        isProgrammaticEdit = true
        for _ in 0..<deleteCount {
            textDocumentProxy.deleteBackward()
            hostMirror.deletedBackward(now: now)
        }
        if !replacement.isEmpty {
            textDocumentProxy.insertText(replacement)
            hostMirror.inserted(replacement, now: now)
        }
        isProgrammaticEdit = false
        return true
    }

    private var offlineDebounceItem: DispatchWorkItem?
    private var aiDebounceItem: DispatchWorkItem?
    private var activeAiTask: Task<Void, Never>?
    private var backspaceTimer: Timer?
    private var lastSpaceTapTime: TimeInterval = 0
    private var lastShiftTapTime: TimeInterval = 0

    private var currentSuggestions: [GrammarSuggestion] = []
    private var lastAiCheckedText = ""
    private var isEmojiSearchActive = false
    private var emojiSearchQuery = ""
    private var activeEmojiSuggestions: [String] = []

    // Native iOS 26 translucent adaptive colors (blends 100% seamlessly with system keyboard backdrop)
    private let letterKeyBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.25)
            : UIColor.white
    }
    private let letterKeyPressedBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.44)
            : UIColor(white: 0.87, alpha: 1.0)
    }
    private let specialKeyBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.13)
            : UIColor(red: 0.67, green: 0.70, blue: 0.75, alpha: 0.75)
    }
    private let pillBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.12)
            : UIColor(white: 1.0, alpha: 0.85)
    }
    private let accentGreen = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
    private let alertRed = UIColor(red: 0.863, green: 0.149, blue: 0.149, alpha: 1.0)

    override func viewDidLoad() {
        super.viewDidLoad()
        appliedDefaultLang = SettingsStore.shared.defaultInputLang
        appliedKeyboardSize = SettingsStore.shared.keyboardSize
        inputLang = InputLanguage(rawValue: appliedDefaultLang) ?? .english
        isShifted = SettingsStore.shared.autoCapEnabled
        if SettingsStore.shared.hapticEnabled {
            haptic.prepare()
        }
        setupLayout()
        renderToolbarDefault(status: nil)
        rebuildKeyRows()
        // Preload compact EN/VI word statistics & CLDR/Emojibase index off the main thread
        DispatchQueue.global(qos: .userInitiated).async {
            WordLanguageModel.shared.ensureLoaded()
            EmojiSearchEngine.shared.ensureLoaded()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        needsProxySeed = true
        hostMirror.invalidate()
        resetComposingState()
        isEmojiSearchActive = false
        emojiSearchQuery = ""
        activeEmojiSuggestions = []
        fieldPolicy = FieldPolicy(proxy: textDocumentProxy)
        syncSettingsFromStore()
        if inputLang == .english && !fieldPolicy.shouldDisableGrammarCheck {
            scheduleOfflineCheck(delay: 0.15)
            scheduleAiCheck()
        }
    }

    private func syncSettingsFromStore() {
        SettingsStore.shared.syncNow()
        _ = SettingsStore.shared.pullFromKeychainIfNewer()
        let store = SettingsStore.shared

        if store.hapticEnabled {
            haptic.prepare()
        }

        if store.defaultInputLang != appliedDefaultLang {
            appliedDefaultLang = store.defaultInputLang
            inputLang = InputLanguage(rawValue: appliedDefaultLang) ?? .english
            toolbarLangButton?.configuration?.title = inputLang.rawValue
            spaceButton?.setTitle(inputLang.spaceTitle, for: .normal)
        }

        if !store.autoCapEnabled && !isCapsLocked {
            isShifted = false
            updateShiftVisuals()
        } else if store.autoCapEnabled {
            updateAutoShift()
        }

        if store.keyboardSize != appliedKeyboardSize {
            appliedKeyboardSize = store.keyboardSize
            applyKeyboardHeight(animated: false)
            rebuildKeyRows()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        touchSurface.cancelAllTouches()
        keyPopup.dismiss()
        stopBackspaceRepeat()
        activeAiTask?.cancel()
        offlineDebounceItem?.cancel()
        aiDebounceItem?.cancel()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        if isProgrammaticEdit { return }
        fieldPolicy = FieldPolicy(proxy: textDocumentProxy)

        let now = ProcessInfo.processInfo.systemUptime
        let rawCtx = textDocumentProxy.documentContextBeforeInput
        let selected = textDocumentProxy.selectedText
        let report = hostMirror.hostReported(rawCtx, now: now)

        // If HostMirror confirms this callback is a delayed echo of our own fast edits, keep composing state intact.
        if report.isDelayedEcho && (selected == nil || selected?.isEmpty == true) {
            return
        }

        // Otherwise inspect the effective context with CompositionSync.verdict (no blind timer!)
        let verdict = CompositionSync.verdict(context: report.effective, composed: composingWord, selectedText: selected)
        if verdict == .keep {
            return
        }

        // Preserve RAM reEditWord ("sư " -> pause -> ⌫ -> r = "sử") ONLY when host still ends with lastCommittedWord + space
        let keepReEdit: Bool
        if canReEditOnBackspace, !lastCommittedWord.isEmpty,
           (selected == nil || selected?.isEmpty == true),
           let ctx = report.effective,
           ctx.hasSuffix(lastCommittedWord + " ") {
            keepReEdit = true
        } else {
            keepReEdit = false
        }

        resetComposingState(clearReEdit: !keepReEdit)
        needsProxySeed = true
        updateAutoShift()
        if inputLang == .english && !fieldPolicy.shouldDisableGrammarCheck {
            scheduleOfflineCheck()
            scheduleAiCheck()
        }
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        if isProgrammaticEdit { return }
        let now = ProcessInfo.processInfo.systemUptime
        let rawCtx = textDocumentProxy.documentContextBeforeInput
        let selected = textDocumentProxy.selectedText
        let report = hostMirror.hostReported(rawCtx, now: now)

        if report.isDelayedEcho && (selected == nil || selected?.isEmpty == true) {
            return
        }

        let verdict = CompositionSync.verdict(context: report.effective, composed: composingWord, selectedText: selected)
        if verdict == .keep {
            return
        }

        let keepReEdit: Bool
        if canReEditOnBackspace, !lastCommittedWord.isEmpty,
           (selected == nil || selected?.isEmpty == true),
           let ctx = report.effective,
           ctx.hasSuffix(lastCommittedWord + " ") {
            keepReEdit = true
        } else {
            keepReEdit = false
        }
        resetComposingState(clearReEdit: !keepReEdit)
        needsProxySeed = true
    }

    private func triggerHaptic() {
        if SettingsStore.shared.hapticEnabled {
            haptic.impactOccurred()
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self else { return }
            self.applyKeyboardHeight(animated: false)
            self.view.layoutIfNeeded()
        }, completion: { [weak self] _ in
            guard let self else { return }
            let nowLand = self.isLandscapePhone
            if nowLand != self.lastWasLandscape {
                self.lastWasLandscape = nowLand
                self.rebuildKeyRows()
            }
        })
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let nowLand = isLandscapePhone
        if nowLand != lastWasLandscape {
            lastWasLandscape = nowLand
            applyKeyboardHeight(animated: false)
            rebuildKeyRows()
        }
    }

    private func setupLayout() {
        // Clear background lets Apple's native iOS 26 translucent keyboard surface show through seamlessly
        view.backgroundColor = .clear

        rootStack.axis = .vertical
        rootStack.spacing = isLandscapePhone ? 5 : 8
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            rootStack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 3),
            rootStack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -3),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4)
        ])

        // Plain UIView toolbar (no UIScrollView -> zero iOS 26 Liquid Glass blur)
        toolbarContainer.backgroundColor = .clear
        toolbarContainer.translatesAutoresizingMaskIntoConstraints = false
        let th = toolbarContainer.heightAnchor.constraint(equalToConstant: isLandscapePhone ? 30 : 36)
        th.isActive = true
        toolbarHeightConstraint = th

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
        keysStack.translatesAutoresizingMaskIntoConstraints = false

        touchSurface.translatesAutoresizingMaskIntoConstraints = false
        touchSurface.addSubview(keysStack)
        NSLayoutConstraint.activate([
            keysStack.topAnchor.constraint(equalTo: touchSurface.topAnchor),
            keysStack.bottomAnchor.constraint(equalTo: touchSurface.bottomAnchor),
            keysStack.leadingAnchor.constraint(equalTo: touchSurface.leadingAnchor),
            keysStack.trailingAnchor.constraint(equalTo: touchSurface.trailingAnchor)
        ])
        wireTouchSurfaceCallbacks()

        rootStack.addArrangedSubview(toolbarContainer)
        rootStack.addArrangedSubview(touchSurface)

        let hc = view.heightAnchor.constraint(equalToConstant: totalKeyboardHeight())
        hc.priority = UILayoutPriority(900)
        hc.isActive = true
        keyboardHeightConstraint = hc
        keysStack.spacing = rowSpacingForSize()
    }

    private func wireTouchSurfaceCallbacks() {
        touchSurface.letterPriorProvider = { [weak self] in
            guard let self else { return nil }
            return TouchTarget.telexBoundaryPrior(
                composingWord: self.composingWord,
                isVietnamese: self.inputLang == .vietnamese && !self.fieldPolicy.isLiteralField,
                bypassTelex: self.bypassTelexForWord
            )
        }

        touchSurface.onCommitKey = { [weak self] target in
            guard let self else { return }
            switch target.kind {
            case .character(let base, let isLetter):
                let title = (target.view as? UIButton)?.title(for: .normal) ?? base
                self.handleCharacterInput(title, isLetter: isLetter)
            case .space:
                self.handleSpace()
            case .backspace:
                self.handleBackspace()
            case .shift:
                self.handleShiftTap()
            case .modeSwitch:
                self.triggerHaptic()
                self.composingWord = ""
                self.currentPage = (self.currentPage == .letters) ? .numbers : .letters
                self.rebuildKeyRows()
            case .symbolsSwitch:
                self.triggerHaptic()
                self.composingWord = ""
                self.currentPage = (self.currentPage == .numbers) ? .symbols : .numbers
                self.rebuildKeyRows()
            case .emoji:
                self.triggerHaptic()
                self.composingWord = ""
                self.currentPage = .emoji
                self.rebuildKeyRows()
            case .returnKey:
                self.handleReturn()
            }
        }

        touchSurface.onPopupBegin = { [weak self] target, anchorInSurface in
            guard let self else { return false }
            guard case .character(let base, let isLetter) = target.kind else { return false }
            let upper = (self.currentPage == .letters) && (self.isShifted || self.isCapsLocked)
            guard let variants = KeyPopupView.variants(for: base, uppercased: upper) else { return false }
            self.popupOpenedOnCommittedLetter = isLetter
            let anchorInView = self.touchSurface.convert(anchorInSurface, to: self.view)
            self.triggerHaptic()
            self.selectionHaptic.prepare()
            self.keyPopup.show(variants: variants, anchorFrame: anchorInView, in: self.view)
            return true
        }

        touchSurface.onPopupMove = { [weak self] pointInSurface in
            guard let self else { return }
            let pt = self.touchSurface.convert(pointInSurface, to: self.view)
            let prev = self.keyPopup.selectedVariant()
            self.keyPopup.updateSelection(at: pt)
            if self.keyPopup.selectedVariant() != prev, SettingsStore.shared.hapticEnabled {
                self.selectionHaptic.selectionChanged()
            }
        }

        touchSurface.onPopupEnd = { [weak self] in
            guard let self else { return }
            if let chosen = self.keyPopup.selectedVariant() {
                if self.popupOpenedOnCommittedLetter {
                    // Replace the base letter that was inserted on touchDown
                    if !self.composingWord.isEmpty { self.composingWord.removeLast() }
                    if !self.rawComposingKeys.isEmpty { self.rawComposingKeys.removeLast() }
                    self.mirrorDeleteBackward()
                }
                self.insertDirectVariant(chosen)
            }
            self.popupOpenedOnCommittedLetter = false
            self.keyPopup.dismiss()
        }

        touchSurface.onPopupCancel = { [weak self] in
            self?.popupOpenedOnCommittedLetter = false
            self?.keyPopup.dismiss()
        }

        touchSurface.onTrackpadBegin = { [weak self] startInSurface in
            guard let self else { return }
            self.isTrackpadActive = true
            self.resetComposingState()
            self.hostMirror.invalidate()
            self.needsProxySeed = true
            self.trackpadLastX = startInSurface.x
            self.spaceButton?.backgroundColor = self.letterKeyPressedBg
            if SettingsStore.shared.hapticEnabled {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                self.selectionHaptic.prepare()
            }
            UIView.animate(withDuration: 0.14) {
                for item in self.letterButtons {
                    item.button.alpha = 0.25
                }
            }
        }

        touchSurface.onTrackpadMove = { [weak self] pointInSurface in
            guard let self else { return }
            let dx = pointInSurface.x - self.trackpadLastX
            let step: CGFloat = 10
            if abs(dx) >= step {
                let chars = Int(dx / step)
                self.trackpadLastX += CGFloat(chars) * step
                self.lastKeyInputTime = Date().timeIntervalSince1970
                self.textDocumentProxy.adjustTextPosition(byCharacterOffset: chars)
                if SettingsStore.shared.hapticEnabled {
                    self.selectionHaptic.selectionChanged()
                }
            }
        }

        touchSurface.onTrackpadEnd = { [weak self] in
            guard let self else { return }
            self.isTrackpadActive = false
            self.spaceButton?.backgroundColor = self.letterKeyBg
            UIView.animate(withDuration: 0.14) {
                for item in self.letterButtons {
                    item.button.alpha = 1.0
                }
            }
        }

        touchSurface.onBackspaceRepeatTick = { [weak self] in
            guard let self else { return }
            self.resetComposingState()
            self.needsProxySeed = true
            self.lastKeyInputTime = Date().timeIntervalSince1970
            self.mirrorDeleteBackward()
        }

        touchSurface.onBackspaceRepeatEnd = { [weak self] in
            guard let self else { return }
            self.composingWord = ""
            self.needsProxySeed = true
            self.updateAutoShift()
            if self.inputLang == .english {
                self.scheduleOfflineCheck(delay: 0.2)
            }
        }
    }

    // MARK: - Grammarly-Style Toolbar

    private func clearToolbar() {
        toolbarStack.arrangedSubviews.forEach {
            toolbarStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
    }

    private func makeStatusBadge(count: Int) -> UIButton {
        let btn = UIButton(type: .system)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 28).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 28).isActive = true
        btn.layer.cornerRadius = 14
        applyStatusBadgeAppearance(btn, count: count)

        btn.addAction(UIAction { [weak self] _ in
            self?.handleStatusBadgeTap()
        }, for: .touchUpInside)
        statusBadgeButton = btn
        return btn
    }

    private func applyStatusBadgeAppearance(_ btn: UIButton, count: Int) {
        if count > 0 {
            btn.backgroundColor = alertRed
            btn.setImage(nil, for: .normal)
            btn.setTitle("\(min(count, 9))", for: .normal)
            btn.setTitleColor(.white, for: .normal)
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        } else {
            btn.backgroundColor = accentGreen
            btn.setTitle(nil, for: .normal)
            let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
            btn.setImage(UIImage(systemName: "checkmark", withConfiguration: cfg), for: .normal)
            btn.tintColor = .white
        }
    }

    private func updateStatusBadge() {
        if let btn = statusBadgeButton {
            applyStatusBadgeAppearance(btn, count: currentSuggestions.count)
        }
    }

    private func handleStatusBadgeTap() {
        triggerHaptic()
        composingWord = ""
        if currentPage == .suggestions {
            currentPage = .letters
            rebuildKeyRows()
            return
        }
        currentPage = .suggestions
        rebuildKeyRows()
        if currentSuggestions.isEmpty {
            runManualCheck()
        }
    }

    private func renderToolbarDefault(status: String?) {
        clearToolbar()

        toolbarStack.addArrangedSubview(makeStatusBadge(count: currentSuggestions.count))

        let langBtn = makeToolbarPill(title: inputLang.rawValue, symbol: nil, style: .subtle) { [weak self] in
            self?.toggleInputLanguage()
        }
        toolbarLangButton = langBtn
        toolbarStack.addArrangedSubview(langBtn)

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "Rewrite", symbol: "sparkles", style: .subtle) { [weak self] in
            self?.triggerHaptic()
            self?.renderTonePickerToolbar()
        })

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "Syn", symbol: "book", style: .subtle) { [weak self] in
            self?.triggerHaptic()
            self?.runQuickSynonyms()
        })

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "VI->EN", symbol: nil, style: .subtle) { [weak self] in
            self?.triggerHaptic()
            self?.runRewrite(tone: "vietlish")
        })

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "", symbol: "slider.horizontal.3", style: .subtle) { [weak self] in
            guard let self else { return }
            self.triggerHaptic()
            self.composingWord = ""
            self.currentPage = (self.currentPage == .quickSettings) ? .letters : .quickSettings
            self.rebuildKeyRows()
        })

        if let status, !status.isEmpty {
            let lbl = UILabel()
            lbl.text = status
            lbl.font = UIFont.systemFont(ofSize: 12, weight: .medium)
            lbl.textColor = .secondaryLabel
            lbl.lineBreakMode = .byTruncatingTail
            toolbarStack.addArrangedSubview(lbl)
        }
    }

    private func toggleInputLanguage() {
        inputLang = (inputLang == .english) ? .vietnamese : .english
        composingWord = ""
        SettingsStore.shared.defaultInputLang = inputLang.rawValue
        SettingsStore.shared.pushToKeychain()
        appliedDefaultLang = inputLang.rawValue
        triggerHaptic()
        toolbarLangButton?.configuration?.title = inputLang.rawValue
        spaceButton?.setTitle(inputLang.spaceTitle, for: .normal)
    }

    private func renderTonePickerToolbar() {
        clearToolbar()

        let tones: [(String, String)] = [
            ("Natural", "natural"),
            ("Formal", "formal"),
            ("Concise", "concise"),
            ("Friendly", "friendly")
        ]
        for (label, tone) in tones {
            toolbarStack.addArrangedSubview(makeToolbarPill(title: label, symbol: nil, style: .subtle) { [weak self] in
                self?.triggerHaptic()
                self?.runRewrite(tone: tone)
            })
        }

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "×", symbol: nil, style: .subtle) { [weak self] in
            self?.renderToolbarDefault(status: nil)
        })
    }

    private func runClipboardSync() -> String {
        triggerHaptic()
        if hasFullAccess,
           let raw = UIPasteboard.general.string,
           SettingsStore.shared.importSyncPayload(raw) {
            if raw.hasPrefix(SettingsStore.syncPrefix) {
                UIPasteboard.general.string = ""
            }
            syncSettingsFromStore()
            let count = SettingsStore.shared.textShortcuts.count
            return "Đã đồng bộ (\(count) gõ tắt)"
        }
        if SettingsStore.shared.pullFromKeychainIfNewer() {
            syncSettingsFromStore()
            return "Đã đồng bộ qua Keychain"
        }
        if !hasFullAccess {
            return "Cần bật Full Access"
        }
        return "Bấm Đồng bộ trong App trước"
    }

    private func renderToolbarSuggestions(_ suggestions: [GrammarSuggestion]) {
        clearToolbar()

        if suggestions.isEmpty {
            renderToolbarDefault(status: nil)
            return
        }

        toolbarStack.addArrangedSubview(makeStatusBadge(count: suggestions.count))

        for suggestion in suggestions.prefix(2) {
            let title = "\(suggestion.original) → \(suggestion.suggestion)"
            toolbarStack.addArrangedSubview(makeToolbarPill(title: title, symbol: nil, style: .primary) { [weak self] in
                self?.applySuggestion(suggestion)
            })
        }

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "×", symbol: nil, style: .subtle) { [weak self] in
            self?.currentSuggestions = []
            self?.renderToolbarDefault(status: nil)
        })
    }

    private func renderSynonymToolbar(word: String, synonyms: [String]) {
        clearToolbar()

        if synonyms.isEmpty {
            renderToolbarDefault(status: "No synonyms")
            return
        }

        for syn in synonyms.prefix(4) {
            toolbarStack.addArrangedSubview(makeToolbarPill(title: syn, symbol: nil, style: .primary) { [weak self] in
                guard let self else { return }
                self.triggerHaptic()
                let before = self.currentSentenceBeforeCursor()
                if let range = before.range(of: word, options: .backwards) {
                    let updated = before.replacingCharacters(in: range, with: syn)
                    self.replaceTextBeforeCursor(original: before, replacement: updated)
                }
                self.renderToolbarDefault(status: nil)
            })
        }

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "×", symbol: nil, style: .subtle) { [weak self] in
            self?.renderToolbarDefault(status: nil)
        })
    }

    // MARK: - Bilingual Emoji Search & Live Toolbar Suggestions (CLDR + Emojibase)

    private func enterEmojiSearchMode() {
        triggerHaptic()
        isEmojiSearchActive = true
        emojiSearchQuery = ""
        activeEmojiSuggestions = []
        resetComposingState()
        currentPage = .letters
        rebuildKeyRows()
        renderEmojiSearchToolbar()
    }

    private func exitEmojiSearchMode() {
        guard isEmojiSearchActive else { return }
        isEmojiSearchActive = false
        emojiSearchQuery = ""
        renderToolbarDefault(status: nil)
    }

    private func renderEmojiSearchToolbar() {
        clearToolbar()

        let queryText = emojiSearchQuery.isEmpty ? "Tìm emoji..." : emojiSearchQuery
        let queryBtn = makeToolbarPill(title: queryText, symbol: "magnifyingglass", style: .subtle) { [weak self] in
            self?.emojiSearchQuery = ""
            self?.renderEmojiSearchToolbar()
        }
        toolbarStack.addArrangedSubview(queryBtn)

        let matches: [String]
        if emojiSearchQuery.isEmpty {
            matches = Array(SettingsStore.shared.recentEmojis.prefix(5))
        } else {
            matches = EmojiSearchEngine.shared.search(query: emojiSearchQuery, limit: 5)
        }

        for emoji in matches {
            var cfg = UIButton.Configuration.filled()
            cfg.title = emoji
            cfg.baseBackgroundColor = pillBg
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 7, bottom: 2, trailing: 7)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 20)
                return out
            }
            let btn = UIButton(configuration: cfg)
            btn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.triggerHaptic()
                SettingsStore.shared.recordRecentEmoji(emoji)
                self.resetComposingState()
                self.lastKeyInputTime = Date().timeIntervalSince1970
                self.mirrorInsert(emoji)
                self.exitEmojiSearchMode()
            }, for: .touchUpInside)
            toolbarStack.addArrangedSubview(btn)
        }

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "×", symbol: nil, style: .subtle) { [weak self] in
            self?.triggerHaptic()
            self?.exitEmojiSearchMode()
        })
    }

    private func updateLiveEmojiSuggestions() {
        guard !isEmojiSearchActive,
              currentSuggestions.isEmpty,
              currentPage == .letters,
              !fieldPolicy.isLiteralField else {
            return
        }

        if composingWord.count < 2 {
            if !activeEmojiSuggestions.isEmpty {
                activeEmojiSuggestions = []
                renderToolbarDefault(status: nil)
            }
            return
        }

        let prevWord = precedingWordBeforeComposing()
        let matches = EmojiSearchEngine.shared.suggestForContext(
            word: composingWord,
            previousWord: prevWord,
            limit: 3
        )
        if matches == activeEmojiSuggestions { return }
        activeEmojiSuggestions = matches

        if matches.isEmpty {
            renderToolbarDefault(status: nil)
        } else {
            renderLiveEmojiToolbar(matches)
        }
    }

    private func renderLiveEmojiToolbar(_ emojis: [String]) {
        clearToolbar()

        toolbarStack.addArrangedSubview(makeStatusBadge(count: currentSuggestions.count))

        let langBtn = makeToolbarPill(title: inputLang.rawValue, symbol: nil, style: .subtle) { [weak self] in
            self?.toggleInputLanguage()
        }
        toolbarLangButton = langBtn
        toolbarStack.addArrangedSubview(langBtn)

        for emoji in emojis {
            var cfg = UIButton.Configuration.filled()
            cfg.title = emoji
            cfg.baseBackgroundColor = pillBg
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 7, bottom: 2, trailing: 7)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 19)
                return out
            }
            let btn = UIButton(configuration: cfg)
            btn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.triggerHaptic()
                SettingsStore.shared.recordRecentEmoji(emoji)
                let suffix = self.composingWord.isEmpty ? emoji : " \(emoji)"
                self.resetComposingState()
                self.activeEmojiSuggestions = []
                self.lastKeyInputTime = Date().timeIntervalSince1970
                self.mirrorInsert(suffix)
                self.renderToolbarDefault(status: nil)
            }, for: .touchUpInside)
            toolbarStack.addArrangedSubview(btn)
        }

        toolbarStack.addArrangedSubview(makeToolbarPill(title: "", symbol: "slider.horizontal.3", style: .subtle) { [weak self] in
            guard let self else { return }
            self.triggerHaptic()
            self.composingWord = ""
            self.activeEmojiSuggestions = []
            self.currentPage = (self.currentPage == .quickSettings) ? .letters : .quickSettings
            self.rebuildKeyRows()
        })
    }

    private func precedingContextBeforeComposing() -> String {
        let ctx = effectiveContextBeforeInput() ?? ""
        if !composingWord.isEmpty && ctx.hasSuffix(composingWord) {
            return String(ctx.dropLast(composingWord.count))
        }
        return ctx
    }

    private func precedingWordBeforeComposing() -> String? {
        let before = precedingContextBeforeComposing()
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var chars: [Character] = []
        for ch in trimmed.reversed() {
            if ch.isLetter {
                chars.append(ch)
            } else {
                break
            }
        }
        guard !chars.isEmpty else { return nil }
        return String(chars.reversed())
    }

    private enum PillStyle { case primary, subtle }

    private func makeToolbarPill(title: String, symbol: String?, style: PillStyle, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        if !title.isEmpty {
            config.title = title
        }
        if let symbol {
            config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
            config.imagePadding = title.isEmpty ? 0 : 4
        }
        config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: title.isEmpty ? 8 : 9, bottom: 5, trailing: title.isEmpty ? 8 : 9)
        config.cornerStyle = .capsule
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
            config.baseBackgroundColor = pillBg
            config.baseForegroundColor = .label
            config.background.strokeColor = UIColor.separator
            config.background.strokeWidth = 0.6
        }

        let btn = UIButton(configuration: config)
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    // MARK: - Hybrid Grammar Checking (Throttled for Performance)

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

    private func lastWordForSynonym() -> String {
        let before = (textDocumentProxy.documentContextBeforeInput ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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

    private func scheduleOfflineCheck(delay: TimeInterval = 0.28) {
        offlineDebounceItem?.cancel()
        guard inputLang == .english else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.runInstantOfflineCheck()
        }
        offlineDebounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func runInstantOfflineCheck() {
        guard inputLang == .english else { return }
        let text = currentSentenceBeforeCursor()
        let issues = offlineChecker
            .check(text: text)
            .filter { !SettingsStore.shared.isIgnored($0.original) }
        currentSuggestions = issues
        updateStatusBadge()
        if currentPage == .suggestions {
            suggestionsPanel.render(suggestions: issues)
        }
    }

    private func scheduleAiCheck() {
        aiDebounceItem?.cancel()
        guard hasFullAccess,
              inputLang == .english,
              SettingsStore.shared.autoCheckEnabled,
              !SettingsStore.shared.apiKey.isEmpty else {
            return
        }

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let text = self.currentSentenceBeforeCursor().trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.split(separator: " ").count >= 2, text != self.lastAiCheckedText else { return }
            self.runAiCheck(silentIfClean: true)
        }
        aiDebounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: item)
    }

    private func runManualCheck() {
        let text = currentSentenceBeforeCursor().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if currentPage == .suggestions {
                suggestionsPanel.render(suggestions: [], statusOverride: "Hãy nhập câu tiếng Anh trước")
            }
            return
        }

        let offline = offlineChecker
            .check(text: text)
            .filter { !SettingsStore.shared.isIgnored($0.original) }
        currentSuggestions = offline
        updateStatusBadge()
        if currentPage == .suggestions {
            suggestionsPanel.render(suggestions: offline, statusOverride: hasFullAccess ? "Đang kiểm tra bằng AI..." : nil)
        }

        if hasFullAccess && !SettingsStore.shared.apiKey.isEmpty {
            runAiCheck(silentIfClean: false)
        } else if currentPage == .suggestions {
            suggestionsPanel.render(suggestions: offline, statusOverride: offline.isEmpty ? (hasFullAccess ? nil : "Chế độ Offline (chưa bật Full Access)") : nil)
        }
    }

    private func runAiCheck(silentIfClean: Bool) {
        let text = currentSentenceBeforeCursor().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastAiCheckedText = text

        activeAiTask?.cancel()
        activeAiTask = Task { [weak self] in
            do {
                let aiIssues = try await AiGrammarClient.shared.checkGrammar(text: text)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    let offline = self.offlineChecker.check(text: text)
                    let merged = self.mergeSuggestions(offline: offline, ai: aiIssues)
                        .filter { !SettingsStore.shared.isIgnored($0.original) }
                    self.currentSuggestions = merged
                    self.updateStatusBadge()
                    if self.currentPage == .suggestions {
                        self.suggestionsPanel.render(suggestions: merged)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    if !silentIfClean && self.currentPage == .suggestions {
                        self.suggestionsPanel.render(suggestions: self.currentSuggestions, statusOverride: "Không kết nối được AI (dùng chế độ Offline)")
                    }
                }
            }
        }
    }

    private func runQuickSynonyms() {
        guard hasFullAccess else {
            renderToolbarDefault(status: "Bật Full Access")
            return
        }
        let word = lastWordForSynonym()
        guard word.count >= 2 else {
            renderToolbarDefault(status: "Gõ 1 từ trước")
            return
        }
        let context = currentSentenceBeforeCursor()
        renderToolbarDefault(status: "Finding...")

        activeAiTask?.cancel()
        activeAiTask = Task { [weak self] in
            do {
                let syns = try await AiGrammarClient.shared.quickSynonyms(word: word, context: context)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.renderSynonymToolbar(word: word, synonyms: syns)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.renderToolbarDefault(status: "AI error")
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
            renderToolbarDefault(status: "Bật Full Access")
            return
        }
        let sentence = currentSentenceBeforeCursor()
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            renderToolbarDefault(status: "Nhập câu trước")
            return
        }
        renderToolbarDefault(status: "Rewriting...")

        activeAiTask?.cancel()
        activeAiTask = Task { [weak self] in
            do {
                let rewritten = try await AiGrammarClient.shared.rewrite(text: trimmed, tone: tone)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, !rewritten.isEmpty else { return }
                    self.replaceTextBeforeCursor(original: sentence, replacement: rewritten)
                    self.currentSuggestions = []
                    SettingsStore.shared.fixesCount += 1
                    self.renderToolbarDefault(status: "Done")
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.renderToolbarDefault(status: "AI error")
                }
            }
        }
    }

    private func applySuggestion(_ item: GrammarSuggestion) {
        let before = currentSentenceBeforeCursor()
        guard let range = before.range(of: item.original, options: .backwards) else { return }
        let updated = before.replacingCharacters(in: range, with: item.suggestion)
        replaceTextBeforeCursor(original: before, replacement: updated)
        currentSuggestions.removeAll { $0 == item }
        SettingsStore.shared.fixesCount += 1
        updateStatusBadge()
        triggerHaptic()
        if currentSuggestions.isEmpty {
            currentPage = .letters
            rebuildKeyRows()
        } else if currentPage == .suggestions {
            suggestionsPanel.render(suggestions: currentSuggestions)
        }
    }

    private func applyAllSuggestions() {
        var text = currentSentenceBeforeCursor()
        let original = text
        var applied = 0
        for item in currentSuggestions {
            if let range = text.range(of: item.original, options: .backwards) {
                text = text.replacingCharacters(in: range, with: item.suggestion)
                applied += 1
            }
        }
        if applied > 0 {
            replaceTextBeforeCursor(original: original, replacement: text)
            SettingsStore.shared.fixesCount += applied
        }
        currentSuggestions = []
        updateStatusBadge()
        triggerHaptic()
        currentPage = .letters
        rebuildKeyRows()
    }

    private func replaceTextBeforeCursor(original: String, replacement: String) {
        isProgrammaticEdit = true
        defer { isProgrammaticEdit = false }
        for _ in 0..<original.count {
            textDocumentProxy.deleteBackward()
        }
        textDocumentProxy.insertText(replacement)
    }

    // MARK: - Native iOS 26 Keyboard Layout (Zero-Rebuild Shift)

    private var isLandscapePhone: Bool {
        guard traitCollection.userInterfaceIdiom != .pad else { return false }
        if traitCollection.verticalSizeClass == .compact { return true }
        return view.bounds.width > 500
    }

    private func keyHeightForDevice() -> CGFloat {
        let isPad = traitCollection.userInterfaceIdiom == .pad
        if isLandscapePhone {
            switch SettingsStore.shared.keyboardSize {
            case "compact": return 30
            case "large": return 38
            default: return 34
            }
        }
        switch SettingsStore.shared.keyboardSize {
        case "compact": return isPad ? 48 : 42
        case "large": return isPad ? 62 : 53
        default: return isPad ? 54 : 47
        }
    }

    private func rowSpacingForSize() -> CGFloat {
        if isLandscapePhone { return 5 }
        switch SettingsStore.shared.keyboardSize {
        case "compact": return 9
        case "large": return 12
        default: return 11
        }
    }

    private func totalKeyboardHeight() -> CGFloat {
        let keyH = keyHeightForDevice()
        let gap = rowSpacingForSize()
        let barH: CGFloat = isLandscapePhone ? 30 : 36
        let rootGap: CGFloat = isLandscapePhone ? 5 : 8
        // top(4) + toolbar + rootGap + 4 rows + 3 gaps + bottom(4)
        return 4 + barH + rootGap + (keyH * 4 + gap * 3) + 4
    }

    private func applyKeyboardHeight(animated: Bool) {
        let land = isLandscapePhone
        lastWasLandscape = land
        rootStack.spacing = land ? 5 : 8
        toolbarHeightConstraint?.constant = land ? 30 : 36
        keysStack.spacing = rowSpacingForSize()
        keyboardHeightConstraint?.constant = totalKeyboardHeight()
        if animated {
            UIView.animate(withDuration: 0.18) {
                self.view.layoutIfNeeded()
            }
        } else {
            view.setNeedsLayout()
        }
    }

    private func rebuildKeyRows() {
        keyPopup.dismiss()
        touchSurface.cancelAllTouches()
        builtKeyTargets.removeAll()
        touchSurface.passthroughGlobeButton = nil
        letterButtons.removeAll()
        shiftButton = nil
        spaceButton = nil
        applyKeyboardHeight(animated: false)

        keysStack.arrangedSubviews.forEach {
            keysStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let isPad = traitCollection.userInterfaceIdiom == .pad
        let keyHeight = keyHeightForDevice()
        let hGap: CGFloat = isPad ? 7 : 5.5

        if currentPage == .emoji || currentPage == .quickSettings || currentPage == .suggestions {
            touchSurface.isKeySurfaceActive = false
            touchSurface.setKeyTargets([])
            keysStack.distribution = .fill
            let panel: UIView
            switch currentPage {
            case .emoji:
                emojiPicker.reloadRecents()
                panel = emojiPicker
            case .quickSettings:
                quickSettingsPanel.clearStatus()
                quickSettingsPanel.refresh()
                panel = quickSettingsPanel
            default:
                suggestionsPanel.render(suggestions: currentSuggestions)
                panel = suggestionsPanel
            }
            keysStack.addArrangedSubview(panel)
            return
        }

        touchSurface.isKeySurfaceActive = true
        keysStack.distribution = .fillEqually

        switch currentPage {
        case .letters:
            addUniformRow(["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"], height: keyHeight, spacing: hGap, trackLetters: true)
            let availW = max(320, view.bounds.width - 6)
            let pitch = (availW - 9 * hGap) / 10.0 + hGap
            let row2Indent = round(pitch * 0.5)
            addIndentedRow(["a", "s", "d", "f", "g", "h", "j", "k", "l"], indent: row2Indent, height: keyHeight, spacing: hGap)
            addThirdRow(keys: ["z", "x", "c", "v", "b", "n", "m"], page: .letters, height: keyHeight, spacing: hGap)
            updateShiftVisuals()
        case .numbers:
            addUniformRow(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], height: keyHeight, spacing: hGap, trackLetters: false)
            addUniformRow(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""], height: keyHeight, spacing: hGap, trackLetters: false)
            addThirdRow(keys: [".", ",", "?", "!", "'"], page: .numbers, height: keyHeight, spacing: hGap)
        case .symbols:
            addUniformRow(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="], height: keyHeight, spacing: hGap, trackLetters: false)
            addUniformRow(["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"], height: keyHeight, spacing: hGap, trackLetters: false)
            addThirdRow(keys: [".", ",", "?", "!", "'"], page: .symbols, height: keyHeight, spacing: hGap)
        case .emoji, .quickSettings, .suggestions:
            break
        }

        addBottomRow(height: keyHeight, spacing: hGap, isPad: isPad)
        touchSurface.setKeyTargets(builtKeyTargets)
    }

    /// Updates all letter key labels & Shift button appearance in-place (<0.05ms, zero view rebuilds).
    private func updateShiftVisuals() {
        let upper = isShifted || isCapsLocked
        for item in letterButtons {
            let label = upper ? item.base.uppercased() : item.base
            if item.button.title(for: .normal) != label {
                item.button.setTitle(label, for: .normal)
            }
        }
        if let sBtn = shiftButton {
            let active = isShifted || isCapsLocked
            let symbol = isCapsLocked ? "capslock.fill" : (isShifted ? "shift.fill" : "shift")
            let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            sBtn.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
            sBtn.tintColor = active ? .black : .label
            sBtn.backgroundColor = active ? .white : specialKeyBg
        }
    }

    private func addUniformRow(_ keys: [String], height: CGFloat, spacing: CGFloat, trackLetters: Bool) {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = spacing
        row.distribution = .fillEqually

        for k in keys {
            let btn = makeLetterKey(base: k, isLetter: trackLetters)
            if trackLetters { letterButtons.append((btn, k)) }
            row.addArrangedSubview(btn)
        }
        keysStack.addArrangedSubview(row)
    }

    private func addIndentedRow(_ keys: [String], indent: CGFloat, height: CGFloat, spacing: CGFloat) {
        let wrapper = UIView()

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
            let btn = makeLetterKey(base: k, isLetter: true)
            letterButtons.append((btn, k))
            row.addArrangedSubview(btn)
        }
        keysStack.addArrangedSubview(wrapper)
    }

    private func addThirdRow(keys: [String], page: KeyboardPage, height: CGFloat, spacing: CGFloat) {
        let outer = UIStackView()
        outer.axis = .horizontal
        outer.spacing = spacing + 4

        let leftSpecial: UIButton
        switch page {
        case .numbers:
            leftSpecial = makeSpecialTextKey("#+=", kind: .symbolsSwitch)
        case .symbols:
            leftSpecial = makeSpecialTextKey("123", kind: .symbolsSwitch)
        default:
            let btn = makeSpecialSymbolKey("shift", kind: .shift)
            shiftButton = btn
            leftSpecial = btn
        }
        leftSpecial.widthAnchor.constraint(equalToConstant: 44).isActive = true

        let isLetters = (page == .letters)
        let midRow = UIStackView()
        midRow.axis = .horizontal
        midRow.spacing = spacing
        midRow.distribution = .fillEqually
        for k in keys {
            let btn = makeLetterKey(base: k, isLetter: isLetters)
            if isLetters { letterButtons.append((btn, k)) }
            midRow.addArrangedSubview(btn)
        }

        let deleteBtn = makeSpecialSymbolKey("delete.left", kind: .backspace)
        deleteBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true

        outer.addArrangedSubview(leftSpecial)
        outer.addArrangedSubview(midRow)
        outer.addArrangedSubview(deleteBtn)
        keysStack.addArrangedSubview(outer)
    }

    private func addBottomRow(height: CGFloat, spacing: CGFloat, isPad: Bool) {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = spacing

        let modeTitle = (currentPage == .letters) ? "123" : "ABC"
        let modeBtn = makeSpecialTextKey(modeTitle, kind: .modeSwitch)
        modeBtn.widthAnchor.constraint(equalToConstant: isPad ? 72 : 48).isActive = true
        row.addArrangedSubview(modeBtn)

        let emojiBtn = makeSpecialSymbolKey("face.smiling", kind: .emoji)
        emojiBtn.widthAnchor.constraint(equalToConstant: isPad ? 58 : 44).isActive = true
        row.addArrangedSubview(emojiBtn)

        if needsInputModeSwitchKey {
            let globeBtn = UIButton(type: .system)
            let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            globeBtn.setImage(UIImage(systemName: "globe", withConfiguration: cfg), for: .normal)
            globeBtn.tintColor = .label
            globeBtn.backgroundColor = specialKeyBg
            globeBtn.layer.cornerRadius = 8.5
            globeBtn.widthAnchor.constraint(equalToConstant: 42).isActive = true
            // Native iOS handler: tap switches keyboard, long-press shows iOS keyboard picker menu
            globeBtn.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
            touchSurface.passthroughGlobeButton = globeBtn
            row.addArrangedSubview(globeBtn)
        }

        let sBtn = makeSpaceKey(title: inputLang.spaceTitle)
        spaceButton = sBtn
        row.addArrangedSubview(sBtn)

        let returnBtn = makeSpecialSymbolKey("return", kind: .returnKey)
        returnBtn.widthAnchor.constraint(equalToConstant: isPad ? 104 : 84).isActive = true
        row.addArrangedSubview(returnBtn)

        keysStack.addArrangedSubview(row)
    }

    // MARK: - Key Builders (Pure visual keys driven by KeyboardTouchSurfaceView)

    private func makeLetterKey(base: String, isLetter: Bool) -> UIButton {
        let btn = UIButton(type: .custom)
        btn.isUserInteractionEnabled = false
        btn.setTitle(base, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: isLandscapePhone ? 19 : 22, weight: .regular)
        btn.setTitleColor(.label, for: .normal)
        btn.backgroundColor = letterKeyBg
        btn.layer.cornerRadius = 8.5

        builtKeyTargets.append(KeyboardTouchSurfaceView.KeyTarget(
            view: btn,
            kind: .character(base: base, isLetter: isLetter),
            normalBg: letterKeyBg,
            pressedBg: letterKeyPressedBg,
            hasVariants: KeyPopupView.variantMap[base.lowercased()] != nil
        ))
        return btn
    }

    private func insertDirectVariant(_ text: String) {
        triggerHaptic()
        lastKeyInputTime = Date().timeIntervalSince1970
        needsProxySeed = false
        let isLetter = text.first?.isLetter == true
        if isLetter {
            composingWord.append(text)
            rawComposingKeys.append(text)
        } else {
            resetComposingState()
        }
        mirrorInsert(text)
        if isShifted && !isCapsLocked && isLetter {
            isShifted = false
            updateShiftVisuals()
        }
        if currentPage == .symbols || (currentPage == .numbers && text.first?.isNumber != true) {
            currentPage = .letters
            rebuildKeyRows()
        }
    }

    private func makeSpaceKey(title: String) -> UIButton {
        let btn = UIButton(type: .custom)
        btn.isUserInteractionEnabled = false
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .regular)
        btn.setTitleColor(.secondaryLabel, for: .normal)
        btn.backgroundColor = letterKeyBg
        btn.layer.cornerRadius = 8.5

        builtKeyTargets.append(KeyboardTouchSurfaceView.KeyTarget(
            view: btn,
            kind: .space,
            normalBg: letterKeyBg,
            pressedBg: letterKeyPressedBg,
            hasVariants: false
        ))
        return btn
    }

    private func makeSpecialTextKey(_ title: String, kind: KeyboardTouchSurfaceView.KeyKind) -> UIButton {
        let btn = UIButton(type: .custom)
        btn.isUserInteractionEnabled = false
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        btn.setTitleColor(.label, for: .normal)
        btn.backgroundColor = specialKeyBg
        btn.layer.cornerRadius = 8.5

        builtKeyTargets.append(KeyboardTouchSurfaceView.KeyTarget(
            view: btn,
            kind: kind,
            normalBg: specialKeyBg,
            pressedBg: letterKeyPressedBg,
            hasVariants: false
        ))
        return btn
    }

    private func makeSpecialSymbolKey(_ symbol: String, kind: KeyboardTouchSurfaceView.KeyKind) -> UIButton {
        let btn = UIButton(type: .custom)
        btn.isUserInteractionEnabled = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        btn.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        btn.tintColor = .label
        btn.backgroundColor = specialKeyBg
        btn.layer.cornerRadius = 8.5

        builtKeyTargets.append(KeyboardTouchSurfaceView.KeyTarget(
            view: btn,
            kind: kind,
            normalBg: specialKeyBg,
            pressedBg: letterKeyPressedBg,
            hasVariants: false
        ))
        return btn
    }

    // MARK: - Input Handling (Zero-IPC Composing Buffer + Minimal-Diff Telex + Statistical EN/VI Restore)

    /// Statistical EN/VI auto-restore on word completion (Space / punctuation / Return):
    /// When typing in VI single-mode, words whose raw English form overwhelmingly outscores
    /// the Telex-transformed syllable (given OpenSubtitles frequency stats + preceding context)
    /// are seamlessly restored to English (`tét` -> `test`, `mỏe` -> `more`, `lèt` -> `left`,
    /// `sẩi` -> `safari`, `is there` -> `there`, while preserving `tất cả`, `có thể`, `ăn tô phở`).
    @discardableResult
    private func tryStatisticalEnglishRestore() -> Bool {
        guard inputLang == .vietnamese,
              !fieldPolicy.isLiteralField,
              !bypassTelexForWord,
              !composingWord.isEmpty,
              composingWord != rawComposingKeys else {
            return false
        }

        let preceding = precedingContextBeforeComposing()
        guard WordLanguageModel.shared.shouldRestoreEnglish(
            raw: rawComposingKeys,
            telex: composingWord,
            precedingContext: preceding
        ) else {
            return false
        }

        guard let restoreDiff = VietnameseTelex.minimalDiffStrings(
            original: composingWord,
            updated: rawComposingKeys
        ) else {
            return false
        }

        let prevWord = composingWord
        if applyVerifiedDiff(
            expected: prevWord,
            deleteCount: restoreDiff.deleteCount,
            replacement: restoreDiff.replacement
        ) {
            composingWord = rawComposingKeys
            bypassTelexForWord = true
            return true
        }
        return false
    }

    private func tryExpandComposingShortcut() -> Bool {
        guard !fieldPolicy.isLiteralField,
              !composingWord.isEmpty,
              let expanded = SettingsStore.shared.expandShortcut(composingWord) else {
            return false
        }
        let expected = composingWord
        lastKeyInputTime = Date().timeIntervalSince1970
        let ok = applyVerifiedDiff(expected: expected, deleteCount: expected.count, replacement: expanded)
        resetComposingState()
        return ok
    }

    private func handleCharacterInput(_ key: String, isLetter: Bool) {
        triggerHaptic()
        lastKeyInputTime = Date().timeIntervalSince1970
        canReEditOnBackspace = false

        if isEmojiSearchActive {
            if isLetter && inputLang == .vietnamese {
                let parts = emojiSearchQuery.split(separator: " ", omittingEmptySubsequences: false)
                let tail = String(parts.last ?? "")
                if let res = VietnameseTelex.process(word: tail, key: key) {
                    let keep = max(0, emojiSearchQuery.count - res.deleteCount)
                    emojiSearchQuery = String(emojiSearchQuery.prefix(keep)) + res.replacement
                } else {
                    emojiSearchQuery.append(key.lowercased())
                }
            } else {
                emojiSearchQuery.append(key.lowercased())
            }
            if isShifted && !isCapsLocked && isLetter {
                isShifted = false
                updateShiftVisuals()
            }
            renderEmojiSearchToolbar()
            return
        }

        if inputLang == .vietnamese && isLetter && !fieldPolicy.isLiteralField {
            // Seed once from proxy ONLY when cursor was moved or Space was deleted after an existing NFC word
            if composingWord.isEmpty && needsProxySeed {
                let lower = key.lowercased()
                if "sfrxjzwaeođd".contains(lower),
                   let ctx = effectiveContextBeforeInput(),
                   let existing = CompositionSync.trailingNfcWord(ctx) {
                    composingWord = existing
                    rawComposingKeys = existing
                }
            }
            needsProxySeed = false

            if bypassTelexForWord {
                composingWord.append(key)
                rawComposingKeys.append(key)
                mirrorInsert(key)
                if isShifted && !isCapsLocked {
                    isShifted = false
                    updateShiftVisuals()
                }
                updateLiveEmojiSuggestions()
                return
            }

            let nextRaw = rawComposingKeys + key
            let telexResult = VietnameseTelex.process(word: composingWord, key: key)
            let candidateWord: String
            if let res = telexResult {
                let prefixLen = max(0, composingWord.count - res.deleteCount)
                candidateWord = String(composingWord.prefix(prefixLen)) + res.replacement
            } else {
                candidateWord = composingWord + key
            }

            // Smart English-in-VI Auto-Restore (structural syllable validation mid-word)
            if !VietnameseTelex.isValidVietnameseSyllablePrefix(candidateWord) {
                bypassTelexForWord = true
                if composingWord != rawComposingKeys,
                   let restoreDiff = VietnameseTelex.minimalDiffStrings(original: composingWord, updated: nextRaw) {
                    let prevWord = composingWord
                    if applyVerifiedDiff(expected: prevWord, deleteCount: restoreDiff.deleteCount, replacement: restoreDiff.replacement) {
                        composingWord = nextRaw
                        rawComposingKeys = nextRaw
                    } else {
                        mirrorInsert(key)
                    }
                } else {
                    composingWord = nextRaw
                    rawComposingKeys = nextRaw
                    mirrorInsert(key)
                }
                if isShifted && !isCapsLocked {
                    isShifted = false
                    updateShiftVisuals()
                }
                updateLiveEmojiSuggestions()
                return
            }

            if let res = telexResult {
                let prevWord = composingWord
                if applyVerifiedDiff(expected: prevWord, deleteCount: res.deleteCount, replacement: res.replacement) {
                    composingWord = candidateWord
                    rawComposingKeys = nextRaw
                } else {
                    mirrorInsert(key)
                }
            } else {
                composingWord.append(key)
                rawComposingKeys = nextRaw
                mirrorInsert(key)
            }

            if isShifted && !isCapsLocked {
                isShifted = false
                updateShiftVisuals()
            }
            updateLiveEmojiSuggestions()
            return
        }

        if isLetter {
            composingWord.append(key)
            rawComposingKeys.append(key)
        } else {
            if ".,!?;:)".contains(key) {
                if !tryExpandComposingShortcut() {
                    _ = tryStatisticalEnglishRestore()
                }
            }
            resetComposingState()
            if !activeEmojiSuggestions.isEmpty {
                activeEmojiSuggestions = []
                if currentSuggestions.isEmpty { renderToolbarDefault(status: nil) }
            }
        }

        mirrorInsert(key)

        if isLetter {
            updateLiveEmojiSuggestions()
        }

        if isShifted && !isCapsLocked && isLetter {
            isShifted = false
            updateShiftVisuals()
        }
        if key == "." || key == "!" || key == "?" {
            if !isCapsLocked && SettingsStore.shared.autoCapEnabled {
                isShifted = true
                updateShiftVisuals()
            }
            if inputLang == .english {
                scheduleOfflineCheck(delay: 0.08)
                scheduleAiCheck()
            }
        } else if inputLang == .english {
            scheduleOfflineCheck(delay: 0.35)
            scheduleAiCheck()
        }

        // Auto-return to letter keyboard after picking a special symbol
        if currentPage == .symbols || (currentPage == .numbers && key.first?.isNumber != true) {
            currentPage = .letters
            rebuildKeyRows()
        }
    }

    private func handleSpace() {
        triggerHaptic()
        let now = Date().timeIntervalSince1970
        lastKeyInputTime = now

        if isEmojiSearchActive {
            if !emojiSearchQuery.isEmpty && !emojiSearchQuery.hasSuffix(" ") {
                emojiSearchQuery.append(" ")
                renderEmojiSearchToolbar()
            }
            return
        }

        if !activeEmojiSuggestions.isEmpty {
            activeEmojiSuggestions = []
            if currentSuggestions.isEmpty {
                renderToolbarDefault(status: nil)
            }
        }

        if tryExpandComposingShortcut() {
            mirrorInsert(" ")
            lastSpaceTapTime = now
            if inputLang == .english && !fieldPolicy.shouldDisableGrammarCheck {
                scheduleOfflineCheck(delay: 0.08)
                scheduleAiCheck()
            }
            return
        }

        // Statistical EN/VI auto-restore on word completion (e.g. `tét` -> `test`, `mỏe` -> `more`, `is there` -> `there`)
        _ = tryStatisticalEnglishRestore()

        let hadWord = !composingWord.isEmpty
        if hadWord {
            // VietTelex EngineBridge reEditWord: remember committed word in RAM so
            // pressing Backspace right after Space ("sư " -> ⌫ -> "r" = "sử") re-opens it in 0ms!
            lastCommittedWord = composingWord
            lastCommittedRaw = rawComposingKeys
            lastCommittedBypass = bypassTelexForWord
            canReEditOnBackspace = true
        } else {
            canReEditOnBackspace = false
        }
        resetComposingState(clearReEdit: false)
        needsProxySeed = false

        if !hadWord && SettingsStore.shared.doubleSpacePeriod && (now - lastSpaceTapTime < 0.32) {
            let before = effectiveContextBeforeInput() ?? ""
            if before.hasSuffix(" "),
               let prevChar = before.dropLast().last,
               prevChar.isLetter || prevChar.isNumber {
                mirrorDeleteBackward()
                mirrorInsert(". ")
                lastSpaceTapTime = 0
                if !isCapsLocked && SettingsStore.shared.autoCapEnabled {
                    isShifted = true
                    updateShiftVisuals()
                }
                if inputLang == .english && !fieldPolicy.shouldDisableGrammarCheck {
                    scheduleOfflineCheck(delay: 0.08)
                    scheduleAiCheck()
                }
                return
            }
        }

        mirrorInsert(" ")
        lastSpaceTapTime = now

        if currentPage == .numbers || currentPage == .symbols {
            currentPage = .letters
            rebuildKeyRows()
        }

        if inputLang == .english && !fieldPolicy.shouldDisableGrammarCheck {
            scheduleOfflineCheck(delay: 0.08)
            scheduleAiCheck()
        }
    }

    private func handleReturn() {
        triggerHaptic()
        lastKeyInputTime = Date().timeIntervalSince1970
        if isEmojiSearchActive {
            if let top = EmojiSearchEngine.shared.search(query: emojiSearchQuery, limit: 1).first {
                SettingsStore.shared.recordRecentEmoji(top)
                mirrorInsert(top)
            }
            exitEmojiSearchMode()
            return
        }
        if !tryExpandComposingShortcut() {
            _ = tryStatisticalEnglishRestore()
        }
        resetComposingState()
        if !activeEmojiSuggestions.isEmpty {
            activeEmojiSuggestions = []
            if currentSuggestions.isEmpty { renderToolbarDefault(status: nil) }
        }
        needsProxySeed = false
        mirrorInsert("\n")
        if !isCapsLocked && SettingsStore.shared.autoCapEnabled && !fieldPolicy.isAddressOrSearchField && !fieldPolicy.isLiteralField {
            isShifted = true
            updateShiftVisuals()
        }
    }

    private func handleShiftTap() {
        triggerHaptic()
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
        updateShiftVisuals()
    }

    private func handleBackspace() {
        triggerHaptic()
        lastKeyInputTime = Date().timeIntervalSince1970
        if isEmojiSearchActive {
            if !emojiSearchQuery.isEmpty {
                emojiSearchQuery.removeLast()
                renderEmojiSearchToolbar()
            } else {
                exitEmojiSearchMode()
            }
            return
        }
        if !composingWord.isEmpty {
            let prevWord = composingWord
            if inputLang == .vietnamese && !bypassTelexForWord,
               let bsDiff = VietnameseTelex.afterBackspace(word: prevWord) {
                let keep = max(0, prevWord.count - bsDiff.deleteCount)
                let updated = String(prevWord.prefix(keep)) + bsDiff.replacement
                if applyVerifiedDiff(expected: prevWord, deleteCount: bsDiff.deleteCount, replacement: bsDiff.replacement) {
                    composingWord = updated
                    if !rawComposingKeys.isEmpty { rawComposingKeys.removeLast() }
                    updateLiveEmojiSuggestions()
                    return
                }
            }
            composingWord.removeLast()
            if !rawComposingKeys.isEmpty {
                rawComposingKeys.removeLast()
            }
            if composingWord.isEmpty {
                resetComposingState()
            }
            mirrorDeleteBackward()
            updateLiveEmojiSuggestions()
            if composingWord.isEmpty {
                updateAutoShift()
            }
            return
        }
        mirrorDeleteBackward()

        // VietTelex reEditWord: deleting the Space right after a committed word immediately
        // restores it into RAM ONLY if effective context confirms the cursor is right after that word.
        if canReEditOnBackspace && !lastCommittedWord.isEmpty {
            let ctx = effectiveContextBeforeInput()
            if ctx == nil || ctx!.hasSuffix(lastCommittedWord) {
                composingWord = lastCommittedWord
                rawComposingKeys = lastCommittedRaw
                bypassTelexForWord = lastCommittedBypass
                canReEditOnBackspace = false
                needsProxySeed = false
            } else {
                resetComposingState()
                needsProxySeed = true
            }
        } else {
            needsProxySeed = true
        }
        updateAutoShift()
    }

    @objc private func handleBackspaceLongPress(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            composingWord = ""
            stopBackspaceRepeat()
            backspaceTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                self?.lastKeyInputTime = Date().timeIntervalSince1970
                self?.isProgrammaticEdit = true
                self?.textDocumentProxy.deleteBackward()
                self?.isProgrammaticEdit = false
            }
        case .ended, .cancelled, .failed:
            stopBackspaceRepeat()
            composingWord = ""
            updateAutoShift()
            if inputLang == .english {
                scheduleOfflineCheck()
            }
        default:
            break
        }
    }

    private func stopBackspaceRepeat() {
        backspaceTimer?.invalidate()
        backspaceTimer = nil
    }

    private func updateAutoShift() {
        guard SettingsStore.shared.autoCapEnabled,
              !fieldPolicy.isLiteralField,
              !fieldPolicy.isAddressOrSearchField,
              !isCapsLocked,
              currentPage == .letters,
              composingWord.isEmpty else {
            if (fieldPolicy.isLiteralField || fieldPolicy.isAddressOrSearchField) && isShifted && !isCapsLocked {
                isShifted = false
                updateShiftVisuals()
            }
            return
        }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        let shouldShift = trimmed.isEmpty
            || trimmed.hasSuffix(".")
            || trimmed.hasSuffix("!")
            || trimmed.hasSuffix("?")
            || before.hasSuffix("\n")
        if shouldShift != isShifted {
            isShifted = shouldShift
            updateShiftVisuals()
        }
    }
}
