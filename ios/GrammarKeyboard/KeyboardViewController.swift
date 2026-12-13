import UIKit

final class KeyboardViewController: UIInputViewController {
    private let rootStack = UIStackView()
    private let toolbarScroll = UIScrollView()
    private let toolbarStack = UIStackView()
    private let keysStack = UIStackView()

    private var isShifted = true
    private var isNumbersMode = false
    private var debounceWorkItem: DispatchWorkItem?
    private var currentSuggestions: [GrammarSuggestion] = []
    private var lastCheckedText = ""

    private let accentGreen = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)

    override func viewDidLoad() {
        super.viewDidLoad()
        setupLayout()
        renderToolbarIdle(status: "GrammarTool")
        rebuildKeyRows()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateAutoShift()
        scheduleAutoCheck()
    }

    private func setupLayout() {
        view.backgroundColor = UIColor.secondarySystemBackground

        rootStack.axis = .vertical
        rootStack.spacing = 6
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6)
        ])

        // Top Grammarly-style suggestion & action bar
        toolbarScroll.showsHorizontalScrollIndicator = false
        toolbarScroll.translatesAutoresizingMaskIntoConstraints = false
        toolbarScroll.heightAnchor.constraint(equalToConstant: 38).isActive = true

        toolbarStack.axis = .horizontal
        toolbarStack.spacing = 6
        toolbarStack.alignment = .center
        toolbarStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarScroll.addSubview(toolbarStack)

        NSLayoutConstraint.activate([
            toolbarStack.topAnchor.constraint(equalTo: toolbarScroll.topAnchor),
            toolbarStack.bottomAnchor.constraint(equalTo: toolbarScroll.bottomAnchor),
            toolbarStack.leadingAnchor.constraint(equalTo: toolbarScroll.leadingAnchor, constant: 4),
            toolbarStack.trailingAnchor.constraint(equalTo: toolbarScroll.trailingAnchor, constant: -4),
            toolbarStack.heightAnchor.constraint(equalTo: toolbarScroll.heightAnchor)
        ])

        keysStack.axis = .vertical
        keysStack.spacing = 7
        keysStack.distribution = .fillEqually

        rootStack.addArrangedSubview(toolbarScroll)
        rootStack.addArrangedSubview(keysStack)
    }

    // MARK: - Grammar Toolbar

    private func clearToolbar() {
        toolbarStack.arrangedSubviews.forEach {
            toolbarStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
    }

    private func renderToolbarIdle(status: String) {
        clearToolbar()

        let checkBtn = makeToolbarButton(title: "Check", primary: true) { [weak self] in
            self?.runGrammarCheck()
        }
        let rewriteBtn = makeToolbarButton(title: "Rewrite", primary: false) { [weak self] in
            self?.runRewrite(tone: "natural")
        }
        let viBtn = makeToolbarButton(title: "VI -> EN", primary: false) { [weak self] in
            self?.runRewrite(tone: "vietlish")
        }

        toolbarStack.addArrangedSubview(checkBtn)
        toolbarStack.addArrangedSubview(rewriteBtn)
        toolbarStack.addArrangedSubview(viBtn)

        let label = UILabel()
        label.text = status
        label.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .secondaryLabel
        toolbarStack.addArrangedSubview(label)
    }

    private func renderToolbarSuggestions(_ suggestions: [GrammarSuggestion]) {
        clearToolbar()

        if suggestions.isEmpty {
            renderToolbarIdle(status: "No issues found")
            return
        }

        for suggestion in suggestions.prefix(4) {
            let title = "\(suggestion.original) -> \(suggestion.suggestion)"
            let pill = makeToolbarButton(title: title, primary: true) { [weak self] in
                self?.applySuggestion(suggestion)
            }
            toolbarStack.addArrangedSubview(pill)
        }

        let rewriteBtn = makeToolbarButton(title: "Rewrite", primary: false) { [weak self] in
            self?.runRewrite(tone: "natural")
        }
        toolbarStack.addArrangedSubview(rewriteBtn)
    }

    private func makeToolbarButton(title: String, primary: Bool, action: @escaping () -> Void) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        btn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 11, bottom: 6, right: 11)
        btn.layer.cornerRadius = 7
        if primary {
            btn.backgroundColor = accentGreen
            btn.setTitleColor(.white, for: .normal)
        } else {
            btn.backgroundColor = UIColor.tertiarySystemBackground
            btn.setTitleColor(.label, for: .normal)
            btn.layer.borderWidth = 0.5
            btn.layer.borderColor = UIColor.separator.cgColor
        }
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    // MARK: - AI Check & Rewrite

    private func currentSentenceBeforeCursor() -> String {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        if let lastBreak = before.lastIndex(of: "\n") {
            return String(before[before.index(after: lastBreak)...])
        }
        return before
    }

    private func scheduleAutoCheck() {
        debounceWorkItem?.cancel()
        guard SettingsStore.shared.autoCheckEnabled else { return }

        let text = currentSentenceBeforeCursor().trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.split(separator: " ").count >= 3, text != lastCheckedText else { return }

        let item = DispatchWorkItem { [weak self] in
            self?.runGrammarCheck()
        }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    private func runGrammarCheck() {
        let text = currentSentenceBeforeCursor()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            renderToolbarIdle(status: "Type a sentence to check")
            return
        }
        lastCheckedText = trimmed
        renderToolbarIdle(status: "Checking...")

        Task { [weak self] in
            do {
                let suggestions = try await AiGrammarClient.shared.checkGrammar(text: trimmed)
                await MainActor.run {
                    self?.currentSuggestions = suggestions
                    self?.renderToolbarSuggestions(suggestions)
                }
            } catch {
                await MainActor.run {
                    self?.renderToolbarIdle(status: error.localizedDescription)
                }
            }
        }
    }

    private func runRewrite(tone: String) {
        let sentence = currentSentenceBeforeCursor()
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            renderToolbarIdle(status: "Type text to rewrite")
            return
        }
        renderToolbarIdle(status: "Rewriting...")

        Task { [weak self] in
            do {
                let rewritten = try await AiGrammarClient.shared.rewrite(text: trimmed, tone: tone)
                await MainActor.run {
                    guard let self, !rewritten.isEmpty else { return }
                    self.replaceTextBeforeCursor(original: sentence, replacement: rewritten)
                    self.renderToolbarIdle(status: "Rewritten")
                }
            } catch {
                await MainActor.run {
                    self?.renderToolbarIdle(status: error.localizedDescription)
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
    }

    private func replaceTextBeforeCursor(original: String, replacement: String) {
        for _ in 0..<original.count {
            textDocumentProxy.deleteBackward()
        }
        textDocumentProxy.insertText(replacement)
    }

    // MARK: - QWERTY / Numbers Keyboard

    private func rebuildKeyRows() {
        keysStack.arrangedSubviews.forEach {
            keysStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let isPad = traitCollection.userInterfaceIdiom == .pad
        let keyHeight: CGFloat = isPad ? 52 : 42

        let rows: [[String]]
        if isNumbersMode {
            rows = [
                ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
                ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
                [".", ",", "?", "!", "'", "⌫"]
            ]
        } else {
            let r1 = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
            let r2 = ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
            let r3 = ["⇧", "z", "x", "c", "v", "b", "n", "m", "⌫"]
            rows = [
                isShifted ? r1.map { $0.uppercased() } : r1,
                isShifted ? r2.map { $0.uppercased() } : r2,
                r3.map { ($0 == "⇧" || $0 == "⌫") ? $0 : (isShifted ? $0.uppercased() : $0) }
            ]
        }

        for row in rows {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = isPad ? 7 : 5
            rowStack.distribution = .fillEqually
            rowStack.heightAnchor.constraint(equalToConstant: keyHeight).isActive = true

            for key in row {
                let isSpecial = (key == "⇧" || key == "⌫")
                let btn = makeKeyButton(title: key, special: isSpecial)
                rowStack.addArrangedSubview(btn)
            }
            keysStack.addArrangedSubview(rowStack)
        }

        // Bottom control row: 123/ABC | Globe | Space | . | Return
        let bottomRow = UIStackView()
        bottomRow.axis = .horizontal
        bottomRow.spacing = isPad ? 7 : 5
        bottomRow.heightAnchor.constraint(equalToConstant: keyHeight).isActive = true

        let modeBtn = makeKeyButton(title: isNumbersMode ? "ABC" : "123", special: true)
        modeBtn.widthAnchor.constraint(equalToConstant: isPad ? 76 : 54).isActive = true

        let globeBtn = makeKeyButton(title: "Next", special: true)
        globeBtn.widthAnchor.constraint(equalToConstant: isPad ? 68 : 48).isActive = true

        let spaceBtn = makeKeyButton(title: "space", special: false)

        let dotBtn = makeKeyButton(title: ".", special: false)
        dotBtn.widthAnchor.constraint(equalToConstant: isPad ? 52 : 38).isActive = true

        let returnBtn = makeKeyButton(title: "return", special: true)
        returnBtn.widthAnchor.constraint(equalToConstant: isPad ? 96 : 72).isActive = true

        bottomRow.addArrangedSubview(modeBtn)
        bottomRow.addArrangedSubview(globeBtn)
        bottomRow.addArrangedSubview(spaceBtn)
        bottomRow.addArrangedSubview(dotBtn)
        bottomRow.addArrangedSubview(returnBtn)
        keysStack.addArrangedSubview(bottomRow)
    }

    private func makeKeyButton(title: String, special: Bool) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(
            ofSize: title.count > 1 ? 14 : 20,
            weight: special ? .medium : .regular
        )
        btn.setTitleColor(.label, for: .normal)
        btn.backgroundColor = special ? UIColor.systemGray4 : UIColor.systemBackground
        btn.layer.cornerRadius = 6
        btn.layer.shadowColor = UIColor.black.cgColor
        btn.layer.shadowOpacity = 0.14
        btn.layer.shadowOffset = CGSize(width: 0, height: 1)
        btn.layer.shadowRadius = 0.5

        btn.addAction(UIAction { [weak self] _ in
            self?.handleKeyTap(title)
        }, for: .touchUpInside)
        return btn
    }

    private func handleKeyTap(_ key: String) {
        switch key {
        case "⇧":
            isShifted.toggle()
            rebuildKeyRows()
        case "⌫":
            textDocumentProxy.deleteBackward()
            updateAutoShift()
        case "123", "ABC":
            isNumbersMode.toggle()
            rebuildKeyRows()
        case "Next":
            advanceToNextInputMode()
        case "space":
            textDocumentProxy.insertText(" ")
            scheduleAutoCheck()
        case "return":
            textDocumentProxy.insertText("\n")
            isShifted = true
            rebuildKeyRows()
        default:
            textDocumentProxy.insertText(key)
            if isShifted && !isNumbersMode {
                isShifted = false
                rebuildKeyRows()
            }
            if key == "." || key == "!" || key == "?" {
                scheduleAutoCheck()
            }
        }
    }

    private func updateAutoShift() {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        let shouldShift = trimmed.isEmpty || trimmed.hasSuffix(".") || trimmed.hasSuffix("!") || trimmed.hasSuffix("?") || before.hasSuffix("\n")
        if shouldShift != isShifted && !isNumbersMode {
            isShifted = shouldShift
            rebuildKeyRows()
        }
    }
}
