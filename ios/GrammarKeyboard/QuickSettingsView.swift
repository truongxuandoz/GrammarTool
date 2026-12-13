import UIKit

/// Clean 2-row Quick Settings & Sync panel that replaces the key area (zero text wrapping).
final class QuickSettingsView: UIView {
    var onClose: (() -> Void)?
    var onSettingChanged: (() -> Void)?
    var onSizeChanged: ((String) -> Void)?
    var onTapSync: (() -> String)?

    private let statusLabel = UILabel()
    private let gridStack = UIStackView()
    private var tileButtons: [String: UIButton] = [:]

    private let accentGreen = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
    private let cardBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.22, green: 0.22, blue: 0.24, alpha: 1.0)
            : UIColor.white
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        // Top header row: Title + Done button
        let header = UIStackView()
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = UILabel()
        titleLbl.text = "Cài đặt nhanh"
        titleLbl.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        titleLbl.textColor = .label

        statusLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .right
        statusLabel.lineBreakMode = .byTruncatingTail

        var doneCfg = UIButton.Configuration.filled()
        doneCfg.title = "Xong"
        doneCfg.cornerStyle = .capsule
        doneCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
        doneCfg.baseBackgroundColor = cardBg
        doneCfg.baseForegroundColor = .label
        doneCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
            return out
        }
        let doneBtn = UIButton(configuration: doneCfg)
        doneBtn.setContentHuggingPriority(.required, for: .horizontal)
        doneBtn.addAction(UIAction { [weak self] _ in
            self?.onClose?()
        }, for: .touchUpInside)

        header.addArrangedSubview(titleLbl)
        header.addArrangedSubview(statusLabel)
        header.addArrangedSubview(doneBtn)

        // 2-row x 3-col grid of clear toggle tiles
        gridStack.axis = .vertical
        gridStack.spacing = 7
        gridStack.distribution = .fillEqually
        gridStack.translatesAutoresizingMaskIntoConstraints = false

        let row1 = UIStackView()
        row1.axis = .horizontal
        row1.spacing = 7
        row1.distribution = .fillEqually

        let row2 = UIStackView()
        row2.axis = .horizontal
        row2.spacing = 7
        row2.distribution = .fillEqually

        let r1Defs: [(String, String, String)] = [
            ("haptic", "Rung phím", "iphone.radiowaves.left.and.right"),
            ("autocap", "Tự viết hoa", "shift"),
            ("doublespace", "Đúp Space .", "space")
        ]
        let r2Defs: [(String, String, String)] = [
            ("autocheck", "Tự kiểm tra", "checkmark.circle"),
            ("shortcuts", "Gõ tắt", "text.badge.star"),
            ("size", "Cỡ phím: M", "textformat.size")
        ]

        for (id, title, sym) in r1Defs {
            let b = makeTileButton(id: id, title: title, symbol: sym)
            tileButtons[id] = b
            row1.addArrangedSubview(b)
        }
        for (id, title, sym) in r2Defs {
            let b = makeTileButton(id: id, title: title, symbol: sym)
            tileButtons[id] = b
            row2.addArrangedSubview(b)
        }

        gridStack.addArrangedSubview(row1)
        gridStack.addArrangedSubview(row2)

        // Bottom prominent Sync button
        var syncCfg = UIButton.Configuration.filled()
        syncCfg.title = "Đồng bộ cài đặt & Gõ tắt từ App (Sync)"
        syncCfg.image = UIImage(systemName: "arrow.triangle.2.circlepath", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        syncCfg.imagePadding = 6
        syncCfg.cornerStyle = .medium
        syncCfg.baseBackgroundColor = accentGreen
        syncCfg.baseForegroundColor = .white
        syncCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
            return out
        }
        let syncBtn = UIButton(configuration: syncCfg)
        syncBtn.translatesAutoresizingMaskIntoConstraints = false
        syncBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let msg = self.onTapSync?() ?? ""
            self.statusLabel.text = msg
            self.statusLabel.textColor = msg.hasPrefix("Đã đồng bộ") ? self.accentGreen : .systemOrange
            self.refresh()
        }, for: .touchUpInside)

        addSubview(header)
        addSubview(gridStack)
        addSubview(syncBtn)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            header.heightAnchor.constraint(equalToConstant: 28),

            gridStack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            gridStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            gridStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            gridStack.bottomAnchor.constraint(equalTo: syncBtn.topAnchor, constant: -8),

            syncBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            syncBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            syncBtn.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            syncBtn.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    private func makeTileButton(id: String, title: String, symbol: String) -> UIButton {
        var cfg = UIButton.Configuration.filled()
        cfg.title = title
        cfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        cfg.imagePlacement = .top
        cfg.imagePadding = 4
        cfg.cornerStyle = .medium
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
            return out
        }

        let btn = UIButton(configuration: cfg)
        btn.addAction(UIAction { [weak self] _ in
            self?.handleTileTap(id)
        }, for: .touchUpInside)
        return btn
    }

    private func handleTileTap(_ id: String) {
        let store = SettingsStore.shared
        switch id {
        case "haptic":
            store.hapticEnabled.toggle()
            store.syncNow()
        case "autocap":
            store.autoCapEnabled.toggle()
            store.syncNow()
        case "doublespace":
            store.doubleSpacePeriod.toggle()
            store.syncNow()
        case "autocheck":
            store.autoCheckEnabled.toggle()
            store.syncNow()
        case "shortcuts":
            store.shortcutsEnabled.toggle()
            store.syncNow()
        case "size":
            let next: String
            switch store.keyboardSize {
            case "compact": next = "standard"
            case "standard": next = "large"
            default: next = "compact"
            }
            store.keyboardSize = next
            store.syncNow()
            onSizeChanged?(next)
        default:
            break
        }
        onSettingChanged?()
        refresh()
    }

    func refresh() {
        let store = SettingsStore.shared
        applyTileState("haptic", active: store.hapticEnabled)
        applyTileState("autocap", active: store.autoCapEnabled)
        applyTileState("doublespace", active: store.doubleSpacePeriod)
        applyTileState("autocheck", active: store.autoCheckEnabled)
        applyTileState("shortcuts", active: store.shortcutsEnabled)

        let sizeText: String
        switch store.keyboardSize {
        case "compact": sizeText = "Cỡ phím: Gọn"
        case "large": sizeText = "Cỡ phím: Lớn"
        default: sizeText = "Cỡ phím: Vừa"
        }
        if let btn = tileButtons["size"], var cfg = btn.configuration {
            cfg.title = sizeText
            cfg.baseBackgroundColor = cardBg
            cfg.baseForegroundColor = .label
            btn.configuration = cfg
        }
    }

    private func applyTileState(_ id: String, active: Bool) {
        guard let btn = tileButtons[id], var cfg = btn.configuration else { return }
        if active {
            cfg.baseBackgroundColor = accentGreen
            cfg.baseForegroundColor = .white
        } else {
            cfg.baseBackgroundColor = cardBg
            cfg.baseForegroundColor = .secondaryLabel
        }
        btn.configuration = cfg
    }

    func clearStatus() {
        statusLabel.text = ""
        statusLabel.textColor = .secondaryLabel
    }
}
