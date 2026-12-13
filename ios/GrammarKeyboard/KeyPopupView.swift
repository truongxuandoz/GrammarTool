import UIKit

/// Native iPhone-style floating variant popup for long-pressed keys (slide finger to choose, lift to insert).
final class KeyPopupView: UIView {
    private let stack = UIStackView()
    private var itemLabels: [UILabel] = []
    private var variants: [String] = []
    private var selectedIndex: Int = 0

    private let accentGreen = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
    private let popupBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.26, green: 0.26, blue: 0.28, alpha: 1.0)
            : UIColor.white
    }

    static let variantMap: [String: [String]] = [
        "a": ["a", "à", "á", "ả", "ã", "ạ", "ă", "â"],
        "e": ["e", "è", "é", "ẻ", "ẽ", "ẹ", "ê"],
        "i": ["i", "ì", "í", "ỉ", "ĩ", "ị"],
        "o": ["o", "ò", "ó", "ỏ", "õ", "ọ", "ô", "ơ"],
        "u": ["u", "ù", "ú", "ủ", "ũ", "ụ", "ư"],
        "y": ["y", "ỳ", "ý", "ỷ", "ỹ", "ỵ"],
        "d": ["d", "đ"],
        ".": [".", ",", "?", "!", "@", "…"],
        "?": ["?", "¿"],
        "!": ["!", "¡"],
        "-": ["-", "–", "—", "•"],
        "0": ["0", "°"],
        "$": ["$", "₫", "€", "£", "¥"],
        "'": ["'", "‘", "’", "`"],
        "\"": ["\"", "“", "”", "«", "»"]
    ]

    static func variants(for baseKey: String, uppercased: Bool) -> [String]? {
        guard let list = variantMap[baseKey.lowercased()] else { return nil }
        return uppercased ? list.map { $0.uppercased() } : list
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = popupBg
        layer.cornerRadius = 11
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowOffset = CGSize(width: 0, height: 4)
        layer.shadowRadius = 10
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.separator.cgColor

        stack.axis = .horizontal
        stack.spacing = 2
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(variants: [String], anchorFrame: CGRect, in container: UIView) {
        self.variants = variants
        self.itemLabels.removeAll()
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for item in variants {
            let lbl = UILabel()
            lbl.text = item
            lbl.font = UIFont.systemFont(ofSize: 21, weight: .regular)
            lbl.textAlignment = .center
            lbl.layer.cornerRadius = 7
            lbl.clipsToBounds = true
            itemLabels.append(lbl)
            stack.addArrangedSubview(lbl)
        }

        let itemWidth: CGFloat = 34
        let totalW = min(container.bounds.width - 12, CGFloat(variants.count) * itemWidth + 10)
        let totalH: CGFloat = 46

        var x = anchorFrame.midX - totalW / 2
        x = max(6, min(x, container.bounds.width - totalW - 6))
        let y = max(4, anchorFrame.minY - totalH - 6)

        frame = CGRect(x: x, y: y, width: totalW, height: totalH)
        if superview !== container {
            container.addSubview(self)
        }
        container.bringSubviewToFront(self)
        isHidden = false

        // Default highlight closest to anchor key center
        let relX = anchorFrame.midX - frame.minX
        let idx = indexForLocalX(relX)
        setSelectedIndex(idx)
    }

    func updateSelection(at pointInContainer: CGPoint) {
        guard !variants.isEmpty else { return }
        let localX = pointInContainer.x - frame.minX
        let idx = indexForLocalX(localX)
        if idx != selectedIndex {
            setSelectedIndex(idx)
        }
    }

    func selectedVariant() -> String? {
        guard selectedIndex >= 0 && selectedIndex < variants.count else { return nil }
        return variants[selectedIndex]
    }

    func dismiss() {
        isHidden = true
        removeFromSuperview()
    }

    private func indexForLocalX(_ x: CGFloat) -> Int {
        guard !variants.isEmpty, frame.width > 0 else { return 0 }
        let usable = max(1, frame.width - 10)
        let clamped = max(0, min(usable - 0.1, x - 5))
        let raw = Int((clamped / usable) * CGFloat(variants.count))
        return max(0, min(variants.count - 1, raw))
    }

    private func setSelectedIndex(_ idx: Int) {
        selectedIndex = idx
        for (i, lbl) in itemLabels.enumerated() {
            if i == idx {
                lbl.backgroundColor = accentGreen
                lbl.textColor = .white
            } else {
                lbl.backgroundColor = .clear
                lbl.textColor = .label
            }
        }
    }
}
