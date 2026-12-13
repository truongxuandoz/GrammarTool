import UIKit

/// Grammarly-style Suggestions Panel that replaces the key area when tapping the error count badge.
final class SuggestionsPanelView: UIView {
    var onApply: ((GrammarSuggestion) -> Void)?
    var onApplyAll: (() -> Void)?
    var onIgnore: ((GrammarSuggestion) -> Void)?
    var onRecheck: (() -> Void)?
    var onClose: (() -> Void)?

    private let titleLabel = UILabel()
    private let applyAllButton = UIButton(type: .system)
    private let scrollView = UIScrollView()
    private let listStack = UIStackView()

    private let accentGreen = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
    private let alertRed = UIColor(red: 0.863, green: 0.149, blue: 0.149, alpha: 1.0)
    private let cardBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.19, green: 0.19, blue: 0.21, alpha: 1.0)
            : UIColor.white
    }
    private let subtleBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.26, green: 0.26, blue: 0.28, alpha: 1.0)
            : UIColor(red: 0.92, green: 0.93, blue: 0.95, alpha: 1.0)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        let header = UIStackView()
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .label

        var allCfg = UIButton.Configuration.filled()
        allCfg.title = "Sửa tất cả"
        allCfg.cornerStyle = .capsule
        allCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
        allCfg.baseBackgroundColor = accentGreen
        allCfg.baseForegroundColor = .white
        allCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
            return out
        }
        applyAllButton.configuration = allCfg
        applyAllButton.setContentHuggingPriority(.required, for: .horizontal)
        applyAllButton.addAction(UIAction { [weak self] _ in
            self?.onApplyAll?()
        }, for: .touchUpInside)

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

        header.addArrangedSubview(titleLabel)
        header.addArrangedSubview(applyAllButton)
        header.addArrangedSubview(doneBtn)

        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        listStack.axis = .vertical
        listStack.spacing = 7
        listStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(listStack)

        addSubview(header)
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            header.heightAnchor.constraint(equalToConstant: 28),

            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            listStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            listStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor)
        ])
    }

    func render(suggestions: [GrammarSuggestion], statusOverride: String? = nil) {
        listStack.arrangedSubviews.forEach {
            listStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        applyAllButton.isHidden = suggestions.count < 2

        if let statusOverride {
            titleLabel.text = statusOverride
            titleLabel.textColor = .secondaryLabel
        } else if suggestions.isEmpty {
            titleLabel.text = "Không có lỗi ngữ pháp"
            titleLabel.textColor = accentGreen
        } else {
            titleLabel.text = "Phát hiện \(suggestions.count) lỗi"
            titleLabel.textColor = alertRed
        }

        if suggestions.isEmpty {
            let emptyCard = UIView()
            emptyCard.backgroundColor = cardBg
            emptyCard.layer.cornerRadius = 11

            let stack = UIStackView()
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false

            let lbl = UILabel()
            lbl.text = statusOverride ?? "Câu hiện tại không phát hiện lỗi."
            lbl.font = UIFont.systemFont(ofSize: 13, weight: .medium)
            lbl.textColor = .secondaryLabel
            lbl.textAlignment = .center

            var recheckCfg = UIButton.Configuration.filled()
            recheckCfg.title = "Kiểm tra lại bằng AI"
            recheckCfg.cornerStyle = .capsule
            recheckCfg.baseBackgroundColor = accentGreen
            recheckCfg.baseForegroundColor = .white
            recheckCfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
            recheckCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
                return out
            }
            let recheckBtn = UIButton(configuration: recheckCfg)
            recheckBtn.addAction(UIAction { [weak self] _ in
                self?.onRecheck?()
            }, for: .touchUpInside)

            stack.addArrangedSubview(lbl)
            stack.addArrangedSubview(recheckBtn)
            emptyCard.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: emptyCard.topAnchor, constant: 22),
                stack.bottomAnchor.constraint(equalTo: emptyCard.bottomAnchor, constant: -22),
                stack.leadingAnchor.constraint(equalTo: emptyCard.leadingAnchor, constant: 12),
                stack.trailingAnchor.constraint(equalTo: emptyCard.trailingAnchor, constant: -12)
            ])
            listStack.addArrangedSubview(emptyCard)
            return
        }

        for item in suggestions {
            listStack.addArrangedSubview(makeCard(for: item))
        }
    }

    private func makeCard(for item: GrammarSuggestion) -> UIView {
        let card = UIView()
        card.backgroundColor = cardBg
        card.layer.cornerRadius = 10

        let vStack = UIStackView()
        vStack.axis = .vertical
        vStack.spacing = 5
        vStack.translatesAutoresizingMaskIntoConstraints = false

        // Row 1: Original -> Suggestion + Apply / Ignore buttons
        let topRow = UIStackView()
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 6

        let diffLabel = UILabel()
        let attr = NSMutableAttributedString(
            string: item.original,
            attributes: [
                .font: UIFont.systemFont(ofSize: 14, weight: .regular),
                .foregroundColor: UIColor.secondaryLabel,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue
            ]
        )
        attr.append(NSAttributedString(
            string: "  →  ",
            attributes: [
                .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: UIColor.tertiaryLabel
            ]
        ))
        attr.append(NSAttributedString(
            string: item.suggestion,
            attributes: [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .semibold),
                .foregroundColor: accentGreen
            ]
        ))
        diffLabel.attributedText = attr
        diffLabel.numberOfLines = 1
        diffLabel.lineBreakMode = .byTruncatingMiddle

        var ignoreCfg = UIButton.Configuration.filled()
        ignoreCfg.title = "Bỏ qua"
        ignoreCfg.cornerStyle = .capsule
        ignoreCfg.baseBackgroundColor = subtleBg
        ignoreCfg.baseForegroundColor = .secondaryLabel
        ignoreCfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 9)
        ignoreCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 11.5, weight: .medium)
            return out
        }
        let ignoreBtn = UIButton(configuration: ignoreCfg)
        ignoreBtn.setContentHuggingPriority(.required, for: .horizontal)
        ignoreBtn.addAction(UIAction { [weak self] _ in
            self?.onIgnore?(item)
        }, for: .touchUpInside)

        var applyCfg = UIButton.Configuration.filled()
        applyCfg.title = "Áp dụng"
        applyCfg.cornerStyle = .capsule
        applyCfg.baseBackgroundColor = accentGreen
        applyCfg.baseForegroundColor = .white
        applyCfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
        applyCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
            return out
        }
        let applyBtn = UIButton(configuration: applyCfg)
        applyBtn.setContentHuggingPriority(.required, for: .horizontal)
        applyBtn.addAction(UIAction { [weak self] _ in
            self?.onApply?(item)
        }, for: .touchUpInside)

        topRow.addArrangedSubview(diffLabel)
        topRow.addArrangedSubview(ignoreBtn)
        topRow.addArrangedSubview(applyBtn)

        // Row 2: Kind + concise reason
        let reasonLabel = UILabel()
        reasonLabel.text = "\(item.kind.uppercased()) · \(item.message)"
        reasonLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .regular)
        reasonLabel.textColor = .secondaryLabel
        reasonLabel.numberOfLines = 2

        vStack.addArrangedSubview(topRow)
        vStack.addArrangedSubview(reasonLabel)
        card.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            vStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -9),
            vStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            vStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        return card
    }
}
